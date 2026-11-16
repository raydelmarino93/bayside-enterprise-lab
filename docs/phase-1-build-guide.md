# Phase 1 — Network & Domain: build guide

**Goal:** build Bayside Logistics' segmented network with OPNsense, an Active Directory domain with DNS, DHCP and GPOs, and join a Windows 11 client and an Ubuntu server to the domain.

**Expected result:** a domain user signs in on WS01 (VLAN 120), gets an address from the DC's DHCP (VLAN 110) through the OPNsense relay, receives the GPOs, and reaches the internet through OPNsense and the home gateway — without being able to see the home network.

> Working guide (step by step, GUI first). The write-up — design decisions, problems and lessons — is in [`projects/01-network-and-identity.md`](../projects/01-network-and-identity.md).

---

## Checklist

- [x] 0. Prepare the host (SSD + Hyper-V role)
- [x] 1. VLAN 50 on the UCG Max and the switch
- [x] 2. Hyper-V virtual switches (+ VLAN 50 test: the OPNsense WAN got an address from VLAN 50)
- [x] 3. FW01 — OPNsense (WAN `192.168.50.2`, four internal VLANs with IPs)
- [x] 4. Base firewall rules (aliases, floating lab → home rule, per-VLAN rules, second layer on UniFi, checkpoint `FW01 - Base`)
- [x] 5. DC01 — Active Directory + DNS (AVMA, forest `corp.bayside.internal`, DNS + reverse zone, time from FW01, checkpoint `DC01 - AD DS base`)
- [x] 6. DHCP on DC01 + relay on OPNsense (USERS scope `10.10.20.100–.200`, DHCRelay USERS → DC01, checkpoints `DC01 - DHCP` and `FW01 - DHCP`)
- [x] 7. OUs, users and GPOs (AD Recycle Bin, OUs, groups, users, separate admin account, `svc-dhcp-dns`, 4 GPOs) + **7C: file server FS01** with department drives (AGDLP, DFS namespace, FSRM, shadow copies, drive-map GPO)
- [x] 8. WS01 — Windows 11 Enterprise (Evaluation) joined to the domain (pre-staged account in `Workstations`, 4 GPOs applied, time from DC01, checkpoint `WS01 - Domain joined`)
- [x] 9. LNX01 — Ubuntu Server 26.04 joined to the domain (realmd/SSSD, logins limited to Domain Admins, time and DNS from DC01)
- [x] 10. Backup and restore (in-guest Windows Server Backup, file and System State restore tests, VM exports to the NAS)

## Network plan

| VLAN | Where it exists | Purpose | Subnet |
|---|---|---|---|
| 50 | Physical network (UCG Max + switch) | OPNsense WAN | 192.168.50.0/24 |
| 110 | Hyper-V private switch only | Servers (DC01 `.10`, LNX01 `.20`, FS01 `.30`) | 10.10.10.0/24 |
| 120 | Hyper-V private switch only | Users | 10.10.20.0/24 |
| 130 | Hyper-V private switch only | DMZ | 10.10.30.0/24 |
| 140 | Hyper-V private switch only | Security | 10.10.40.0/24 |

---

## 0. Prepare the host

1. Install the 1 TB SSD. In **Disk Management**: initialize as GPT → NTFS volume → drive letter `E:`.
2. Create `E:\Hyper-V` and `E:\ISOs`.
3. In an elevated PowerShell:

```powershell
Install-WindowsFeature -Name Hyper-V -IncludeManagementTools -Restart

# After the reboot: keep every VM on the lab SSD
Set-VMHost -VirtualHardDiskPath "E:\Hyper-V" -VirtualMachinePath "E:\Hyper-V"
```

4. Download the ISOs to `E:\ISOs`: OPNsense (**dvd** image, shipped as `.bz2`; extract it with 7-Zip), Windows Server 2025, Windows 11 and Ubuntu Server LTS.

## 1. VLAN 50 on the UCG Max and the switch ✅

**In UniFi Network** (network `HomeLab_VLAN`):

- VLAN ID `50`, subnet `192.168.50.0/24`, gateway `192.168.50.1`.
- **Isolate Network** on: no access to any other home network.
- **Allow Internet Access** on.
- DHCP with **DHCP Guarding**.
- Manual DNS: `1.1.1.1` and `9.9.9.9` (no *Auto DNS*), so the lab doesn't depend on the home DNS.

**On the managed switch** (802.1Q):

| Port | Device | Configuration |
|---|---|---|
| Uplink | UCG Max | Trunk, native 1, add VLAN 50 |
| PC | Hyper-V host | Trunk, native 1, VLANs 1 and 50 |

> Why a trunk with a native VLAN on the PC port: one cable carries the normal network untagged (gaming Windows and the host) and the lab tagged as VLAN 50. Only the OPNsense WAN uses the tag.

## 2. Hyper-V virtual switches

First, in the **advanced properties of the physical NIC** (Device Manager → adapter → Advanced), enable **"Priority & VLAN"** or **"VLAN Tagging"**. Some NICs, Realtek especially, drop tags when it's off.

```powershell
# Find the name of your physical NIC
Get-NetAdapter

# External switch: connects the lab to the physical network (the host keeps using it untagged)
New-VMSwitch -Name "LAB-WAN" -NetAdapterName "Ethernet" -AllowManagementOS $true

# Private switch: internal lab network, no contact with the host or the home network
New-VMSwitch -Name "LAB-INT" -SwitchType Private
```

Replace `"Ethernet"` with the real name from `Get-NetAdapter`. Creating the external switch drops the network for a few seconds; that's normal.

### 2.1 VLAN 50 test (before creating OPNsense)

Create a temporary host adapter tagged with VLAN 50:

```powershell
Add-VMNetworkAdapter -ManagementOS -Name "Test50" -SwitchName "LAB-WAN"
Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName "Test50" -Access -VlanId 50

# Must receive a 192.168.50.x address
Get-NetIPAddress -InterfaceAlias "vEthernet (Test50)" -AddressFamily IPv4
```

With that address as the source:

```powershell
ping -S 192.168.50.x 1.1.1.1          # Must work: internet access
ping -S 192.168.50.x <NAS IP>         # Must FAIL: the VLAN is isolated
```

Screenshot both results, then remove the adapter:

