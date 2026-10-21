# Phase 1 — Network & Identity (write-up draft)

> **Status:** 🚧 Draft / working notes. Steps 0–3 done (isolated uplink, Hyper-V networking, OPNsense). Step 4 (firewall rules) ✅ done, tested and checkpointed (`FW01 - Base`). Step 5 (DC01 — AD DS + DNS) ✅ done, verified and checkpointed (`DC01 - AD DS base`). Step 6 (DHCP on DC01 + relay on OPNsense) ✅ done and tested from VLAN 120. Step 7 (OUs, users, GPOs) 🟨 structure, accounts and four GPOs done — department drive maps pending, GPOs to be verified from WS01. Step 8 (WS01, Windows 11 client) ✅ joined, verified end to end and checkpointed. Steps 9–10 (Linux client, backup) and the department drive maps from step 7 still to do.
>
> **Evidence:** screenshots are published in [`img/phase-1/`](img/phase-1/) after redaction (home-network MAC addresses, home IP ranges and device names covered). Text evidence lives in [`evidence/phase-1/`](evidence/phase-1/); anything that needed redaction is a `-REDACTED` copy. The repository is scanned with gitleaks before every push.
>
> Step-by-step build guide: [`docs/phase-1-build-guide.md`](../docs/phase-1-build-guide.md).

---

## 1. Goal

Build the network foundation for *Bayside Logistics*, a fictional small company:

- An isolated lab uplink on the physical home network, so nothing in the lab can reach real devices.
- A virtual firewall (OPNsense) that segments the company into Servers, Users, DMZ and Security VLANs.
- An Active Directory domain (`corp.bayside.internal`) with DNS, DHCP and Group Policy, plus a domain-joined Windows 11 client and Ubuntu server.

## 2. Architecture

```
Internet
   │
Ubiquiti UCG Max ── VLAN 50 (isolated, internet-only) ── 192.168.50.0/24
   │
802.1Q managed switch (VLAN 50 tagged to the host; host itself stays untagged)
   │
Hyper-V host (Windows Server 2025) — NOT part of the lab
   │
   ├── LAB-WAN (external vSwitch) ── FW01 WAN, VLAN 50, 192.168.50.2
   └── LAB-INT (private vSwitch)  ── FW01 LAN, 802.1Q trunk
                                      ├── VLAN 110 Servers   10.10.10.0/24  (DC01 10.10.10.10)
                                      ├── VLAN 120 Users     10.10.20.0/24
                                      ├── VLAN 130 DMZ       10.10.30.0/24
                                      └── VLAN 140 Security  10.10.40.0/24
```

## 3. Key design decisions