```powershell
Remove-VMNetworkAdapter -ManagementOS -Name "Test50"
```

No address? Check "Priority & VLAN" on the NIC and that VLAN 50 is *tagged* on the uplink and PC ports.

## 3. FW01 — OPNsense

```powershell
$vm = "FW01"
New-VM -Name $vm -Generation 2 -MemoryStartupBytes 4GB `
  -NewVHDPath "E:\Hyper-V\$vm\$vm.vhdx" -NewVHDSizeBytes 32GB `
  -SwitchName "LAB-WAN" -Path "E:\Hyper-V"
Set-VMProcessor $vm -Count 2
Set-VMMemory $vm -DynamicMemoryEnabled $false
Set-VMFirmware $vm -EnableSecureBoot Off          # FreeBSD won't boot with Secure Boot

# NIC 1 = WAN, tagged VLAN 50, static MAC so UniFi can reserve its IP
Rename-VMNetworkAdapter -VMName $vm -NewName "WAN"
Set-VMNetworkAdapterVlan -VMName $vm -VMNetworkAdapterName "WAN" -Access -VlanId 50
Set-VMNetworkAdapter -VMName $vm -Name "WAN" -StaticMacAddress "00155D500002"

# NIC 2 = LAN, trunk with every internal lab VLAN
Add-VMNetworkAdapter -VMName $vm -Name "LAN" -SwitchName "LAB-INT"
Set-VMNetworkAdapterVlan -VMName $vm -VMNetworkAdapterName "LAN" -Trunk `
  -AllowedVlanIdList "110,120,130,140" -NativeVlanId 1

Add-VMDvdDrive -VMName $vm -Path "E:\ISOs\OPNsense.iso"
Set-VMFirmware $vm -FirstBootDevice (Get-VMDvdDrive $vm)
Start-VM $vm
```

In UniFi, when the client with MAC `00:15:5D:50:00:02` appears, give it **Fixed IP `192.168.50.2`**.

Installation:

1. At the console, log in as `installer` / `opnsense` and install to disk (ZFS or UFS, either works).
2. Eject the ISO (with the VM off) and reboot. In Hyper-V the NICs show up as `hn0` (WAN) and `hn1` (LAN).
3. Option **1) Assign interfaces** → create the VLANs on `hn1`: 110, 120, 130 and 140.
4. Assign: WAN = `hn0`, LAN = `vlan 110`, OPT1 = `vlan 120`, OPT2 = `vlan 130`, OPT3 = `vlan 140`.
5. Option **2) Set interface IP address** for each one:

| Interface | VLAN | Suggested name | IP |
|---|---|---|---|
| WAN | 50 | WAN | DHCP (reservation `192.168.50.2` in UniFi) |
| LAN | 110 | SERVERS | 10.10.10.1/24 |
| OPT1 | 120 | USERS | 10.10.20.1/24 |
| OPT2 | 130 | DMZ | 10.10.30.1/24 |
| OPT3 | 140 | SECURITY | 10.10.40.1/24 |

6. Change the `root` password (option 3) and store it in the password manager, **never in the repo**.
7. The web UI is at `https://10.10.10.1`, reachable from a VM on VLAN 110. Type the address in the address bar (opening it from Edge's new-tab page triggers the HTTP_REFERER check; don't disable that protection).
8. *Settings → Management*: **Automatic Start Action** *Always start*, **0 s** delay (FW01 boots first — DC01 needs it for DNS forwarding and time); **Automatic Stop Action** *Shut down the guest operating system*.

## 4. Base firewall rules ✅

> **OPNsense 26.7 notes (learned the hard way):**
> - **Firewall → Rules** is the new (MVC) page. New rules are appended **at the bottom**; move them with the checkbox + ← arrow or with *Sequence*. OPNsense applies the **first** matching rule (*quick*).
> - **Aliases and rules are applied separately:** press **Apply** on both pages and check the alias's `Loaded#`.
> - A rule applied to several interfaces becomes a **floating rule** and is evaluated before interface rules.
> - Leave *Interface (origin)* empty on inbound rules.
> - Interface rules don't filter traffic the firewall itself originates: that's what the second layer on UniFi is for (zone *Internal → Gateway*: allow only UDP 67 from VLAN 50, block everything else).
> - Also check the home gateway's **mDNS proxy**: if it includes the lab VLAN, it leaks the home inventory into it.

In **Firewall → Rules**, one set per interface. Principle: **deny by default**, open only what's needed.

Create these **aliases** first:

| Alias | Content |
|---|---|
| `DC_SERVERS` | 10.10.10.10 |
| `LAB_NETS` | 10.10.0.0/16 |
| `HOME_NETWORKS` | 192.168.0.0/16 (every home network, VLAN 50 included) |

| Source | Destination | Action | Reason |
|---|---|---|---|
| USERS | `DC_SERVERS` — DNS, Kerberos, LDAP, SMB, NTP | Allow | Domain logon and GPOs |
| USERS | `LAB_NETS` | Block | Segmentation |
| Every lab VLAN | `HOME_NETWORKS` | Block | Second layer on top of the UCG Max isolation |
| USERS / SERVERS | Internet | Allow | Updates |
| DMZ | `LAB_NETS` | Block | If compromised, it can't pivot inside |
| SECURITY | `LAB_NETS` | Allow | Monitoring and simulated attacks (Phase 3) |

Order matters: the `HOME_NETWORKS` block must come **before** the internet allow.

In Phase 1, `USERS → DC_SERVERS (any port)` is acceptable; narrowing it to the AD ports (DNS, Kerberos, LDAP, SMB, RPC) is part of the **Phase 3** hardening, where every change is tested from WS01 (logon, GPOs, DNS) — it shows progressive hardening.

## 5. DC01 — Active Directory + DNS ✅

> Built through the GUI on 2026-10-18. The only two mandatory commands are in `scripts/phase-1/`.

### 5.1 Create the VM (Hyper-V Manager → New → Virtual Machine)

| Page | Value |
|---|---|
| Name and Location | `DC01`, in `E:\Hyper-V\` |
| Generation | 2 |
| Memory | 4096 MB, **no** Dynamic Memory |
| Networking | `LAB-INT` |
| Disk | New, 60 GB |
| Installation Options | Windows Server 2025 ISO (copied to `E:\ISOs`) |

**Don't start it yet.** The wizard doesn't ask about processors and defaults to 8 vCPUs: review *Settings* before the first boot.

### 5.2 Settings before the first boot

- **Security:** Secure Boot on, *Microsoft Windows* template (the opposite of FW01).
- **Processor:** 2.
- **Network Adapter:** *Enable virtual LAN identification* → `110` (access mode; the GUI works here).
- **Integration Services:** uncheck **Time synchronization** (DC01 will be the domain's time source), keep **Data Exchange** (AVMA needs it), *Guest services* unchecked.
- **Automatic Start Action:** *Always start*, **60 s** delay (FW01 boots first). **Automatic Stop Action:** *Shut down the guest operating system*.

### 5.3 Install Windows Server 2025

- Edition **Standard (Desktop Experience)**.
- **AVMA activation:** the host is Datacenter and activated, so the VM activates with Microsoft's public generic AVMA key for Standard: `WWVGQ-PNHV9-B89P4-8GGM9-9HPQ4`. No personal key is used.
- ⚠️ In the basic console (before the enhanced session works), *Clipboard → Type clipboard text* can drop characters. Type keys and passwords **by hand**, letters and numbers only, and sign in once right away to verify the password.
- Administrator password → password manager (`DC01 Administrator`).

### 5.4 Initial configuration

1. Before touching the network, check the IP that OPNsense hands out: a `10.10.10.x` lease proves VLAN 110 works.
2. Check the real Servers DHCP range in OPNsense (*Services → Dnsmasq DNS & DHCP → DHCP ranges*): `.41–.245`. Static servers go in `.2–.40`.
3. *Settings → Network & internet → Ethernet → IP assignment → Edit*: `10.10.10.10/24`, gateway `10.10.10.1`, DNS `10.10.10.1` (temporary). Don't disable IPv6.
4. Time zone *Eastern*, name `DC01`, Windows Update until nothing is left.
5. Checkpoint `DC01 - Pre AD DS`.

### 5.5 AD DS and promotion

1. *Server Manager → Manage → Add Roles and Features* → **Active Directory Domain Services** (don't tick DNS here).
2. Yellow flag → *Promote this server to a domain controller*:

| Page | Value |
|---|---|
| Deployment Configuration | *Add a new forest* → `corp.bayside.internal` |
| Domain Controller Options | Functional levels **Windows Server 2025**, DNS ✓, GC ✓, **DSRM** password (to the password manager) |
| DNS Options | Delegation warning: **expected** (the parent zone doesn't exist) |
| Additional Options | NetBIOS: change `CORP` to **`BAYSIDE`** |
| Review Options | *View script* → saved as `scripts/phase-1/dc01-install-addsforest.ps1` |
| Prerequisites Check | Green → *Install* |

3. After the reboot, sign in as `BAYSIDE\Administrator`.

### 5.6 After promotion

1. **DC DNS:** must be `10.10.10.10` + `127.0.0.1` (the wizard sets it). Never an external DNS on a DC.
2. **Forwarder:** *Tools → DNS → DC01 → Properties → Forwarders* → `10.10.10.1` (created automatically).
3. **Reverse zone:** *Reverse Lookup Zones → New Zone* → Primary, stored in AD, replicated *to all DCs in the domain*, IPv4, Network ID `10.10` → `10.10.in-addr.arpa`, secure updates only.
4. **DC01 PTR:** right-click the zone → *New Pointer (PTR)* → IP `10.10.10.10`, *Browse* to DC01's A record. (The *Update associated pointer* checkbox on the A record didn't create it.) Press F5 if the *Data* column is blank.
5. **Time (mandatory commands — there's no GUI except a GPO):** see `scripts/phase-1/dc01-configure-time.ps1`. Paste the lines **one at a time** and wait ~1 minute after `Restart-Service w32time` before `/resync`. Expected: *Source: 10.10.10.1,0x8* and *Stratum* 3.

### 5.7 Verification

- *Server Manager*: AD DS and DNS tiles green.
- *DNS Manager → DC01 → Properties → Monitoring*: simple and recursive test → **Pass**.
- `dcdiag` (mandatory command): right after promotion **SystemLog** and **DFSREvent** fail because of the promotion events; repeat after 24 h.
  - Second run (2026-10-20): DFSREvent passes. SystemLog checks **errors** from the last 24 h and the lab boots every day, so the target is a clean shutdown and a clean boot: shut the host down with *Shut down* (Hyper-V shuts the VMs down per their *Automatic Stop Action*), **never *Turn Off*/*Reset* DC01** (switching to an enhanced session only needs *View → Enhanced session*), and set the **DHCP Server service to *Automatic (Delayed Start)*** (`services.msc`) to avoid authorization error 1059 on every boot (DHCP started before AD and DNS). **Only DHCP** — the DNS Server service must stay on *Automatic* (problem 40).
- SRV records in `corp.bayside.internal → _tcp` (`_gc`, `_kerberos`, `_kpasswd`, `_ldap`) and in `_msdcs → dc → _tcp`.
- Isolation from DC01: a website loads; `http://192.168.0.1` → `ERR_CONNECTION_TIMED_OUT`.
- Checkpoint `DC01 - AD DS base`.

## 6. DHCP on DC01 + relay on OPNsense ✅

> Built through the GUI on 2026-10-18, no mandatory commands.

**Why a relay is needed:** a client without an address sends DHCP DISCOVER as a **broadcast** (`0.0.0.0` → `255.255.255.255`), and broadcasts don't cross VLANs. FW01 hears that broadcast on USERS and forwards it as **unicast** to `10.10.10.10`, writing its own IP on that VLAN (`10.10.20.1`) into the **giaddr** field. DC01 uses giaddr to pick the scope whose subnet contains it (USERS) and answers the relay, which delivers the offer to the client. No new rules needed: the forwarded request is originated by the firewall itself, DC01's reply enters through Servers (already allowed toward the rest of the lab), and the DHCP role opens UDP 67 in the Windows firewall.

### 6.1 DC01: DHCP role