| Decision | Why |
|---|---|
| **Dedicated VLAN for the lab uplink** instead of IP-based firewall rules | Hosts on the same subnet talk at Layer 2 through the switch and never reach the gateway's firewall. An IP can also be changed from inside a compromised VM; VLAN membership is enforced by the switch. |
| **New VLAN, not an existing one** | Reusing the home DMZ or the VLAN that hosts the home DNS resolver would have put attack tools next to real services. |
| **Only the firewall's WAN is tagged into VLAN 50** | The Hyper-V host stays on the normal home network (untagged) so it can reach the NAS for backups, while the lab VMs have no path to it. The switch port to the host is a trunk with a native VLAN. |
| **Private (not internal) virtual switch for the lab** | An *internal* vSwitch gives the host a NIC inside the lab network. A *private* vSwitch only connects VMs to each other. |
| **Firewall managed only from inside the lab** | The OPNsense web UI lives on VLAN 110; the host cannot reach it by design. |
| **"Block private networks" kept ON for the WAN** | Usually disabled when the WAN sits on a private range, but here it adds another barrier: nothing from the home network can initiate connections into the firewall. Outbound traffic still works because replies are stateful. |
| **Aliases instead of raw IPs in rules** | Rules read as intent (`block → HOME_NETWORKS`) and a network change is made once, in the alias, not in every rule. |
| **Block (silent drop), not Reject, toward the home network** | Reject answers the sender and confirms something is there; a silent drop gives an attacker inside the lab nothing to work with. |
| **Second layer on the home gateway, not only on FW01** | Interface rules on FW01 do not filter traffic the firewall itself originates, and an attacker who owns FW01 also owns its rules. A control meant to survive a compromised firewall has to live on a device the lab cannot change. |
| **Gateway monitor targets `1.1.1.1`, not the upstream gateway** | The upstream gateway no longer answers ping from VLAN 50 (by design), and what matters is reaching the internet anyway. |
| **Lab is IPv4-only in Phase 1** | VLAN 50 does not hand out IPv6; DHCPv6 on the WAN only produced endless solicits (log noise, blocked-policy hits). Disabled until IPv6 is added deliberately. |
| **`.internal` instead of `.local`** | `.local` collides with mDNS; `.internal` is reserved for private use and will never resolve on the internet. |
| **VMs on a dedicated SSD** | Keeps lab I/O off the OS disk and away from network storage (iSCSI), which is used only for backups. |
| **Windows VMs activated with AVMA** | The Hyper-V host runs Datacenter edition, so guest Windows Server VMs activate against the host with Microsoft's public, generic AVMA key. No product keys inside the lab, nothing secret in the docs, and every future Windows Server VM is covered. |
| **DC01 on Desktop Experience (for now)** | Server Core is best practice for a DC (smaller attack surface, fewer patches), but Phase 1 is about learning AD through the GUI. Rebuilding a DC on Core is planned as Phase 2 material. |
| **NetBIOS name `BAYSIDE`, not the proposed `CORP`** | The wizard derives NetBIOS from the first DNS label. `BAYSIDE\user` identifies the company; renaming NetBIOS after promotion is impractical. |
| **Forest/domain functional level 2025** | Greenfield forest with a single 2025 DC — no older DCs to stay compatible with. |
| **DC uses only itself for DNS; external names go to FW01 via a forwarder** | AD's SRV records (`_ldap`, `_kerberos`, …) exist only on the DC. A DC that can fall back to an outside resolver fails intermittently. Chain: client → DC01 → FW01 (recursive Unbound) → internet. |
| **Static IPs below the DHCP pool** | `.2–.40` static servers, `.41–.245` DHCP (OPNsense default) — DC01 at `.10` can never collide with a lease. |
| **One `/16` reverse zone (`10.10.in-addr.arpa`)** | A single AD-integrated zone covers all four lab VLANs, secure updates only. |
| **Hyper-V time sync off on DC01; the PDC emulator syncs from FW01** | DC01 is the time source for the whole domain (Kerberos rejects >5 min skew). The Hyper-V integration service would impose the host clock; instead DC01 takes time from a source the lab controls (FW01, which syncs to the internet), in NTP client mode. Chain: internet → FW01 (stratum 2) → DC01 (3) → members. |
| **Client DHCP on the DC, delivered through a relay on the firewall** (not OPNsense's own DHCP) | Mirrors a typical Windows shop: leases, reservations and DNS registration live with AD (clients get the DC as DNS and the AD domain suffix), one server can serve every VLAN, and the firewall only forwards. Servers keep OPNsense's DHCP for now (only for test/admin VMs; servers are static). |
| **Users' DNS goes only to the DC** | Once DHCP hands out `10.10.10.10`, the old *USERS → firewall DNS* rule was disabled: one less path, and every lookup lands in the DC's DNS logs (useful for Phase 3 detection). |
| **Own OU tree instead of the default containers** | GPOs can only be linked to OUs (and the domain/sites); the built-in *Users* and *Computers* are plain containers. Departments as OUs also make delegation and targeting simple. |
| **Separate admin account per administrator** (`adm.` prefix) | Everyday work (mail, browsing, documents) never runs with Domain Admin rights, so a phishing payload or malicious document doesn't land with the keys to the domain. Built-in `Administrator` = break-glass only. |
| **Password policy: 14 characters, complexity, lockout 5 / 15 min** | 14 is the maximum enforceable without the *relax* setting and in line with current baselines; the lockout threshold slows online guessing without letting a single typo lock users out for long. Set in the Default Domain Policy because domain account policies only apply from the domain root. |
| **GPO naming `BAY - <scope> - <purpose>`, one purpose per GPO, unused half disabled** | Readable in any report, easy to unlink one control without touching others, and slightly faster processing. |
| **Firewall GPO not linked to the DC** | DCs need many inbound services (DNS, Kerberos, LDAP, RPC); their firewall stays on with the built-in rules instead of a generic workstation/server baseline. |
| **Computer accounts pre-staged in the target OU** | A machine that joins without a pre-created account lands in the default *Computers* container, where no GPO can be linked — it would start life without the workstation baseline (firewall, USB deny). Pre-staging puts it under policy from its first boot. |
| **Passphrases for accounts typed by hand, random strings only for service accounts** | Lab logons happen in a VM console where pasting is impossible (the logon screen has no clipboard, even over an enhanced/RDP session), and the domain locks an account after 5 bad attempts. A 4–5-word passphrase is long and easy to type; accounts nobody types (`svc-dhcp-dns`) keep long random passwords. |
| **DHCP Server service on delayed start** | On a DC the DHCP service starts before AD and DNS are answering, fails its authorization check (event 1059) and retries. Delaying it ~2 minutes removes the error from every boot; clients in this lab boot later anyway. |
| **Windows 11 Enterprise Evaluation for the workstation** | The student program gives one key per product and those keys were already in use; Home editions can't join a domain. The 90-day evaluation is free, legal and is the edition companies actually deploy. Workstations are treated as disposable — rebuilt rather than repaired, and from Phase 2 rebuilt by script. |
| **Workstation time comes from the domain, not the hypervisor** | Hyper-V time synchronization is off on WS01 too, so it follows the domain hierarchy (internet → FW01 → DC01 → members); `w32tm /query /source` returns DC01. |
| **Standard users on the basic console; enhanced (RDP) sessions only for admin accounts** | Hyper-V's enhanced session is RDP under the hood, so Windows enforces *Allow log on through Remote Desktop Services*. Granting that right to ordinary users for convenience would widen the remote attack surface. |

## 4. Steps completed

### 4.1 Home network: isolated uplink
1. Created VLAN 50 on the UniFi gateway with network isolation, internet access only and public DNS resolvers.
2. Added VLAN 50 as **tagged** on the gateway uplink and on the host's switch port (trunk, native VLAN unchanged).

### 4.2 Host preparation
1. Found that the Hyper-V host was itself the **domain controller** of an old practice domain. Demoted it, removed AD DS and DNS, and kept it as a standalone Hyper-V host.
2. Moved existing VMs off the OS disk and the iSCSI LUN to a dedicated SSD (measured ~1 GB/s sequential, ~40 MB/s 4K Q1T1).
3. Verified the NIC driver supports 802.1Q tagging ("Priority & VLAN" enabled).
4. Disabled USB selective suspend and set the High Performance power plan (the SSD is USB-attached).

### 4.3 Hyper-V networking
1. Renamed the existing external vSwitch to `LAB-WAN` (management OS sharing on, no VLAN for the host).
2. Converted the old internal vSwitch to a **private** vSwitch, `LAB-INT`.

### 4.4 FW01 — OPNsense 26.7
1. Gen 2 VM, 2 vCPU, 4 GB RAM, 32 GB disk, Secure Boot off.
2. WAN NIC: `LAB-WAN`, access VLAN 50, static MAC (for a DHCP reservation on the gateway).
3. LAN NIC: `LAB-INT`, configured as an **802.1Q trunk** (VLANs 110–140) — this can only be set and verified with PowerShell:

   ```powershell
   Get-VMNetworkAdapter -VMName FW01 | Where-Object SwitchName -eq "LAB-INT" |
     Set-VMNetworkAdapterVlan -Trunk -AllowedVlanIdList "110,120,130,140" -NativeVlanId 1
   Get-VMNetworkAdapterVlan -VMName FW01
   ```

4. Installed OPNsense on ZFS, created the four VLAN sub-interfaces on `hn1` and assigned WAN/LAN/OPT1–3 from the console.
5. **Validation:** the WAN received a DHCP lease from VLAN 50 — proof that the tagged path works end to end (gateway → switch → NIC driver → Hyper-V → firewall).
6. Set the LAN IP, then completed the initial wizard and interface configuration from the web UI, reached from a Windows VM placed on VLAN 110.

### 4.5 Firewall rules (step 4)
1. Created aliases: `HOME_NETWORKS` = `192.168.0.0/16` (every home range, including the VLAN 50 uplink), `LAB_NETS` = `10.10.0.0/16`, `DC_SERVERS` = `10.10.10.10`.
2. On the **Servers** interface: `Block` · in · IPv4 · source *Servers net* → destination `HOME_NETWORKS`, logging on, **placed above** the default *allow LAN to any* rules. OPNsense rules are *quick* (first match wins), so a block below an allow-any never fires.
3. USERS, DMZ and Security have no pass rules yet, so they already deny everything by default.
4. **Isolation test #2** from VLAN 110: internet ✅ (`1.1.1.1`, TTL 55); home gateway `192.168.0.1`, NAS and the VLAN 50 gateway `192.168.50.1` all time out ✅.
   Opening the gateway's web UI from the lab browser ends in `ERR_CONNECTION_TIMED_OUT`, and the firewall live log shows each attempt hitting the block rule. The log also shows the *Block vs Reject* difference in practice: the browser keeps retrying the TCP handshake (same source ports repeating) because a silent drop gives it no answer, so it only gives up on timeout instead of failing fast with "connection refused".
5. **Gap found:** a ping from FW01 itself (*Interfaces → Diagnostics → Ping*, source `192.168.50.2`) still reached the home gateway — traffic originated by the firewall never enters the Servers interface, so the lab rule does not apply to it.
6. **Second layer on the UniFi gateway** (zone-based firewall, *Internal → Gateway*), placed above the built-in *Allow All Traffic*:
   - `Lab VLAN50 - allow DHCP to gateway` — Allow · IPv4 · UDP → Gateway port 67 (so FW01's WAN can keep its DHCP lease).
   - `Lab VLAN50 - block gateway` — Block · IPv4+IPv6 · all protocols → Gateway.
7. **Re-test from FW01:** gateway `192.168.0.1` → 100 % loss; `1.1.1.1` → 0 % loss. The UniFi block policy shows the hits.
8. FW01 gateway monitoring switched on with **Monitor IP `1.1.1.1`** (it was disabled by default); status online, ~6.6 ms RTT.
9. Forced DHCP renew of the WAN with the block policy active: WAN back on `192.168.50.2`.
10. WAN **IPv6 configuration set to None** (lab is IPv4-only for now).
11. **Finding — mDNS leak into the lab:** while investigating hits on the block policy, a packet capture on FW01's WAN (IPv6 only) showed the *home gateway* sending mDNS (`ff02::fb`, UDP 5353) into VLAN 50: names, IPs and services of real home devices (a Chromecast speaker, a phone, an SMB file share). The gateway's mDNS proxy/reflector included the lab VLAN, so the "isolated" network was passively receiving an inventory of the home network (MITRE ATT&CK T1018 — Remote System Discovery, without sending a packet). **Fix:** gateway mDNS proxy set to **Off**. Re-capture: empty.
12. **Residual chatter, accepted:** the gateway still sends its own discovery broadcasts into VLAN 50 (Ubiquiti discovery probes, UDP 10001). They reveal only that a Ubiquiti gateway sits at `192.168.50.1` — which the lab already knows — and FW01's WAN drops unsolicited inbound traffic by default. Accepted as low risk. These broadcasts are also what kept the block-policy counter ticking (problem 17).
13. **DHCP renewal test** (the *allow DHCP* policy had 0 hits because manual renews and reboots restart the client, which uses *broadcast*; unicast renewals only happen at T1 = half the 24 h lease). Temporarily cut the VLAN 50 lease time from 86400 s to 120 s: the UniFi flow log shows FW01 → `192.168.50.1:67` *DHCP Client* flows **allowed**, each with request + reply (2 packets), and the *allow DHCP* policy now shows hits. The two-policy design works as intended: unicast renewals pass, everything else to the gateway is blocked. Lease time restored to 86400 s.
14. **Per-VLAN rules** (default deny on every interface, open only what each zone needs):

    | Order | Interface | Action | Source → Destination | Purpose |
    |---|---|---|---|---|
    | 1 | Servers, USERS, DMZ, Security (floating) | Block, log | `LAB_NETS` → `HOME_NETWORKS` | The lab never reaches the home network |
    | 2 | USERS | Pass | USERS net → USERS address, TCP/UDP 53 | DNS to the firewall (until DC01 exists) |
    | 3 | USERS | Pass | USERS net → `DC_SERVERS` | Domain logon / GPO — any port in Phase 1, to be tightened |
    | 4 | USERS | Block, log | USERS net → `LAB_NETS` | Users can't reach servers, DMZ, Security or the firewall's admin UI |
    | 5 | USERS | Pass | USERS net → any | Internet |
    | 6–8 | DMZ | Pass DNS / Block `LAB_NETS` (log) / Pass any | | A compromised DMZ host can't pivot inside |
    | 9 | Security | Pass | Security net → any | Monitoring and attack simulation (Phase 3); home still blocked by rule 1 |
    | — | Servers | Disabled | *Default allow LAN IPv6* | Lab is IPv4-only |

    Applying the lab → home block to four interfaces turned it into a **floating rule**, which OPNsense evaluates before any interface rule — so ordering mistakes on individual interfaces can't undo it. The firewall's own interface IPs live inside `LAB_NETS`, so rule 4 also hides the admin UI from users; rule 2 is placed above it to keep DNS working.
15. **USERS test** (Windows VM moved to VLAN 120 with a static `10.10.20.50`): web browsing and DNS via `10.10.20.1` ✅; firewall web UI, `10.10.10.1`, the home gateway and even a ping to its own gateway ❌ (ICMP to the firewall intentionally not allowed). The live log shows each block with its rule label.
16. *Note for later hardening:* when the VM went back to VLAN 110 still holding the USERS address, its HTTPS to the firewall was passed by OPNsense's **anti-lockout rule** (which accepts any source on the LAN interface), while its DNS was dropped by the default deny. The anti-lockout rule is a safety net; once management access is planned (e.g. from DC01 / an admin host), replace it with an explicit rule limited to admin sources.
17. **State saved:** encrypted (AES-256) OPNsense configuration backup kept outside the repo, and a Hyper-V checkpoint `FW01 - Base`. The backup left the isolated VM through the Hyper-V enhanced-session clipboard — the only host↔lab channel, opened from the host side. Rule adopted: never leave host drives redirected into lab VMs (in Phase 3 they would be a bridge for simulated malware).

### 4.6 DC01 — Active Directory + DNS (step 5)
1. **VM:** Gen 2, Secure Boot on, 2 vCPU (the wizard silently defaults to 8 — settings reviewed before first boot), 4 GB static RAM, 60 GB disk, `LAB-INT` access VLAN 110. Integration services: *Time synchronization* **off**, *Data Exchange* on (needed by AVMA), *Guest services* off (no host→VM file channel). Automatic start with a 60 s delay so FW01 boots first; automatic stop = guest shutdown.
2. **OS:** Windows Server 2025 Standard (Desktop Experience), activated through **AVMA** against the Datacenter host.
3. **Network:** before setting the static IP, DC01 got a DHCP lease from OPNsense on VLAN 110 — proof that the access VLAN works end to end. Static `10.10.10.10/24`, gateway `10.10.10.1`. Checkpoint `DC01 - Pre AD DS`.
4. **Promotion (GUI wizard):** new forest `corp.bayside.internal`, NetBIOS `BAYSIDE`, functional level 2025, DNS + Global Catalog. The only prerequisite warning was the expected DNS delegation one (the parent zone `bayside.internal` doesn't exist). The wizard's *View script* output is kept in `scripts/phase-1/dc01-install-addsforest.ps1` as the seed for Phase 2 automation.
5. **DNS after promotion:** client DNS `10.10.10.10` + `127.0.0.1`; forwarder `10.10.10.1` (created automatically from the pre-promotion DNS); reverse zone `10.10.in-addr.arpa` with a PTR for DC01; the network profile switched to *Domain*.
6. **Time:** `w32tm` configured with `10.10.10.1,0x8`, manual sync, reliable. Result: source `10.10.10.1`, stratum 3, peer active in client mode (`scripts/phase-1/dc01-configure-time.ps1`).
7. **Verification:**
   - DNS *Monitoring* tab: simple and recursive query **Pass** (the recursive test proves DC01 → FW01 → internet).
   - `dcdiag`: every test passed except **SystemLog** and **DFSREvent**, which look at the last 24 h and therefore include the promotion itself (first-boot DNS timeouts and SRV-registration errors before the DNS service had loaded its AD zones, a Hyper-V write-cache warning, known DCOM noise). The SRV records were then checked in DNS Manager: `_ldap`, `_kerberos`, `_kpasswd`, `_gc` all present and dynamic. Second run two days later (`95-…txt`): **DFSREvent now passes**; SystemLog still fails, this time on the same day's boot events (problems 29 and 30). The lab host is shut down every night, so "24 h without a reboot" never happens — the real target is a clean shutdown and a clean boot that log no errors.
   - **Isolation from the DC:** web browsing works; the home gateway times out (floating rule `LAB_NETS → HOME_NETWORKS`).
8. Checkpoint `DC01 - AD DS base`.

### 4.7 DHCP on DC01 + DHCP relay on OPNsense (step 6)
1. **Why a relay:** a client with no address sends DHCP DISCOVER as a broadcast (`0.0.0.0 → 255.255.255.255`), and broadcasts stay inside their VLAN. The DHCP server lives on Servers (VLAN 110) while the clients live on USERS (VLAN 120). FW01 listens on USERS, forwards each request as **unicast** to `10.10.10.10` and stamps it with **giaddr = `10.10.20.1`**; DC01 picks the scope whose subnet contains the giaddr and answers the relay, which hands the offer back to the client. One central DHCP server can then serve any number of VLANs.
2. **DHCP Server role** installed on DC01 from Server Manager; the post-install wizard created the *DHCP Administrators / DHCP Users* groups and **authorized** the server in AD (an unauthorized Windows DHCP server in a domain refuses to hand out leases — protection against rogue servers). Service restarted so the groups take effect.
3. **Scope `USERS`:** `10.10.20.100–.200` /24 (`.2–.99` left for static devices), 8-day leases, options 003 router `10.10.20.1`, 006 DNS `10.10.10.10`, 015 domain `corp.bayside.internal`.
4. **OPNsense:** confirmed Dnsmasq has no DHCP range on USERS (a relay and a DHCP server can't share an interface), then *Services → DHCRelay*: destination `DC01` = `10.10.10.10`, relay on **USERS** → DC01, no agent information (option 82). Service status green.
5. **No new firewall rules were needed:** the forwarded request is originated by the firewall itself, DC01's reply enters through Servers (already allowed toward the rest of the lab), and the DHCP role opens UDP 67 in the Windows firewall on its own.
6. **Test** (Windows VM moved to VLAN 120, adapter disabled/enabled to force a new DISCOVER, since changing the VLAN doesn't drop the link): lease `10.10.20.100` with **DHCP server `10.10.10.10`** — the lease came from a server on another VLAN, through the relay — gateway `10.10.20.1`, DNS `10.10.10.10`, suffix `corp.bayside.internal`, 8-day lease. Web browsing works, so the DNS chain client → DC01 → FW01 → internet is proven too. The lease shows up in the DC01 console.
7. **Hardening:** with clients now using only DC01 for DNS, the USERS rule *Allow users → firewall DNS* was **disabled** (kept, not deleted). USERS now allows only DC01, blocks the rest of the lab, and allows the internet.
8. Encrypted OPNsense backup and checkpoints `DC01 - DHCP` / `FW01 - DHCP`.

### 4.8 OUs, users and Group Policy (step 7)
1. **AD Recycle Bin** enabled first (Active Directory Administrative Center). Deleted objects can then be restored with group memberships and attributes intact — before it, recovering a deleted user or OU means an authoritative restore from backup.
2. **OU tree** `Bayside → Users (IT, Operations, Finance) · Groups · Computers (Workstations, Servers) · Service Accounts`, all protected from accidental deletion. The built-in *Users* and *Computers* are containers, not OUs, so no GPO can be linked to them.
3. **Groups and users** (fictional): global security groups `SG-IT`, `SG-Operations`, `SG-Finance`; four users with temporary 14+ character passwords and *change at next logon*.
4. **Separate admin account:** `adm.ana.torres` is the only new member of *Domain Admins*; the same person's everyday account (`ana.torres`) has no admin rights. The built-in `Administrator` is kept as a break-glass account.
5. **Service account `svc-dhcp-dns`** (long random password, never expires, cannot be changed by the user, no privileged groups) set as the DHCP server's **DNS dynamic-update credentials**, so records registered on behalf of clients are owned by a low-privilege account instead of the DC's computer account (Best Practices Analyzer recommendation when DHCP runs on a DC).
6. **GPOs:**

   | GPO | Linked to | Settings |
   |---|---|---|
   | Default Domain Policy (edited) | Domain | Passwords: history 24, max age 365 d, min age 1 d, **min length 14**, complexity on, reversible encryption off. Lockout: **5 attempts**, 15 min duration, 15 min reset, *Allow Administrator account lockout* on |
   | `BAY - Logon Banner` | Domain | Interactive logon title + legal notice text |
   | `BAY - Windows Firewall` | `Bayside/Computers` | Domain / Private / Public: on, inbound block, outbound allow |
   | `BAY - Workstations - USB Deny` | `Bayside/Computers/Workstations` | *All Removable Storage classes: Deny all access* |

   The three new GPOs contain only computer settings, so their user half is disabled (*GPO Status*). Each GPO was reviewed in GPMC's *Settings* report before being considered done. The firewall GPO is deliberately not linked to *Domain Controllers*.
7. Checkpoints `DC01 - OUs users` and `DC01 - GPOs`. Verification (`gpresult /r`, logon banner, firewall state) happens on WS01 in step 8.

### 4.9 WS01 — Windows 11 client (step 8)
1. **Admin account first use:** `adm.ana.torres` signed in on DC01 for the first time and changed its temporary password (an account flagged *must change password at next logon* can't be used as domain-join credentials). From here on, administration uses this account instead of the built-in `Administrator`.
2. **DC boot hygiene:** after the second `dcdiag`, the DHCP Server service was set to *Automatic (Delayed Start)* (problem 30).
3. **Computer account pre-staged** in `Bayside/Computers/Workstations` (ADUC → *New → Computer*; the right to join it left with Domain Admins). Since the 2022 domain-join hardening (KB5020276), an existing computer account can only be reused by its creator or a Domain Admin.
4. **VM:** Gen 2, 2 vCPU (the wizard defaulted to 8 again), 6 GB static RAM, 80 GB dynamic disk, `LAB-INT` access VLAN 120, Secure Boot + **virtual TPM** (Windows 11 requirement), time synchronization off, automatic stop = guest shutdown (the default was *Save*).
5. **OS:** Windows 11 Enterprise **Evaluation** 25H2, local account `LocalAdmin` only. Still in setup, the VM already had `10.10.20.101`, DNS `10.10.10.10` and the AD suffix — the relay serves any client on VLAN 120, domain member or not.
6. **Join:** *System Properties → Change → Domain* with the separate admin account. The logon banner appeared on the very first boot after the join — the machine had found the DC through DNS, authenticated with its computer account and pulled policy from SYSVOL.
7. **Verification:**
   - DHCP lease from server `10.10.10.10` (through the relay); the lease, a dynamic A record and a PTR record appear on DC01. The PTR's **owner is `svc-dhcp-dns`** — the low-privilege DNS-update account configured in step 7 works.
   - `gpresult /r` as the standard user: `OU=IT`, member of `SG-IT`, no user-side GPOs (expected: the BAY GPOs are computer-only). Elevated `gpresult /r /scope computer`: `CN=WS01,OU=Workstations…`, all **four GPOs applied** (Default Domain Policy, Logon Banner, Windows Firewall, USB Deny).
   - Windows Firewall: *Domain* profile active, on, inbound blocked, *managed by your system administrator* — the user can't turn it off.
   - `w32tm /query /source` → `DC01.corp.bayside.internal`.
   - ADUC shows the OS on the pre-staged object (Windows 11 Enterprise Evaluation, 10.0 26200) — and a built-in **LAPS** tab, noted for Phase 3.
   - Isolation from VLAN 120: internet works; the home gateway and the firewall's web UI (`10.10.10.1`) time out.
   - The enhanced (RDP) console refused the standard user (*"you need the right to sign in through Remote Desktop Services"*), confirming that the Hyper-V enhanced session is an RDP logon.
8. Checkpoints `WS01 - Pre domain` and `WS01 - Domain joined`.
9. **AD subnets:** one subnet per lab VLAN in *Active Directory Sites and Services* (`10.10.10.0/24` Servers, `10.10.20.0/24` Users, `10.10.30.0/24` DMZ, `10.10.40.0/24` Security), all mapped to the default site. With a single site, clients already land in it — but the IP plan now lives in AD, and the domain is ready for a second site or DC.

## 5. Problems & fixes

| # | Problem | Root cause | Fix |
|---|---|---|---|
| 1 | Hyper-V host was an AD domain controller | Leftover from an earlier practice domain; the DC also had a DHCP address and pointed DNS at a home resolver | Demoted it (last DC in domain, removed DNS zone and app partitions), removed the AD DS and DNS roles; the lab DC will be a VM behind the firewall |
| 2 | Windows' built-in extractor produced a folder instead of an ISO | It decompressed the `.bz2` **and** opened the ISO, extracting its contents | Used 7-Zip to extract only the `.iso` file |
| 3 | `vm_fault: pager read error, pid 1 (init)` flooding the console | The ISO was ejected while the live installer was still running from it | — |
| 4 | VM stuck in "Shutting Down"; GUI *Turn Off* and `Stop-VM -TurnOff -Force` both failed with *InvalidState* | A pending shutdown request locks state changes, and the hung guest never answers it | Forced the VM off by terminating **only that VM's worker process** (`vmwp.exe`), matched by its VM ID: `$id = (Get-VM FW01).Id; Get-CimInstance Win32_Process -Filter "Name='vmwp.exe'" \| Where-Object CommandLine -match $id \| ForEach-Object { Stop-Process -Id $_.ProcessId -Force }` — no impact on the host or other VMs |
| 5 | VM fell back to **PXE boot** | The installation never completed because of problem 3 | Reinstalled. Rule adopted: **attach/eject ISOs only while the VM is off** |
| 6 | OPNsense defaulted to LAN = `hn0`, WAN = `hn1` (reversed) | Default assignment order; the "WAN" got no DHCP lease because it was actually the trunk | Identified the real WAN by its static MAC and reassigned interfaces |
| 7 | Hyper-V GUI shows the trunk NIC as "no VLAN" | The GUI only supports access mode | Verify with `Get-VMNetworkAdapterVlan`; never touch that NIC's VLAN box in the GUI or it reverts to access mode |
| 8 | **Isolation test:** from VLAN 110, internet worked and the NAS was unreachable, but the **home gateway's own IP answered** (TTL 63 = one hop through FW01) | The gateway's "isolate network" blocks traffic to *other hosts*, not to the gateway itself, so its management interface was reachable from the lab | Defense in depth: (1) ✅ OPNsense rule blocking lab VLANs → `HOME_NETWORKS`, verified by isolation test #2 (gateway now times out); (2) ✅ gateway-zone policy on the UniFi side allowing VLAN 50 only DHCP to the gateway, verified from FW01 itself (problem 12) |
| 9 | Rule editor rejected the rule: *"Received-on is only valid for out direction rules"* | Filled **Interface (origin)** as well as **Interface (rule)**; *origin/received-on* is only for outbound rules that match on the ingress interface | Left *Interface (origin)* empty |
| 10 | New block rule landed at the bottom of the list, where it would never fire | In OPNsense 26.7 (new rules GUI) a new rule is appended **below** the default *allow LAN to any* rules; with first-match (*quick*) evaluation the allow rule wins | Selected the rule and used *move before* to put it first, then applied |
| 11 | Even in the right order, the first re-test still reached the gateway (TTL 63) | The rules were applied, but the **aliases were not**: the `HOME_NETWORKS` table was never loaded into the packet filter (Loaded# empty), so the rule meant "block traffic to *nothing*" and matched no packets. Aliases and rules are applied separately in OPNsense | Clicked **Apply** on *Firewall → Aliases* (Loaded# = 1), re-tested: gateway blocked. Lesson: after a change, check the alias is actually loaded and re-test — a rule that looks right in the GUI can still match nothing |
| 12 | After the lab rule worked, a ping **from FW01 itself** still reached the home gateway | Interface rules filter traffic *entering* an interface; packets originated by the firewall leave via the WAN without crossing the Servers interface | Expected behaviour, not a bug — closed with a second layer on the UniFi gateway (problem 8) |
| 13 | OPNsense ping tool rejected source `WAN` (*"Provide a valid source address"*) | In 26.7 the field takes an IP address, not an interface name | Used `192.168.50.2` |
| 14 | Forced DHCP renew logged `Critical: dhclient exiting` / `refusing to set inet gateway on addressless wan` | Normal teardown when the interface is reloaded: the old client exits when its address is removed, a new one requests the lease again (those lines are *Informational*, hidden by the default severity filter) | Verified the WAN came back on `192.168.50.2`; read logs with all severities before calling something a failure |
| 15 | `dhcp6c` sending *Solicit* on the WAN forever, and those packets hitting the UniFi block policy | WAN IPv6 type was DHCPv6 but VLAN 50 does not offer IPv6 | Set WAN IPv6 configuration to **None** |
| 16 | **mDNS from the home gateway reaching the isolated lab VLAN** (device names, IPs, an SMB share) | The gateway's mDNS proxy was enabled for all VLANs, including the lab uplink. Network isolation blocks *connections*, but the gateway itself was re-broadcasting discovery data into VLAN 50 | Gateway mDNS proxy → **Off** — cross-VLAN casting isn't used at home, so the feature was pure attack surface (alternative if it's ever needed: *Custom* scope with only the home VLANs that need it, never the lab, DMZ or servers). Verified with a second capture: no mDNS on the WAN |
| 17 | Block-policy hit counter on the gateway kept rising with no tests running (~60/min, then ~14/min) | Not FW01. A capture on FW01's WAN filtered on the gateway IP showed **zero packets from FW01 to the gateway** — only the gateway's *own* periodic broadcast/multicast into VLAN 50 (Ubiquiti device-discovery probes to `233.89.188.1` / `255.255.255.255` UDP 10001, another multicast to `224.0.37.42`, an occasional mDNS query). Their source `192.168.50.1` sits inside the HomeLab_VLAN subnet and the destination is local to the gateway, so the policy counts them. The rate matches (~18 packets/min in the capture vs ~14 hits/min), and it dropped by ~75 % the moment the mDNS proxy (which was flooding VLAN 50) was turned off. **Definitive proof:** the counter kept climbing at the same ~14/min overnight (2,568 → 11,211) **while the Hyper-V host — and therefore FW01 — was powered off** | Harmless self-traffic; nothing to fix. Two lessons: (1) the UniFi counters refresh in ~5-minute batches, so "Last hit" and apparent bursts are artefacts of the tool; (2) a packet capture settles what dashboards can only suggest |
| 18 | AVMA product key rejected at setup ("6 characters left") | Pasted with Hyper-V *Clipboard → Type clipboard text*, which dropped the first characters. Before the enhanced session exists, that is the only clipboard path into a VM | Typed the key by hand. Rule adopted: type passwords by hand in a basic-session console (a truncated password would be set silently and lock the account), keep them alphanumeric until the enhanced session works, and log in once immediately to verify |
| 19 | DC01's first DHCP lease was `10.10.10.205`, outside the documented `.100–.199` pool | The notes were wrong: the real Servers pool was the OPNsense wizard default, `.41–.245` | Checked the pool in *Services → Dnsmasq DNS & DHCP → DHCP ranges* before fixing the static IP (`.10` is outside), corrected the docs. Lesson: verify the device, not the notes |
| 20 | *Update associated pointer (PTR) record* on DC01's existing A record created nothing; the manually created PTR first showed an empty *Data* column | The checkbox on an existing record doesn't always trigger the PTR update; the blank column was a console refresh glitch | Created the PTR with *New Pointer (PTR)* (host name picked with *Browse*), refreshed (F5): `10.10.10.10 → dc01.corp.bayside.internal` |
| 21 | After configuring `w32tm`, DC01 kept using **Local CMOS Clock** and advertised itself as **stratum 1 ("radio clock")** | All commands were pasted at once, so `/resync` ran the instant `w32time` restarted, while the peer was still *Pending* ("no time data was available"). Meanwhile the PDC falls back to its own clock — and with `/reliable:yes` the whole domain would trust an unsynchronised clock | `w32tm /stripchart` proved FW01 answers NTP (offset ~0.16 s); waited and ran `w32tm /resync /rediscover` → source `10.10.10.1`, stratum 3, client mode. During troubleshooting the `,0x8` flag (client mode) was added **at the same time**, so it's not certain which change fixed it; `0x8` stays as the recommended setting for a non-Windows NTP server. Lesson: change one variable at a time |
| 22 | `dcdiag` reported an unclean shutdown of DC01 (Event 41) before the promotion | Most likely the Hyper-V host was shut down while DC01 was running and the guest didn't finish a clean shutdown in time | No damage (taken before AD DS was installed). Watch for repeats; if it happens again, review the automatic stop action / shut DC01 down before the host |
| 23 | DHCP scope option 006 came out as `10.10.10.10, 10.10.10.10` without anything being typed | The *New Scope* wizard pre-fills the DNS list from the server's own DNS settings (`10.10.10.10` + `127.0.0.1`); loopback can't be handed to clients, so it is most likely replaced by the server's IP — producing a duplicate | Removed the duplicate in *Scope Options*. Harmless, but a client would retry the same server as its "secondary". Another wizard default worth reviewing |
| 24 | The test client's lease was registered as **`PC-USER-01.cyberlab.local`** | The Windows "template" VM is actually a member of the old practice domain that lived on the Hyper-V host (problem 1): it still carries that hostname and DNS suffix and sends them in the DHCP request | No impact on the lab (DC01 can't register a name in a zone it doesn't host, so `corp.bayside.internal` stays clean). Confirms that VM must not be the base image for WS01 — it will be rebuilt from clean media and sysprepped. Side lesson: DHCP lease tables are an inventory source that reveals stale configuration (and, for an attacker, hostnames and old domain names) |
| 25 | Creating the `Users` OU failed: *"The specified local group already exists"* | Picked **New → Group** instead of **New → Organizational Unit** in the same context menu; group names must be unique in the domain and `BUILTIN\Users` exists | Cancelled and created the OU. An OU and a group can share a name (different object classes); two groups can't |
| 26 | DHCP *DNS dynamic update credentials* rejected with *"user name or password is incorrect"*; the masked field also showed a different number of asterisks each time | The dialog **validates the credentials against AD** on OK — the password typed didn't match the account's. The asterisk count is not the real length (a stored credential is shown as a fixed placeholder) | Reset the account password in ADUC and pasted the same value from the password manager into both places; accepted. Lesson: trust the validation and the password manager, not the mask |
| 27 | GPMC's *Settings* tab showed an Internet Explorer block page instead of the GPO report | The report is rendered as an internal page (`about:security_mmc.exe`) and **IE Enhanced Security Configuration** blocks it on Windows Server | Added only that page to the trusted sites (*Add…*). IE ESC stays on — a DC must not be used for browsing |
| 28 | GPMC's *Settings* report for the firewall GPO listed, besides the three profiles, *Administrative Templates → Network Connections → Windows Defender Firewall → Domain Profile → Protect all network connections: Enabled*. Taken for a stray legacy setting and set to *Not Configured* — after which the report showed **Domain profile → Firewall state: Not Configured** | Not a second setting: the legacy (XP-era) template and the modern *Windows Defender Firewall with Advanced Security* node write **the same registry value** (`HKLM\Software\Policies\Microsoft\WindowsFirewall\DomainProfile\EnableFirewall`). The report simply renders that one value twice; only *Domain* appears because it's the only profile name both share. "Cleaning" the legacy view deleted the modern Domain-profile setting | Set *Domain Profile → Firewall state = On* again in the modern node; the legacy line reappeared, confirming the cause, and is left as is. Caught because the report was re-checked after the change. Lesson: understand where a setting is stored before "cleaning" it, and re-verify after every change |
| 29 | Second unexpected shutdown of DC01 (events 41 + 6008), found by the second `dcdiag`; the VM was back 46 s later | **Turn Off** was pressed in the Hyper-V toolbar while switching to an enhanced session — the equivalent of pulling the power cord on a domain controller. Switching session type only reconnects; it never needs a power action | No damage (the AD database replays its transaction logs; every other `dcdiag` test passed). Rule adopted: restart or shut down DC01 from inside Windows or with *Shut Down*; *Turn Off* / *Reset* only for a hung VM. Pending: clean `dcdiag` after a normal nightly shutdown |
| 30 | `dcdiag` SystemLog also showed **DHCP event 1059** (*failed to see a directory server for authorization*) twice on **every** boot | Boot-order race: the DHCP Server service starts before AD DS and DNS are answering (DNS timeouts for `_ldap._tcp.dc._msdcs…` appear in the same second), fails the authorization check, and retries later | DHCP Server service set to **Automatic (Delayed Start)** in `services.msc`. To verify on the next boot: no 1059, and the server still authorized (green IPv4 / event 1044) |
| 31 | The first interactive logon on WS01 was made with **`adm.ana.torres` (Domain Admin)** instead of the everyday account | The admin user name was typed at the logon screen; Domain Admins can log on anywhere because the join adds them to the local *Administrators* group | Signed out and used `ana.torres`. Why it matters: an interactive logon leaves the account's credentials in the workstation's LSASS memory, so a compromised PC would hand over the whole domain (MITRE T1003.001). Planned for Phase 3: a workstation-only admin group, a GPO denying Domain Admins logon on `Workstations`, and Windows LAPS for the local admin |
| 32 | The first secret scan of the repository (`gitleaks git`) reported a **generic API key** in the build guide | A false positive: the match was Microsoft's **public, generic AVMA client key** for Windows Server 2025 Standard, published by Microsoft for every Datacenter Hyper-V host. It grants nothing on its own | Reviewed the finding instead of reacting to it: kept the key (the guide needs it), did not disable the scan or the rule, and added the finding's fingerprint to a **`.gitleaksignore`** file with a comment explaining why. Re-scan: `no leaks found`, and any *new* secret anywhere in the repo would still be reported. Lesson: a scanner's finding is a question, not a verdict — triage it, document the decision in the repo, and keep the control on |

## 6. Lessons learned

- *TODO — write in your own words at the end of the phase.* Ideas: Layer 2 vs Layer 3 isolation; why the hypervisor host must stay out of the lab; GUIs can hide configuration (trunk mode); state changes on install media should only happen with the VM powered off. Firewall rules are first-match, and a rule that *looks* right proves nothing until a test shows it blocking. Isolation that blocks connections can still leak information (the gateway's mDNS proxy broadcast the home inventory into the lab) — a packet capture shows what policies and dashboards don't. Interface rules don't cover traffic the firewall originates — controls that must survive a compromised firewall belong on another device. A DC's time and DNS settings are infrastructure for the whole domain, not local preferences. Verify the device, not the notes (the DHCP pool). Change one variable at a time when troubleshooting (the NTP fix). Wizards have defaults worth reviewing (8 vCPUs, NetBIOS `CORP`, a duplicated DNS option). Broadcast protocols stop at the VLAN boundary — DHCP relay and *giaddr* are how a central server still serves every segment. Old lab leftovers surface in unexpected places (a DHCP lease named after a deleted domain). Review what a GPO really contains (the *Settings* report) — and know how it's stored before "cleaning" it: two GUI views can be one registry value. Separate admin accounts and service accounts are cheap controls with a big payoff. A VM's logon screen has no clipboard, even over RDP — choose passwords for how they will actually be entered. In a lab that is powered off every night, a "last 24 h" health check needs clean boots, not long uptimes; and the power buttons of a hypervisor console are the power cord of a server. A domain join is only as good as its verification: OU placement, applied GPOs, firewall profile, time source, DNS records and isolation each need their own check. Where you sign in with a privileged account matters as much as its password.

## 7. Evidence (screenshot checklist)

Every screenshot below is published, redacted where needed (home-network MAC addresses, home IP ranges and device names covered; host taskbar cropped), in [`img/phase-1/`](img/phase-1/). Unredacted originals are kept offline. ✅ = captured, ⬜ = still needed.

| Evidence | File | |
|---|---|---|
| UniFi VLAN 50 settings (isolation, internet only, DHCP guarding) | [`01b-unifi-vlan50-config-AFTER.png`](img/phase-1/01b-unifi-vlan50-config-AFTER.png) | ✅ |
| UniFi VLAN 50 DNS (1.1.1.1 / 9.9.9.9, no auto DNS) | [`01c-unifi-vlan50-dns.png`](img/phase-1/01c-unifi-vlan50-dns.png) | ✅ |
| Switch VLAN list incl. VLAN 50 | [`03-switch-vlan-list.png`](img/phase-1/03-switch-vlan-list.png) | ✅ |
| Switch port VLAN table — before / after | [`04-switch-port-vlan-BEFORE.png`](img/phase-1/04-switch-port-vlan-BEFORE.png), [`04b-switch-port-vlan-AFTER.png`](img/phase-1/04b-switch-port-vlan-AFTER.png) | ✅ |
| Host was a DC (before) | [`07-host-server-manager-with-adds.png`](img/phase-1/07-host-server-manager-with-adds.png) | ✅ |
| Host after demotion | [`09-host-server-manager-after-demote.png`](img/phase-1/09-host-server-manager-after-demote.png) | ✅ |
| SSD benchmark | [`10-usb-ssd-crystaldiskmark.png`](img/phase-1/10-usb-ssd-crystaldiskmark.png) | ✅ |
| NIC VLAN support | [`13-host-nic-priority-vlan.png`](img/phase-1/13-host-nic-priority-vlan.png) | ✅ |
| vSwitches — before / after (LAB-WAN external, LAB-INT private) | [`12-hyperv-virtual-switches-BEFORE.png`](img/phase-1/12-hyperv-virtual-switches-BEFORE.png), [`12b-hyperv-virtual-switches-AFTER.png`](img/phase-1/12b-hyperv-virtual-switches-AFTER.png) | ✅ |
| FW01 WAN NIC: LAB-WAN, VLAN 50 | [`27-fw01-wan-adapter-vlan50.png`](img/phase-1/27-fw01-wan-adapter-vlan50.png) | ✅ |
| FW01 WAN NIC: static MAC | [`28-fw01-wan-static-mac.png`](img/phase-1/28-fw01-wan-static-mac.png) | ✅ |
| `Get-VMNetworkAdapterVlan` output (Access 50 / Trunk 1,110–140) | [`29-fw01-get-vmnetworkadaptervlan.png`](img/phase-1/29-fw01-get-vmnetworkadaptervlan.png) | ✅ |
| Problems 2–5 | [`14`](img/phase-1/14-problem-windows-extracted-iso-contents.png), [`16`](img/phase-1/16-problem-vm-fault-pager-read-error.png), [`17`](img/phase-1/17-problem-turn-off-failed.png), [`18`](img/phase-1/18-problem-stuck-shutting-down.png), [`19`](img/phase-1/19-problem-pxe-boot-no-os.png) | ✅ |
| OPNsense VLAN assignment | [`21-opnsense-vlan-assignment.png`](img/phase-1/21-opnsense-vlan-assignment.png) | ✅ |
| WAN lease from VLAN 50 | [`22-opnsense-wan-dhcp-vlan50.png`](img/phase-1/22-opnsense-wan-dhcp-vlan50.png) | ✅ |
| Interfaces overview | [`25-opnsense-interfaces-overview.png`](img/phase-1/25-opnsense-interfaces-overview.png) | ✅ |
| Isolation test #1 (internet OK, NAS blocked, gateway reachable) | [`26-isolation-test-gateway-reachable.png`](img/phase-1/26-isolation-test-gateway-reachable.png) | ✅ |
| Firewall aliases | [`31-opnsense-aliases.png`](img/phase-1/31-opnsense-aliases.png) | ✅ |
| Servers rules — wrong order / block first (problem 10) | [`32-opnsense-servers-rules-BEFORE-wrong-order.png`](img/phase-1/32-opnsense-servers-rules-BEFORE-wrong-order.png), [`32b-opnsense-servers-rules-AFTER-block-first.png`](img/phase-1/32b-opnsense-servers-rules-AFTER-block-first.png) | ✅ |
| Isolation test #2 — first attempt still reachable (problem 11) | [`33-isolation-test-2-FAIL-gateway-still-reachable.png`](img/phase-1/33-isolation-test-2-FAIL-gateway-still-reachable.png) | ✅ |
| Isolation test #2 after the fix (gateway blocked) | [`33b-isolation-test-2-PASS-gateway-blocked.png`](img/phase-1/33b-isolation-test-2-PASS-gateway-blocked.png) | ✅ |
| Browser in the lab can't reach the gateway UI (`ERR_CONNECTION_TIMED_OUT`) | [`34-browser-ucg-unreachable.png`](img/phase-1/34-browser-ucg-unreachable.png) | ✅ |
| Live log: `Block lab -> home networks` hits (Servers, in, TCP → gateway:80) | [`35-opnsense-live-log-block-home.png`](img/phase-1/35-opnsense-live-log-block-home.png) | ✅ |
| FW01 → gateway still reachable before the UniFi policy (problem 12) | [`36-fw01-ping-gateway-BEFORE-unifi-policy.png`](img/phase-1/36-fw01-ping-gateway-BEFORE-unifi-policy.png) | ✅ |
| UniFi *Internal → Gateway* policies (allow DHCP above block) | [`37-unifi-policies-internal-to-gateway.png`](img/phase-1/37-unifi-policies-internal-to-gateway.png) | ✅ |
| FW01 → gateway blocked, internet OK | [`38-fw01-ping-AFTER-unifi-policy-gateway-blocked.png`](img/phase-1/38-fw01-ping-AFTER-unifi-policy-gateway-blocked.png) | ✅ |
| Gateway monitor on `1.1.1.1` online | [`39-opnsense-gateway-monitor-1111-online.png`](img/phase-1/39-opnsense-gateway-monitor-1111-online.png) | ✅ |
| WAN lease after renew / WAN IPv6 = none | [`40-opnsense-wan-after-dhcp-renew.png`](img/phase-1/40-opnsense-wan-after-dhcp-renew.png), [`42-opnsense-wan-ip-ok-ipv6-none.png`](img/phase-1/42-opnsense-wan-ip-ok-ipv6-none.png) | ✅ |
| UniFi block policy hit counter | [`41-unifi-policies-hits-block-gateway.png`](img/phase-1/41-unifi-policies-hits-block-gateway.png) | ✅ |
| Packet capture: gateway reflecting home mDNS into the lab (problem 16). Raw file kept private (real device names, IDs, MACs); a redacted excerpt is published | `44-pcap-wan-ipv6-mdns-reflected-from-gateway.txt` → [`evidence/phase-1/44-pcap-mdns-reflection-REDACTED.txt`](evidence/phase-1/44-pcap-mdns-reflection-REDACTED.txt) | ✅ |
| UniFi mDNS proxy off (built-in *Allow mDNS* policy gone) | [`45-unifi-mdns-proxy-off-policies.png`](img/phase-1/45-unifi-mdns-proxy-off-policies.png) | ✅ |
| DNS from FW01 works with the gateway blocked | [`46-opnsense-dns-lookup-ok.png`](img/phase-1/46-opnsense-dns-lookup-ok.png) | ✅ |
| IPv4 capture without ICMP: only normal NTP/HTTPS to the internet | [`47-pcap-wan-ipv4-no-icmp-ntp-normal.png`](img/phase-1/47-pcap-wan-ipv4-no-icmp-ntp-normal.png) | ✅ |
| Capture filtered on the gateway IP: only the gateway's own broadcasts/multicast, nothing from FW01 (problem 17) | [`48-pcap-wan-host-gateway-only-gateway-multicast.png`](img/phase-1/48-pcap-wan-host-gateway-only-gateway-multicast.png) | ✅ |
| UniFi flow log: FW01's Unbound resolving recursively (DNS straight to root/TLD/authoritative servers) | [`49-unifi-flows-fw01-unbound-recursive-dns.png`](img/phase-1/49-unifi-flows-fw01-unbound-recursive-dns.png) | ✅ |
| VLAN 50 lease time: 86400 s (original) / 120 s (test) | [`50-unifi-vlan50-dhcp-lease-86400-BEFORE.png`](img/phase-1/50-unifi-vlan50-dhcp-lease-86400-BEFORE.png), [`50b-unifi-vlan50-dhcp-lease-120-TEST.png`](img/phase-1/50b-unifi-vlan50-dhcp-lease-120-TEST.png) | ✅ |
| UniFi flows: FW01 unicast DHCP renewals to the gateway, allowed | [`51-unifi-flows-fw01-dhcp-unicast-renewals-allowed.png`](img/phase-1/51-unifi-flows-fw01-dhcp-unicast-renewals-allowed.png) | ✅ |
| UniFi *allow DHCP* policy with hits | [`52-unifi-policies-allow-dhcp-hits.png`](img/phase-1/52-unifi-policies-allow-dhcp-hits.png) | ✅ |
| Floating block (4 VLANs) + Servers IPv6 rule disabled | [`53-opnsense-floating-block-lab-to-home-4-vlans.png`](img/phase-1/53-opnsense-floating-block-lab-to-home-4-vlans.png), [`53b-opnsense-servers-ipv6-rule-disabled.png`](img/phase-1/53b-opnsense-servers-ipv6-rule-disabled.png) | ✅ |
| USERS rules | [`54-opnsense-users-rules.png`](img/phase-1/54-opnsense-users-rules.png) | ✅ |
| Full rule set (floating + Servers, USERS, DMZ, Security) | [`55-opnsense-all-rules-per-vlan.png`](img/phase-1/55-opnsense-all-rules-per-vlan.png) | ✅ |
| USERS test: internet OK / admin UI blocked / DNS OK, lab + home blocked | [`56-users-test-internet-ok.png`](img/phase-1/56-users-test-internet-ok.png), [`56b-users-test-firewall-webui-blocked.png`](img/phase-1/56b-users-test-firewall-webui-blocked.png), [`56c-users-test-dns-ok-lab-home-blocked.png`](img/phase-1/56c-users-test-dns-ok-lab-home-blocked.png) | ✅ |
| Live log of the USERS test (rule labels) | [`57-opnsense-live-log-users-tests.png`](img/phase-1/57-opnsense-live-log-users-tests.png) | ✅ |
| FW01 checkpoint after step 4 | [`58-hyperv-fw01-checkpoint-base.png`](img/phase-1/58-hyperv-fw01-checkpoint-base.png) | ✅ |
| Host is Datacenter and activated (AVMA prerequisite) | [`58b-host-datacenter-activated-avma.png`](img/phase-1/58b-host-datacenter-activated-avma.png), [`58c-host-edition-datacenter-specs.png`](img/phase-1/58c-host-edition-datacenter-specs.png) | ✅ |
| DC01 VM settings: wizard defaults / VLAN 110, 2 vCPU, autostart / time sync off, Data Exchange on | [`59-hyperv-dc01-settings-BEFORE-defaults.png`](img/phase-1/59-hyperv-dc01-settings-BEFORE-defaults.png), [`60-hyperv-dc01-settings-vlan110-2vcpu-autostart.png`](img/phase-1/60-hyperv-dc01-settings-vlan110-2vcpu-autostart.png), [`61-hyperv-dc01-timesync-off-dataexchange-on.png`](img/phase-1/61-hyperv-dc01-timesync-off-dataexchange-on.png) | ✅ |
| AVMA key truncated by *Type clipboard text* (problem 18) | [`61b-problem-avma-key-truncated-type-clipboard.png`](img/phase-1/61b-problem-avma-key-truncated-type-clipboard.png) | ✅ |
| DC01 DHCP lease on VLAN 110 / real Servers DHCP pool (problem 19) | [`62a-dc01-dhcp-lease-vlan110-205.png`](img/phase-1/62a-dc01-dhcp-lease-vlan110-205.png), [`62b-opnsense-dhcp-range-servers-41-245.png`](img/phase-1/62b-opnsense-dhcp-range-servers-41-245.png) | ✅ |
| DC01 static IP | [`62-dc01-ipv4-static.png`](img/phase-1/62-dc01-ipv4-static.png) | ✅ |
| DC01 activated via AVMA / renamed / checkpoint before AD DS | [`63-dc01-activated-avma.png`](img/phase-1/63-dc01-activated-avma.png), [`63b-dc01-about-renamed-build-33650.png`](img/phase-1/63b-dc01-about-renamed-build-33650.png), [`63c-hyperv-dc01-checkpoint-pre-adds.png`](img/phase-1/63c-hyperv-dc01-checkpoint-pre-adds.png) | ✅ |
| AD DS wizard: NetBIOS `BAYSIDE` / prerequisites passed | [`64-adds-wizard-netbios-bayside.png`](img/phase-1/64-adds-wizard-netbios-bayside.png), [`65-adds-prereq-check-passed.png`](img/phase-1/65-adds-prereq-check-passed.png) | ✅ |
| DC01 after promotion: domain account, Domain profile, DNS self | [`66-dc01-dns-self-domain-network.png`](img/phase-1/66-dc01-dns-self-domain-network.png) | ✅ |
| DNS forwarder to FW01 | [`67-dns-forwarder-opnsense.png`](img/phase-1/67-dns-forwarder-opnsense.png) | ✅ |
| Reverse zone + PTR (problem 20) | [`68a-dns-manager-zones-reverse-created.png`](img/phase-1/68a-dns-manager-zones-reverse-created.png), [`68b-dns-reverse-zone-ptr-dc01.png`](img/phase-1/68b-dns-reverse-zone-ptr-dc01.png) | ✅ |
| Time: Local CMOS Clock (problem 21) / FW01 answers NTP / synced to FW01 | [`69a-problem-w32tm-local-cmos-clock.png`](img/phase-1/69a-problem-w32tm-local-cmos-clock.png), [`69b-w32tm-stripchart-fw01-responds.png`](img/phase-1/69b-w32tm-stripchart-fw01-responds.png), [`69-dc01-w32tm-status-synced-fw01.png`](img/phase-1/69-dc01-w32tm-status-synced-fw01.png) | ✅ |
| DNS monitoring test (simple + recursive) | [`70-dns-monitoring-test-pass.png`](img/phase-1/70-dns-monitoring-test-pass.png) | ✅ |
| `dcdiag` first run (SystemLog/DFSREvent expected) | [`71-dcdiag-first-run.txt`](evidence/phase-1/71-dcdiag-first-run.txt) | ✅ |
| `dcdiag` second run (DFSREvent passes; SystemLog fails on the same day's Turn Off and DHCP 1059 — problems 29, 30) | [`95-dcdiag-second-run-dfsrevent-pass-systemlog-unexpected-shutdown.txt`](evidence/phase-1/95-dcdiag-second-run-dfsrevent-pass-systemlog-unexpected-shutdown.txt) | ✅ |
| DHCP Server service on delayed start (problem 30) | [`96-dc01-dhcp-service-delayed-start.png`](img/phase-1/96-dc01-dhcp-service-delayed-start.png) | ✅ |
| `dcdiag` after a clean boot (SystemLog passes) | — | ⬜ |
| SRV records registered | [`72-dns-srv-records-domain-tcp.png`](img/phase-1/72-dns-srv-records-domain-tcp.png), [`72b-dns-srv-records-msdcs-dc-tcp.png`](img/phase-1/72b-dns-srv-records-msdcs-dc-tcp.png) | ✅ |
| Isolation from DC01 (internet OK, home gateway blocked) | [`73-dc01-isolation-internet-ok-gateway-blocked.png`](img/phase-1/73-dc01-isolation-internet-ok-gateway-blocked.png) | ✅ |
| DC01 checkpoints | [`74-hyperv-dc01-checkpoint-adds-base.png`](img/phase-1/74-hyperv-dc01-checkpoint-adds-base.png) | ✅ |
| DHCP role installed + post-install wizard (groups, AD authorization) | [`75-dhcp-role-installed-postinstall-authorized.png`](img/phase-1/75-dhcp-role-installed-postinstall-authorized.png) | ✅ |
| Scope option 006 duplicated by the wizard (problem 23) / USERS scope options fixed | [`76a-problem-dhcp-option006-dns-duplicated.png`](img/phase-1/76a-problem-dhcp-option006-dns-duplicated.png), [`76-dhcp-scope-users-options.png`](img/phase-1/76-dhcp-scope-users-options.png) | ✅ |
| Dnsmasq: only the Servers DHCP range (none on USERS) | [`77-opnsense-dhcp-ranges-only-servers.png`](img/phase-1/77-opnsense-dhcp-ranges-only-servers.png) | ✅ |
| DHCRelay: destination DC01, relay on USERS, running | [`78-opnsense-dhcrelay-users-to-dc01-running.png`](img/phase-1/78-opnsense-dhcrelay-users-to-dc01-running.png) | ✅ |
| Client on VLAN 120: lease from DHCP server `10.10.10.10` via the relay | [`79-users-client-lease-from-dc01-via-relay.png`](img/phase-1/79-users-client-lease-from-dc01-via-relay.png) | ✅ |
| Lease in the DC01 console (name reveals the old domain — problem 24) / template hostname | [`80-dhcp-address-leases-users-pc-user-01.png`](img/phase-1/80-dhcp-address-leases-users-pc-user-01.png), [`80b-template-vm-hostname-pc-user-01.png`](img/phase-1/80b-template-vm-hostname-pc-user-01.png) | ✅ |
| USERS rule *Allow users → firewall DNS* disabled | [`81-opnsense-users-dns-to-firewall-rule-disabled.png`](img/phase-1/81-opnsense-users-dns-to-firewall-rule-disabled.png) | ✅ |
| Checkpoints after step 6 | [`82-hyperv-fw01-checkpoint-dhcp.png`](img/phase-1/82-hyperv-fw01-checkpoint-dhcp.png), [`82b-hyperv-dc01-checkpoint-dhcp.png`](img/phase-1/82b-hyperv-dc01-checkpoint-dhcp.png) | ✅ |
| AD Recycle Bin enabled | [`83-adac-recycle-bin-enabled.png`](img/phase-1/83-adac-recycle-bin-enabled.png) | ✅ |
| New Group instead of OU (problem 25) / OU tree | [`84a-problem-new-group-instead-of-ou-users-exists.png`](img/phase-1/84a-problem-new-group-instead-of-ou-users-exists.png), [`84-aduc-ou-structure-bayside.png`](img/phase-1/84-aduc-ou-structure-bayside.png) | ✅ |
| IT users / admin account in Domain Admins / admin logon name | [`85-aduc-it-users-ana-torres-and-admin.png`](img/phase-1/85-aduc-it-users-ana-torres-and-admin.png), [`85b-aduc-adm-ana-torres-member-of-domain-admins.png`](img/phase-1/85b-aduc-adm-ana-torres-member-of-domain-admins.png), [`85c-aduc-adm-ana-torres-account-logon-name.png`](img/phase-1/85c-aduc-adm-ana-torres-account-logon-name.png) | ✅ |
| DHCP DNS-update credentials = `svc-dhcp-dns` | [`86-dhcp-dns-update-credentials-svc-account.png`](img/phase-1/86-dhcp-dns-update-credentials-svc-account.png) | ✅ |
| Checkpoint after OUs/users | [`87-hyperv-dc01-checkpoint-ous-users.png`](img/phase-1/87-hyperv-dc01-checkpoint-ous-users.png) | ✅ |
| Default Domain Policy: password / lockout | [`88-gpo-default-domain-policy-password.png`](img/phase-1/88-gpo-default-domain-policy-password.png), [`89-gpo-default-domain-policy-lockout.png`](img/phase-1/89-gpo-default-domain-policy-lockout.png) | ✅ |
| Logon banner GPO linked to the domain | [`90-gpmc-logon-banner-linked-domain.png`](img/phase-1/90-gpmc-logon-banner-linked-domain.png) | ✅ |
| Firewall GPO linked to Bayside/Computers | [`91-gpmc-windows-firewall-linked-computers.png`](img/phase-1/91-gpmc-windows-firewall-linked-computers.png) | ✅ |
| All GPOs and links | [`92-gpmc-all-gpos-links-overview.png`](img/phase-1/92-gpmc-all-gpos-links-overview.png) | ✅ |
| IE ESC blocking the GPMC report (problem 27) / firewall GPO report (value shown twice at the end) | [`92a-problem-ie-esc-blocks-gpmc-settings-report.png`](img/phase-1/92a-problem-ie-esc-blocks-gpmc-settings-report.png), [`92b-gpo-firewall-settings-report-general.png`](img/phase-1/92b-gpo-firewall-settings-report-general.png), [`92c-gpo-firewall-settings-report-profiles.png`](img/phase-1/92c-gpo-firewall-settings-report-profiles.png) | ✅ |
| Problem 28: Domain profile *Not Configured* after removing the "legacy" line / restored (On, legacy line back) | [`94a-problem-domain-profile-not-configured-after-legacy-removal.png`](img/phase-1/94a-problem-domain-profile-not-configured-after-legacy-removal.png), [`94-gpo-firewall-domain-profile-restored-same-value-shown-twice.png`](img/phase-1/94-gpo-firewall-domain-profile-restored-same-value-shown-twice.png) | ✅ |
| Checkpoint after GPOs | [`93-hyperv-dc01-checkpoint-gpos.png`](img/phase-1/93-hyperv-dc01-checkpoint-gpos.png) | ✅ |
| WS01 computer account pre-staged in *Workstations* | [`97-aduc-ws01-prestaged-workstations.png`](img/phase-1/97-aduc-ws01-prestaged-workstations.png) | ✅ |
| WS01 VM settings — wizard defaults (8 vCPU, stop = Save) / fixed (TPM, 2 vCPU, VLAN 120, time sync off, shutdown) | [`98a-hyperv-ws01-settings-BEFORE-8vcpu-stop-save.png`](img/phase-1/98a-hyperv-ws01-settings-BEFORE-8vcpu-stop-save.png), [`98-hyperv-ws01-settings-tpm-2vcpu-timesync-off-shutdown.png`](img/phase-1/98-hyperv-ws01-settings-tpm-2vcpu-timesync-off-shutdown.png) | ✅ |
| Setup offers a local account / network from the relay before the join / edition | [`99-ws01-oobe-local-account.png`](img/phase-1/99-ws01-oobe-local-account.png), [`100-ws01-ethernet-dhcp-10-10-20-101-dns-dc01.png`](img/phase-1/100-ws01-ethernet-dhcp-10-10-20-101-dns-dc01.png), [`101-ws01-settings-home-name-ws01-enterprise-eval.png`](img/phase-1/101-ws01-settings-home-name-ws01-enterprise-eval.png) | ✅ |
| Checkpoint before the join / domain join | [`102-hyperv-ws01-checkpoint-pre-domain.png`](img/phase-1/102-hyperv-ws01-checkpoint-pre-domain.png), [`103-ws01-domain-join-corp-bayside-restart.png`](img/phase-1/103-ws01-domain-join-corp-bayside-restart.png) | ✅ |
| Logon banner on WS01 | [`104-ws01-logon-banner-gpo-applied.png`](img/phase-1/104-ws01-logon-banner-gpo-applied.png) | ✅ |
| First logon with the Domain Admin account (problem 31) / standard user | [`105-ws01-first-domain-logon-adm-ana-torres-eval-watermark.png`](img/phase-1/105-ws01-first-domain-logon-adm-ana-torres-eval-watermark.png), [`106-ws01-first-logon-ana-torres-standard-user.png`](img/phase-1/106-ws01-first-logon-ana-torres-standard-user.png) | ✅ |
| Enhanced (RDP) session refused for a standard user | [`106a-ws01-enhanced-session-denied-ana-torres-no-rds-right.png`](img/phase-1/106a-ws01-enhanced-session-denied-ana-torres-no-rds-right.png) | ✅ |
| Lease from DHCP server `10.10.10.10` via the relay / domain account | [`107-ws01-adapter-details-dhcp-server-dc01-via-relay.png`](img/phase-1/107-ws01-adapter-details-dhcp-server-dc01-via-relay.png), [`108-ws01-settings-ana-torres-domain-account-ethernet.png`](img/phase-1/108-ws01-settings-ana-torres-domain-account-ethernet.png) | ✅ |
| `gpresult /r` (user) | [`109-ws01-gpresult-user-ana-torres-ou-it.png`](img/phase-1/109-ws01-gpresult-user-ana-torres-ou-it.png), [`109b-ws01-gpresult-user-groups-sg-it.png`](img/phase-1/109b-ws01-gpresult-user-groups-sg-it.png) | ✅ |
| Firewall: Domain profile active, managed by policy | [`110-ws01-firewall-domain-network-on-managed-by-admin.png`](img/phase-1/110-ws01-firewall-domain-network-on-managed-by-admin.png) | ✅ |
| `gpresult /r /scope computer` — OU Workstations, 4 GPOs | [`111-ws01-gpresult-computer-ou-workstations-4-gpos.png`](img/phase-1/111-ws01-gpresult-computer-ou-workstations-4-gpos.png) | ✅ |
| Time source = DC01 | [`112-ws01-w32tm-source-dc01.png`](img/phase-1/112-ws01-w32tm-source-dc01.png) | ✅ |
| DHCP lease / dynamic A record / PTR owned by `svc-dhcp-dns` | [`113-dhcp-address-leases-ws01-10-10-20-101.png`](img/phase-1/113-dhcp-address-leases-ws01-10-10-20-101.png), [`113b-dns-a-record-ws01-dynamic.png`](img/phase-1/113b-dns-a-record-ws01-dynamic.png), [`114-dns-ptr-ws01-owner-svc-dhcp-dns.png`](img/phase-1/114-dns-ptr-ws01-owner-svc-dhcp-dns.png) | ✅ |
| WS01 object: OS reported on the pre-staged account | [`115-aduc-ws01-operating-system-enterprise-eval-26200.png`](img/phase-1/115-aduc-ws01-operating-system-enterprise-eval-26200.png) | ✅ |
| Isolation from VLAN 120 (internet OK, home gateway and firewall UI time out) | [`116-ws01-isolation-internet-ok.png`](img/phase-1/116-ws01-isolation-internet-ok.png), [`116b-ws01-isolation-home-gateway-timeout.png`](img/phase-1/116b-ws01-isolation-home-gateway-timeout.png), [`116c-ws01-isolation-fw01-webui-timeout.png`](img/phase-1/116c-ws01-isolation-fw01-webui-timeout.png) | ✅ |
| Checkpoint after the join | [`117-hyperv-ws01-checkpoint-domain-joined.png`](img/phase-1/117-hyperv-ws01-checkpoint-domain-joined.png) | ✅ |
| AD subnets per lab VLAN mapped to the site | [`120-ad-sites-subnets-4-vlans-default-site.png`](img/phase-1/120-ad-sites-subnets-4-vlans-default-site.png) | ✅ |
| VLAN 50 final settings re-checked (isolated, internet only, DHCP guarding, public DNS, 24 h leases) | [`118-unifi-vlan50-isolated-dns-lease-86400-confirmed.png`](img/phase-1/118-unifi-vlan50-isolated-dns-lease-86400-confirmed.png) | ✅ |
| Secret scan before the first push: false positive (Microsoft's public AVMA key) / re-scan after the documented `.gitleaksignore` (problem 32) | [`121-gitleaks-false-positive-avma-public-key.png`](img/phase-1/121-gitleaks-false-positive-avma-public-key.png), [`122-gitleaks-rescan-no-leaks-found.png`](img/phase-1/122-gitleaks-rescan-no-leaks-found.png) | ✅ |
| `realm list` (LNX01) | — | ⬜ |