1. *Server Manager → Manage → Add Roles and Features* → **DHCP Server** → Install.
2. Yellow flag → **Complete DHCP configuration** → *Authorization* with `BAYSIDE\Administrator` → Commit. Summary: *Creating security groups* and *Authorizing DHCP server* → **Done**.
3. *Tools → DHCP* → right-click the server → *All Tasks → Restart* (the summary asks for it so the *DHCP Administrators* / *DHCP Users* groups take effect). **IPv4** with a green check = authorized.

### 6.2 DC01: USERS scope (IPv4 → New Scope)

| Page | Value |
|---|---|
| Scope Name | `USERS` — `VLAN 120 - Workstations` |
| IP Address Range | `10.10.20.100` – `10.10.20.200`, length 24 |
| Exclusions | None (static devices in `.2–.99`) |
| Lease Duration | 8 days (default) |
| Router (003) | `10.10.20.1` |
| Domain Name and DNS (006, 015) | `corp.bayside.internal`, DNS **only** `10.10.10.10` |
| WINS | Empty |
| Activate | Yes |

⚠️ The wizard fills the DNS list from the server's own DNS (`10.10.10.10` + `127.0.0.1`) and leaves `10.10.10.10` **duplicated**. Check *Scope Options* and keep a single 006 entry.

### 6.3 OPNsense: relay

1. *Services → Dnsmasq DNS & DHCP → DHCP ranges*: only the **Servers** range (`.41–.245`) may exist. A relay and a DHCP server can't share an interface.
2. *Services → DHCRelay → Configuration*:
   - **Destinations → +**: `DC01` → `10.10.10.10`.
   - **Relays → +**: Enabled, interface **USERS**, destination **DC01**, *Agent Information* unchecked → Save → **Apply**. Green *Status* = running (it doesn't clash with Dnsmasq).
3. (Not to be confused with **Kea DHCP**, another OPNsense DHCP server that isn't used.)

### 6.4 Test

1. Test VM → Hyper-V *Settings → Network Adapter → VLAN ID 120*. Inside: *Change adapter options* → Ethernet → **Disable / Enable** (changing the VLAN doesn't drop the link, so Windows won't ask for an address on its own).
2. *Status → Details*: IPv4 `10.10.20.100`, **DHCP server `10.10.10.10`** (proof of the relay), gateway `10.10.20.1`, DNS `10.10.10.10`, suffix `corp.bayside.internal`, 8-day lease. Internet works (DNS client → DC01 → FW01 → internet).
3. DC01 → *Scope USERS → Address Leases*: the lease shows up.
4. VM back to VLAN 110 + Disable/Enable.
5. Firewall → Rules → USERS: **disable** the *Allow users → firewall DNS* rule (clients now only use `10.10.10.10`).
6. Encrypted FW01 backup (`_private/fw01-config-2026-10-18-dhcp-relay-ENCRYPTED.xml`) and checkpoints `DC01 - DHCP` and `FW01 - DHCP`.

**If the client gets no address (`169.254.x.x`):** relay running (*DHCRelay → Log File*) → did it reach DC01? (`C:\Windows\System32\dhcp\DhcpSrvLog-<day>.log`, opens in Notepad) → blocks in the OPNsense Live View.

**PowerShell equivalent (optional):**

```powershell
Install-WindowsFeature DHCP -IncludeManagementTools
Add-DhcpServerInDC -DnsName "DC01.corp.bayside.internal" -IPAddress 10.10.10.10
Add-DhcpServerv4Scope -Name "USERS" -StartRange 10.10.20.100 -EndRange 10.10.20.200 -SubnetMask 255.255.255.0
Set-DhcpServerv4OptionValue -ScopeId 10.10.20.0 -Router 10.10.20.1 `
  -DnsServer 10.10.10.10 -DnsDomain "corp.bayside.internal"
```

> Good interview material: why DHCP needs a relay when the server lives on another VLAN, and what *giaddr* does.

## 7. OUs, users and GPOs ✅ (7A and 7B done 2026-10-18; 7C done 2026-10-21)

> All through the GUI on DC01, no mandatory commands. Computer GPOs are verified in step 8 from WS01 (`gpresult /r`).

### 7A.1 AD Recycle Bin (before creating anything)
*Active Directory Administrative Center* → `corp (local)` → **Enable Recycle Bin…** (irreversible, no downside). A *Deleted Objects* container appears; deleted objects are restored with right-click → *Restore*, keeping groups and attributes.

### 7A.2 OUs (ADUC → *View → Advanced Features* on)
Right-click → **New → Organizational Unit** (⚠️ not *Group*: it's in the same menu), with *Protect container from accidental deletion*:

```
corp.bayside.internal
└── Bayside
    ├── Users ── IT · Operations · Finance
    ├── Groups
    ├── Computers ── Workstations · Servers
    └── Service Accounts
```

The default *Users* and *Computers* are containers, not OUs: GPOs can't be linked to them.

### 7A.3 Groups and users (fictional)
- `Bayside\Groups`: `SG-IT`, `SG-Operations`, `SG-Finance` (Global, Security).
- Users: `ana.torres` (IT), `luis.mendez` and `carla.reyes` (Operations), `sofia.navarro` (Finance), each in their group. Temporary password ≥14 + *must change at next logon*.
- **Separate admin account:** `adm.ana.torres` → **Domain Admins** (password in the manager). Daily work with the normal account; `BAYSIDE\Administrator` stays as break-glass.

### 7A.4 Service account for DHCP
- `Bayside\Service Accounts` → `svc-dhcp-dns`, long random password (manager), *User cannot change password* + *Password never expires* (documented exception), no privileged groups.
- *DHCP → IPv4 → Properties → Advanced → Credentials…* → `svc-dhcp-dns` / `BAYSIDE`. The dialog **validates against AD**: "user name or password is incorrect" = it doesn't match the account (*Reset Password* in ADUC and paste the same value in both places). The number of asterisks does **not** show the length.
- Checkpoint `DC01 - OUs users`.

### 7B. GPOs (Group Policy Management)

| GPO | Link | Settings |
|---|---|---|
| **Default Domain Policy** (edited) | Domain | Passwords: history 24, max age 365 d, min age 1 d, **length 14**, complexity on, reversible encryption off. Lockout: **5 attempts**, 15 min, reset 15 min, *Allow Administrator account lockout* on |
| `BAY - Logon Banner` | Domain | *Security Options → Interactive logon: Message title / text* ("Bayside Logistics - Authorized Use Only") |
| `BAY - Windows Firewall` | `Bayside\Computers` | *Windows Defender Firewall with Advanced Security → Properties*: Domain/Private/Public → On, Inbound Block, Outbound Allow. Not linked to *Domain Controllers* |
| `BAY - Workstations - USB Deny` | `Bayside\Computers\Workstations` | *Admin Templates → System → Removable Storage Access → All Removable Storage classes: Deny all access* = Enabled |

- Domain account password policy only works from a GPO linked to the domain root (convention: *Default Domain Policy*).
- The BAY GPOs only have computer settings → *Details → GPO Status → User configuration settings disabled*.
- Review every GPO in the **Settings** tab before calling it done. If IE ESC blocks the report (`about:security_mmc.exe`), press *Add…* to trust **only** that page; don't disable IE ESC on a DC.
- ℹ️ The firewall report ends with *Admin Templates → Network Connections → Windows Defender Firewall → Domain Profile → Protect all network connections: Enabled*. **That's normal; leave it:** the legacy and modern templates store the same registry value (`…\WindowsFirewall\DomainProfile\EnableFirewall`) and the report shows it twice. Setting it to *Not Configured* turns off the Domain profile of the modern configuration.
- ⚠️ From now on, 5 wrong passwords lock the account for 15 minutes (`Administrator` too).
- Checkpoint `DC01 - GPOs`.

### 7C. File server FS01 + department drives ✅

> Planned at first as a share on DC01; built instead on a dedicated member server (the DC only does identity). All through the GUI; commands only to verify.

**C.1 Prepare (DC01, as `adm.ana.torres`)**
- ADUC → `Bayside\Computers\Servers` → *New → Computer* → `FS01` (pre-staged, so it gets the server firewall GPO from its first boot).
- `Bayside\Groups` → three **Domain local** security groups `DL-FS-IT-Modify`, `DL-FS-Operations-Modify`, `DL-FS-Finance-Modify`; *Members* → add `SG-IT`, `SG-Operations`, `SG-Finance` respectively (AGDLP).
- New Bitwarden entry `FS01 Administrator` (passphrase).

**C.2 VM (Hyper-V Manager)** — Gen 2, `E:\Hyper-V\`, 4096 MB static, `LAB-INT`, 60 GB OS disk, ISO of Server 2025. Before the first boot: 2 vCPU (the wizard sets 8), *Network Adapter → VLAN 110*, *SCSI Controller → Hard Drive → Add → New* `FS01-Data.vhdx` 40 GB dynamic, *Integration Services*: Time synchronization **off**, Data Exchange **on**, Guest services off, *Automatic Start*: Always start, **90 s** delay (after DC01), *Automatic Stop*: Shut down.

**C.3 Install and first settings** — Windows Server 2025 Standard (Desktop Experience) on **Drive 0** (60 GB), not the data disk.
1. ⚠️ **Set the time zone first** (*Local Server → Time zone → Eastern*) and check the clock: with Hyper-V time sync off the first time comes from the host's local RTC and setup assumes Pacific → the clock starts 3 h off (write-up problem 33).
2. Static IP `10.10.10.30/24`, gateway `10.10.10.1`, DNS **only** `10.10.10.10`.
3. Rename to `FS01` → restart. Activate with the AVMA key (type it by hand).
4. *Disk Management*: the install DVD takes `D:` → *Change Drive Letter* → `Z:`. Disk 1 → *Initialize (GPT)* → *New Simple Volume* → `D:`, NTFS, label `Data`.
5. Windows Update → *Local Server → Workgroup → Change → Domain* `corp.bayside.internal` with `BAYSIDE\adm.ana.torres` → restart → sign in as `BAYSIDE\adm.ana.torres`. Check *Domain* and *Firewall: Domain On*; `w32tm /query /source` → DC01. Checkpoint `FS01 - Domain joined`.

**C.4 Firewall (OPNsense)** — *Firewall → Aliases*: `FILE_SERVERS` = `10.10.10.30` → **Apply** → check `Loaded#` = 1. *Firewall → Rules → USERS → +*: Pass · in · IPv4 · TCP · USERS net → `FILE_SERVERS` port `445`, log, `Allow users -> file servers (SMB only)` → move it **above** *Block → LAB_NETS* → **Apply**.

**C.5 Role services (FS01)** — *Add Roles and Features → File and Storage Services → File and iSCSI Services*: **File Server**, **DFS Namespaces**, **File Server Resource Manager**.

**C.6 Folders and NTFS (FS01)** — `D:\Shares\Departments\{IT, Operations, Finance}`.
- `Departments` → *Properties → Security → Advanced* → **Disable inheritance → Convert** → remove `FS01\Users` and any **personal** entry (the creating admin) → remove **CREATOR OWNER** → *Owner → Change → Locations: FS01* → `Administrators` + *Replace owner on subcontainers and objects* → add `Domain Users`: *Read & execute*, **This folder only**. Result: Administrators + SYSTEM full control, Domain Users this folder only.
- Each department folder: keep the inherited entries, *Edit → Add* `DL-FS-<Dept>-Modify` → **Modify**.
- ⚠️ After the personal entry is gone, Explorer shows *"You must have Read permissions"* to the admin (UAC filtered token). Use *Advanced → Continue* (elevates the dialog). **Never** Explorer's *"Continue — permanently get access"*: it adds a personal ACE.

**C.7 Share** — *Server Manager → File and Storage Services → Shares → New Share → SMB Share – Quick* → `D:\Shares\Departments`, name `departments` → ✅ *Enable access-based enumeration*, ✅ *Encrypt data access* → *Customize permissions → Share*: remove Everyone, add **Authenticated Users: Full Control** (NTFS does the narrowing).

**C.8 DFS namespace** — *DFS Management → Namespaces → New Namespace* → server `FS01`, name **`Shares`** (not `Departments`: DFS creates a share named like the namespace and `departments` already exists), **Domain-based**, Windows Server 2008 mode. Then *New Folder* `Departments` → target `\\FS01\departments`.

**C.9 FSRM** — *Quota Templates → Create*: `Bayside - Department 5 GB`, 5 GB, hard. *Quotas → Create Quota* → `D:\Shares\Departments` → **Auto apply template and create quotas on existing and new subfolders** → that template (if the list shows only the auto-apply line, clear the view's *Filter*). *File Screens → Create* → `D:\Shares\Departments` → template **Block Executable Files**.

**C.10 Shadow copies** — *This PC → Data (D:) → Configure Shadow Copies → Enable* → *Create Now*. Default schedule 07:00 and 12:00 on weekdays. Not a backup.

**C.11 Drive-map GPO (DC01)** — GPMC → right-click **`Bayside\Users`** (not the domain) → *Create a GPO … and Link it here* → `BAY - Users - Drive Maps` → *Edit → User Configuration → Preferences → Windows Settings → Drive Maps → New → Mapped Drive*: *Update*, `\\corp.bayside.internal\Shares\Departments\IT`, reconnect, label `IT`, letter `S` → *Common → Item-level targeting → Security Group* `BAYSIDE\SG-IT` (*User in group*). Repeat for Operations and Finance. *Details → GPO Status → Computer configuration settings disabled*. Check *Scope → Links*: only `Bayside/Users`.

**C.12 Tests (WS01 as `ana.torres`, after signing out and in)**
- `S:` = IT, size 5 GB (the quota). `\\corp.bayside.internal\Shares\Departments` shows only IT.
- Finance: Explorer gives a generic `0x80004005`, `dir` gives *File Not Found* (ABE hides it) → confirm on FS01: *Finance → Advanced → Effective Access* → `ana.torres` = nothing; IT = Modify.
- Notepad → *Save as* `S:\test.bat` → refused (FSRM).
- Create `test.txt` (`version1`) → *Create Now* on FS01 → change to `version2` → *Properties → Previous Versions → Restore* → back to `version1`.

**C.13 Host shutdown order** — don't use a computer shutdown script: it races Hyper-V's own shutdown handling and loses (problem 35). Copy `scripts/phase-1/Stop-BaysideLab.ps1` to `C:\Scripts\` on the host and create a desktop shortcut **Apagar laboratorio** with target `powershell.exe -ExecutionPolicy Bypass -File "C:\Scripts\Stop-BaysideLab.ps1"` and *Properties → Shortcut → Advanced → Run as administrator*. Use it **instead of** *Start → Shut down*: it stops WS01 → FS01 → LNX01 → admin VM → DC01 → FW01 — since Phase 3 WS01 → SO01 → SIEM01 → LNX01 → FS01 → admin VM → DC01 → FW01, so the security sensors stop while DNS and the gateway still exist (guest shutdown, up to 5 min each, never forced), logs to `C:\ProgramData\BaysideLab\lab-shutdown.log`, and asks Y/N before shutting the host down. Because the VMs are already *Off* when Hyper-V stops, every VM that must come back needs *Always start* (problem 38): FW01 0 s → DC01 60 s → FS01 90 s → LNX01 120 s.

**Phase 2** (planned, small) scripts a part of this — AD objects from a CSV file and the WS01 rebuild; keeping the GUI steps next to the PowerShell equivalents shows the progression.

## 8. WS01 — Windows 11 ✅

> GUI. Mandatory commands only for verification (`gpresult`, `w32tm`), which have no complete GUI equivalent.
> FW01 and DC01 must be running before WS01 boots (no DC01, no IP).

### 8.0 Prepare DC01 ✅
1. **First sign-in of `adm.ana.torres`** on DC01 (it had *must change password at next logon*). An account in that state can't be used to join computers. From here on, administer with it; `Administrator` is for emergencies.
2. **Pre-stage the computer account:** ADUC → `Bayside → Computers → Workstations` → *New → Computer* → `WS01`, *User or group* = Domain Admins. Otherwise the machine lands in the *Computers* container and doesn't get the `Workstations` GPOs. Since KB5020276 (2022) only the account's creator or a Domain Admin can reuse it when joining.

> **Clipboard in Hyper-V:** in a basic session the only option is *Clipboard → Type clipboard text* (host → VM; it simulates keystrokes and can drop characters). Copying from the VM to the host needs an **enhanced session** (*View → Enhanced session*, nothing to power off). On the **sign-in screen you can't paste**, not even in an enhanced session: the RDP clipboard (`rdpclip.exe`) lives inside the user session. For accounts typed by hand, use passphrases (Bitwarden *Passphrase*).

### 8.1 ISO and license
- **Windows 11 Enterprise Evaluation** (Microsoft Evaluation Center → *Windows 11 Enterprise* → ISO, 64-bit, English (United States)) → `E:\ISOs`. 90 days from install, no key; when it expires: black wallpaper and hourly shutdowns; it can't be converted to a licensed edition (reinstall).
- Why not Education: Azure Dev Tools for Teaching gives **one key per product** (always the same one) that can't be reused or transferred. If you have an unused one, Education works too (*View key* → password manager). Windows 11 **Home can't join a domain**. AVMA only activates Windows Server.
- Check the version in the ISO name: `CLIENTENTERPRISEEVAL` = Enterprise evaluation; `26100` = 24H2, `26200` = 25H2 (supported); `22631` (23H2) or lower, no.

### 8.2 VM (Hyper-V Manager → New → Virtual Machine)

| Page | Value |
|---|---|
| Name and Location | `WS01` in `E:\Hyper-V\` |
| Generation | 2 |
| Memory | 6144 MB, no Dynamic Memory |
| Networking | `LAB-INT` |
| Disk | New, 80 GB (Windows 11 minimum: 64) |
| Installation Options | Windows 11 ISO (Enterprise Evaluation) |

**Settings before the first boot:**
- **Security:** Secure Boot (*Microsoft Windows*) and **Enable Trusted Platform Module** (creates the local key protector; same as `Set-VMKeyProtector -NewLocalKeyProtector` + `Enable-VMTPM`).
- **Processor:** 2 (the wizard sets 8). **Network Adapter:** VLAN `120`.
- **Integration Services:** **Time synchronization unchecked** (a domain member takes time from DC01: internet → FW01 → DC01 → WS01), Data Exchange checked, Guest services unchecked.
- **Automatic Start Action:** *Nothing*. **Automatic Stop Action:** *Shut down the guest operating system*.

> With a virtual TPM, the VM depends on the host's certificates (`certlm.msc` → *Shielded VM Local Certificates*). Importing it on another host requires them (step 10).

### 8.3 Installation
1. *Connect* → *Start* → press a key at *Press any key to boot from CD or DVD* (otherwise it PXE-boots).
2. The evaluation ISO asks for neither key nor edition (with Education: *I don't have a product key* → **Windows 11 Education**) → *Custom* → unallocated disk.
3. OOBE: with the 25H2 evaluation it went straight to *Who's going to use this device?* (local account). If you get *How would you like to set up this device?* instead: *Set up for work or school* → *Sign-in options* → **Domain join instead**. Local account `LocalAdmin` (password and 3 security questions to the manager). Privacy: all Off. Plan B if neither appears: *Network Adapter → Not connected* (live) → *I don't have internet* → *Continue with limited setup*.

### 8.4 Before joining
- Name `WS01` (setup asks for it; otherwise *Settings → System → About → Rename this PC*), time zone Eastern, Windows Update (activation only for Education: *Settings → System → Activation → Change product key*).
- It should already have `10.10.20.x`, DNS `10.10.10.10` and suffix `corp.bayside.internal` (*Settings → Network & internet → Ethernet*): the relay serves it even before it's a domain member.
- Checkpoint `WS01 - Pre domain`.

### 8.5 Join the domain
*Settings → System → About → Domain or workgroup* → *Change…* → *Member of: Domain* `corp.bayside.internal` → credentials `BAYSIDE\adm.ana.torres` → *Welcome to the corp.bayside.internal domain* → restart.

### 8.6 First sign-in with a domain user
*Other user* → `BAYSIDE\ana.torres` (**not** `adm.ana.torres`: a Domain Admin doesn't sign in on workstations, its credentials would stay in the machine's memory): the **banner** must appear (it shows on the very first boot after the join) and it must ask for a new password (≥14, complexity).

Use the **basic session**. The enhanced session is RDP and Windows refuses it for a standard user: *"To sign in remotely, you need the right to sign in through Remote Desktop Services"* (only *Administrators* and *Remote Desktop Users* have it). That refusal doesn't count as a bad password. Don't add users to *Remote Desktop Users* for convenience.

### 8.7 Verification

| What | Where (GUI unless stated) | Expected |
|---|---|---|
| DHCP through the relay | `Win+R` → `ncpa.cpl` → Ethernet → *Details* | IPv4 `10.10.20.x`, DHCP server `10.10.10.10`, DNS `10.10.10.10`, suffix `corp.bayside.internal` |
| Lease and DNS | DC01: DHCP → USERS → *Address Leases*; DNS → forward zone and `10.10.in-addr.arpa` | `ws01.corp.bayside.internal`; PTR created by DHCP (owner `svc-dhcp-dns` in *Security*, with *View → Advanced*) |
| Computer account | ADUC → `Workstations` → WS01 → *Operating System* | Windows 11 Enterprise Evaluation, 10.0 (26200): the pre-staged account was used |
| Firewall and network profile | Control Panel → *Windows Defender Firewall* (or Windows Security) | *Domain networks: Connected* (`corp.bayside.internal`), On, inbound blocked, *managed by your system administrator*. As a standard user, *Settings → Ethernet* doesn't show the profile type |
| GPOs | `gpresult /r` (user) and, in an elevated CMD with `adm.ana.torres`, `gpresult /r /scope computer` | User: `OU=IT`, group `SG-IT`, user GPOs *N/A* (ours only have computer settings). Computer: `OU=Workstations`, applied Default Domain Policy, Logon Banner, Windows Firewall, USB Deny; site `Default-First-Site-Name` (unelevated shows `N/A`) |
| Time | `w32tm /query /source` | `DC01.corp.bayside.internal` |
| Isolation | Browser | Internet yes; `10.10.10.1` and `192.168.0.1` no |

USB Deny can only be checked with `gpresult`: Hyper-V doesn't pass USB through and no host drives are shared with the lab.

### 8.8 Checkpoint
`WS01 - Domain joined`. Note: restoring an old checkpoint of a domain member can break the secure channel (the computer account password changes every 30 days); fix it by rejoining.

### 8.9 AD subnets (best practice)
*Tools → Active Directory Sites and Services → Sites → Subnets → New Subnet* → one per lab VLAN, all in `Default-First-Site-Name`, with a description in *Properties*: `10.10.10.0/24` (VLAN 110 - Servers), `10.10.20.0/24` (VLAN 120 - Users), `10.10.30.0/24` (VLAN 130 - DMZ), `10.10.40.0/24` (VLAN 140 - Security). With a single site clients already land in it, but AD now knows the IP plan and is ready for more sites or DCs.

**PowerShell equivalent (optional):**

```powershell
# On the host
Set-VMKeyProtector -VMName WS01 -NewLocalKeyProtector
Enable-VMTPM -VMName WS01
Set-VMNetworkAdapterVlan -VMName WS01 -Access -VlanId 120

# On DC01: pre-stage the account
New-ADComputer -Name WS01 -Path "OU=Workstations,OU=Computers,OU=Bayside,DC=corp,DC=bayside,DC=internal"

# On WS01
Add-Computer -DomainName "corp.bayside.internal" -Restart
```

## 9. LNX01 — Ubuntu Server ✅

> No GUI on Ubuntu Server: commands are mandatory here. Run them over **SSH from the admin VM** (copy/paste works); the Hyper-V console has no clipboard.

**9.1 VM** — check the virtual switch of any reused VM **before** powering it on (problem 36). New VM: Gen 2, `E:\Hyper-V\`, 2048 MB static, `LAB-INT`, 32 GB, Ubuntu Server 26.04 ISO. Before booting: 2 vCPU, VLAN 110, *Security → template **Microsoft UEFI Certificate Authority***, time synchronization off, Always start 120 s, Shut down.

**9.2 Installer** — Ubuntu Server (not minimized). *Network → eth0 → Edit IPv4 → Manual*: subnet `10.10.10.0/24`, address `10.10.10.20`, gateway `10.10.10.1`, name server `10.10.10.10`, search `corp.bayside.internal`. *Storage*: entire disk + LVM, then edit `ubuntu-lv` to the maximum size. Profile: server `lnx01`, user `lnxadmin` (passphrase). ✅ OpenSSH server. No snaps. Eject the ISO when asked.

**9.3 First steps (SSH)**
```bash
ssh lnxadmin@10.10.10.20                       # from the admin VM
sudo apt update && sudo apt full-upgrade -y
# FQDN for this host (SSSD registers DNS with it — problem 37)
sudo sed -i 's/^127.0.1.1.*/127.0.1.1 lnx01.corp.bayside.internal lnx01/' /etc/hosts
hostname -f                                    # lnx01.corp.bayside.internal
# time from DC01
echo "server 10.10.10.10 iburst prefer" | sudo tee /etc/chrony/sources.d/bayside-dc01.sources
sudo mv /etc/chrony/sources.d/ubuntu-ntp-pools.sources /etc/chrony/sources.d/ubuntu-ntp-pools.sources.disabled
sudo systemctl restart chrony
chronyc sources                                # after ~2 min: ^* DC01
```

**9.4 Join**
```bash
sudo apt install -y realmd sssd sssd-tools libnss-sss libpam-sss adcli samba-common-bin oddjob oddjob-mkhomedir packagekit krb5-user
#   default Kerberos realm: CORP.BAYSIDE.INTERNAL
realm discover corp.bayside.internal
sudo realm join --user=adm.ana.torres \
  --computer-ou="OU=Servers,OU=Computers,OU=Bayside,DC=corp,DC=bayside,DC=internal" corp.bayside.internal
realm list                                     # configured: kerberos-member
id ana.torres@corp.bayside.internal            # sg-it + dl-fs-it-modify
```

**9.5 Access, sudo, home directories, DNS**
```bash
sudo realm deny --all
sudo realm permit -g "domain admins@corp.bayside.internal"
echo '%domain\ admins@corp.bayside.internal ALL=(ALL:ALL) ALL' | sudo tee /etc/sudoers.d/90-domain-admins
sudo visudo -c
sudo pam-auth-update --enable mkhomedir
printf '%s\n' 'ad_hostname = lnx01.corp.bayside.internal' 'dyndns_update = True' 'dyndns_update_ptr = True' \
  'dyndns_refresh_interval = 43200' 'dyndns_ttl = 3600' | sudo tee -a /etc/sssd/sssd.conf
sudo systemctl restart sssd
```

**9.6 Verify** — `ssh -l adm.ana.torres@corp.bayside.internal 10.10.10.20` → `sudo whoami` = root; `ssh -l ana.torres@corp.bayside.internal 10.10.10.20` → disconnected (`journalctl -u ssh`: *Access denied … by PAM account configuration*). DC01: `LNX01` in `Servers`; DNS `lnx01` A + PTR → `lnx01.corp.bayside.internal.`. If DNS is missing: `sudo sh -c 'grep -E "Dynamic DNS|nsupdate" /var/log/sssd/*.log'` (the glob must run as root). Checkpoint `LNX01 - Domain joined`.

## 10. Backup and restore ✅

**10.1 In-guest backups (Windows Server Backup)** — done 2026-10-21
- DC01 and FS01: *Add Roles and Features → Features → Windows Server Backup*.
- Host: *Settings → SCSI Controller → Hard Drive → Add → New*, dynamic VHDX (DC01 40 GB, FS01 60 GB). In the guest: *Disk Management → Initialize (GPT)*, **no volume**.
- *Windows Server Backup → Backup Schedule → Custom*: DC01 **System state**, daily 9:00 · FS01 **Data (D:)**, 9:30 and 17:00 (moved from 12:00 on 2026-10-22: a missed start runs at boot) → *Advanced Settings → VSS Settings → **VSS full backup*** → *Back up to a hard disk that is dedicated for backups* → *Backup Once* for the first copy.
- Check *Task Scheduler → Microsoft → Windows → Backup → Settings*: *Run task as soon as possible after a scheduled start is missed* (on by default).

**10.2 Restore test — files** ✅ — delete a test folder with *Shift+Del* → *Recover → This server → latest backup → Files and folders* → original location, overwrite, ✅ restore ACLs. Verify with `icacls "<path>"` in an elevated terminal (not Explorer: never accept its *"permanently get access"* prompt).

**10.3 Restore test — System State of the DC (non-authoritative)** ✅ (2026-10-22)
1. *Backup Once → Scheduled backup options* (fresh copy, so the DC only goes back minutes).
2. ADUC: create a disabled test user (`restore.marker`) — it must be gone after the restore.
3. Hyper-V: checkpoint `DC01 - Before System State restore` (delete it once `dcdiag` is clean).
4. *msconfig → Boot → Safe boot → Active Directory repair → Restart*. Sign in as `.\Administrator` with the **DSRM** password (basic session; typed by hand).
5. **Before recovering:** *msconfig → Boot → untick Safe boot → OK → Exit without restart* — the recovery wizard restarts the server by itself, and with *Safe boot* still set it comes back in DSRM.
6. `wbadmin.msc` → *Recover → This server → <date> → System state → Original location*, **"Perform an authoritative restore" unticked** → *Recover* (~7 min) → restart.
7. Verify: the test user is gone; `\\DC01` shows NETLOGON and SYSVOL; DFS Replication event 4110 (database recovery); DHCP IPv4 green; a domain user on WS01 gets the `S:` drive; DNS Server service *Running*; `dcdiag /q` an hour later.

**10.4 Off-host copy — VM exports** ✅ (2026-10-22)
1. Every lab VM in its own folder first: *Hyper-V Manager → VM → Move… → Move the virtual machine's storage → Move all of the virtual machine's data to a single location* → `E:\Hyper-V\<VM>` (works with the VM running).
2. Delete the build checkpoints (*Delete Checkpoint Subtree*); wait for the merges.
3. *Checkpoint* on every VM → rename `phase1-complete`.
4. Right-click the `phase1-complete` **checkpoint** → *Export…* → `S:\Bayside-Lab\exports\<date>` (from the host, never from the VMs). FW01 + DC01 + FS01 + LNX01 = 151 GB. WS01 is not exported (evaluation copy; its virtual TPM would also need the host's *Shielded VM Local Certificates*).

**Possible extension** ([lab overview](lab-overview.md#possible-extensions)): OPNsense configuration exported and **sanitized** (passwords and hashes removed) before committing it — configuration as code.
