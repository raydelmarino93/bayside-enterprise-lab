# Lab overview — architecture, hardware and layout

> Background for readers who want more than the [README](../README.md): the scenario, the full topology, defense in depth, the hardware, the repository layout and engineering highlights from Phases 1, 3 and 4. Results and evidence live in the write-ups under [`projects/`](../projects/).

## The scenario

*Bayside Logistics* is a fictional company with offices, servers and a public-facing service. The lab recreates its IT environment in phases:

1. **Network & identity** — a segmented network with a firewall and an Active Directory (AD) domain → [Phase 1](../projects/01-network-and-identity.md) · [build guide](phase-1-build-guide.md)
2. **Automation** — planned and small: a few real automation scripts after Phases 3 and 4 (for example AD objects from a CSV file, a client rebuild). Not started.
3. **Detection & response** — the same attacks watched from the endpoints, the network and the cloud, mapped to MITRE ATT&CK → [Phase 3](../projects/03-detection-and-response.md) · [attack coverage](../projects/attack-coverage.md)
4. **Hybrid cloud** — the domain extended to Microsoft Azure on a time-boxed trial credit → [Phase 4](../projects/04-hybrid-cloud.md)

## Architecture

![Phase 1 network diagram](../diagrams/phase-1-network.png)

The diagram above shows Phase 1. Later phases added the security tools, an attacker network and Azure:

```mermaid
flowchart TB
    Internet((Internet))
    UCG["Ubiquiti UCG Max<br/>VLAN 50 · isolated lab uplink"]
    SW["802.1Q managed switch<br/>VLAN 50 tagged to the host"]
    FW["FW01 · OPNsense<br/>firewall / router · Suricata IDS"]

    subgraph HV["Hyper-V host · Windows Server 2025"]
        FW
        subgraph V110["VLAN 110 · Servers · 10.10.10.0/24"]
            DC01["DC01<br/>AD DS · DNS · DHCP"]
            FS01["FS01<br/>file server · DFS · FSRM"]
            LNX01["LNX01<br/>Ubuntu Server"]
        end
        subgraph V120["VLAN 120 · Users · 10.10.20.0/24"]
            WS01["WS01<br/>Windows 11"]
        end
        subgraph V130["VLAN 130 · DMZ · 10.10.30.0/24"]
            WEB["Public-facing service<br/>(reserved)"]
        end
        subgraph V140["VLAN 140 · Security · 10.10.40.0/24"]
            SIEM["SIEM01<br/>Wazuh"]
            SO["SO01<br/>Security Onion"]
        end
        subgraph V160["VLAN 160 · Red · 10.10.60.0/24"]
            KALI["KALI01<br/>Kali Linux (attacker)"]
        end
    end

    Azure[("Microsoft Azure<br/>Entra ID · Azure Arc · Sentinel")]

    Internet --- UCG --- SW --- FW
    FW --- V110 & V120 & V130 & V140 & V160
    DC01 -. "Entra Cloud Sync (Phase 4)" .-> Azure
    DC01 & FS01 & LNX01 -. "Azure Arc + logs to Sentinel (Phase 4, removed 2026-11-16)" .-> Azure
```

Abbreviations: AD DS = Active Directory Domain Services; DFS = Distributed File System; FSRM = File Server Resource Manager; IDS = intrusion detection system; DMZ = demilitarized zone (a network for public-facing services).

## Defense in depth

| Layer | Control |
|---|---|
| Home network edge | The lab's only physical uplink is VLAN (virtual LAN) 50, isolated on the home gateway from every other home network and limited to internet access |
| Home gateway | Zone policy: the lab uplink may only renew its DHCP lease with the gateway; everything else to the gateway is blocked (covers traffic originated by the lab firewall itself) |
| Host boundary | Only the OPNsense WAN interface is tagged into VLAN 50; the Hyper-V host itself is not part of the lab |
| Lab perimeter | OPNsense firewall with default-deny rules, plus a floating block from every lab VLAN toward all home networks |
| Segmentation | Users, servers, DMZ, security tools and the attacker on separate VLANs inside a private virtual switch |
| Identity | Separate admin accounts, a low-privilege service account for DNS updates, a 14-character password policy with lockout, a Group Policy Object (GPO) baseline (firewall, USB deny, logon banner) |
| Data | Dedicated file server; AGDLP group model (accounts → global groups → domain local groups → permissions), access-based enumeration, SMB (Server Message Block) encryption, executable file screening and per-department quotas; shadow copies for self-service restores |
| Endpoints | Wazuh agents on all four lab machines; Sysmon on the three Windows machines (Phase 3) |
| Network monitoring | Suricata on OPNsense, and Security Onion (Suricata, Zeek, packet capture) on a mirrored port (Phase 3) |
| Backups | In-guest Windows Server Backup on DC01 and FS01, with restore tests; VM exports go from the Hyper-V host to a NAS (network-attached storage) share; lab VMs have no route to the NAS |

**Why a VLAN instead of IP-based firewall rules?** Hosts on the same subnet talk directly through the switch at Layer 2 and never reach the gateway's firewall, and an IP address can simply be changed from inside a compromised VM. VLAN membership is enforced by the switch.

## Hardware

| Component | Spec |
|---|---|
| Host | AMD Ryzen 7 9800X3D · 64 GB DDR5 · dedicated 1 TB SSD for VMs · 5 GbE NIC |
| Hypervisor | Hyper-V on Windows Server 2025 |
| Gateway | Ubiquiti Cloud Gateway Max |
| Switching | 802.1Q managed multi-gig switch |
| Backup target | UGREEN NAS |

## Repository layout

```
├── README.md                       ← one-page summary
├── diagrams/                       ← Phase 1 network topology (SVG source + PNG)
├── docs/
│   ├── lab-overview.md             ← this page
│   └── phase-1-build-guide.md      ← step-by-step build guide
├── projects/                       ← write-ups: goal → decisions → steps → problems → evidence
│   ├── attack-coverage.md          ← one-page view of the attack campaign and its detections
│   ├── img/phase-N/                ← redacted screenshots
│   └── evidence/phase-N/           ← redacted text evidence (captures, command output)
└── scripts/
    ├── phase-1/                    ← scripts required during the GUI build (time, forest, shutdown)
    ├── phase-3/sysmon/             ← Sysmon configuration (tuned for Windows Server Backup) + notes
    ├── phase-3/wazuh/              ← Wazuh tuning and detection rules + design notes
    └── phase-4/sentinel/           ← Microsoft Sentinel analytics rules: unedited export + one KQL file per rule
```

## Engineering highlights — what building and testing the lab taught me

Real problems found while building and testing the lab. Each one was detected, explained and fixed, and the fix was verified with evidence (captures, logs, re-tests). Items 1–6 come from Phase 1 ([Phase 1 write-up → Problems & fixes](../projects/01-network-and-identity.md#5-problems--fixes)); items 7–9 from Phases 3 and 4.

**1. The "isolated" lab VLAN was receiving the home network's device inventory.**
While investigating unexpected hits on a gateway block policy, a packet capture on the firewall's WAN showed the home gateway's **mDNS (multicast DNS) proxy** re-broadcasting the names, IPs and services of real home devices (a smart speaker, a phone, a file share) into the lab VLAN. Isolation blocked *connections*, not this reflected discovery traffic: anyone in the lab could have mapped the home network passively, without sending a packet (MITRE ATT&CK **T1018**). **Fix:** mDNS proxy off, confirmed by a second, empty capture. ([redacted capture](../projects/evidence/phase-1/44-pcap-mdns-reflection-REDACTED.txt) · problem 16)

**2. A firewall does not filter its own traffic.**
The lab → home block rule passed its tests, yet a ping sourced from the firewall itself still reached the home gateway: interface rules only see traffic *entering* an interface. A control that must survive a compromised firewall cannot live on that firewall, so a **second layer** was added on the home gateway (the lab uplink may only renew DHCP; everything else to the gateway is blocked) and re-tested from both sides. (problems 8 and 12)

**3. A rule that looked right matched nothing.**
The block rule was in the right position, but the first re-test still got through. Root cause: OPNsense applies **aliases and rules separately**; the alias table had never been loaded, so the rule meant "block traffic to an empty set". Lesson: a rule proves nothing until a test shows it blocking — check that the alias is loaded and re-test after every change. (problem 11)

**4. Proving a least-privilege service account really works.**
The DHCP server registers clients' DNS records with a dedicated low-privilege account (`svc-dhcp-dns`) instead of the domain controller's own computer account. The proof is in DNS itself: the PTR record created for the first workstation is **owned by `svc-dhcp-dns`**. (step 8 verification)

**5. A Domain Admin signed in on a workstation — and why that matters.**
The first logon on the new Windows 11 client was made with the separate admin account by mistake. Signed out, used the standard account, and documented the risk: an interactive logon leaves credentials in the workstation's LSASS (Local Security Authority Subsystem Service) memory, so one compromised PC could hand over the whole domain (MITRE ATT&CK **T1003.001**). Planned in the Phase 3 hardening backlog: a workstation-only admin tier, a GPO denying Domain Admins logon on workstations, and Windows LAPS (Local Administrator Password Solution). (problem 31)

**6. Restoring the only domain controller — and what the restore revealed.**
A System State backup of DC01 was restored in Directory Services Restore Mode (non-authoritative). A test user created *after* the backup disappeared, and a Windows 11 client still signed in and mapped its department drive through the restored DC. The test also exposed a setting nobody had written down: the DNS Server service on delayed start, which left the domain without name resolution for the first minutes of every boot and explained batches of ~30 Netlogon errors at boot (down to one after the fix). Lesson: a backup is only proven by a restore, and every change gets documented when it's made. (step 10 · problems 39, 40)

**7. The network sensor went blind two minutes after every start (Phase 3).**
Hyper-V port mirroring to Security Onion worked for one to two minutes after a cold start, then the sensor received nothing. Root cause: a Salt state in Security Onion sets the monitor NIC's channel count with `ethtool -L` on every run; the change re-initialises the Hyper-V virtual NIC, and after that Hyper-V stops delivering mirrored frames until the VM is powered off and on. Proven by changing the channel count by hand inside the working window: the mirror stopped at the same second. **Fix:** the sensor setting `sensor.channels` = 4 (the NIC's starting value), so the command changes nothing; verified after a cold start. ([Phase 3 → Problems & fixes](../projects/03-detection-and-response.md#5-problems--fixes) · problem E)

**8. A Kerberoasting rule that failed its negative control (Phase 3).**
The first rule counted service tickets per account in a short time. Before it was accepted, a test with normal use showed that an ordinary logon already asks for five to seven tickets in under a second, so the rule fired with no attack. **Fix:** a decoy service account with a fake service name that no application uses: any ticket for it is reconnaissance by definition. The second negative control passed, and the re-run of the attack raised a level-12 Wazuh alert. ([Phase 3 → Problems & fixes](../projects/03-detection-and-response.md#5-problems--fixes) · problem L)

**9. An enabled cloud detection that could never fire (Phase 4).**
The Microsoft Sentinel template for SSH brute force filters on the process name `sshd`, but on Ubuntu 26.04 OpenSSH logs its authentication messages from `sshd-session`. Found by reading the query before enabling it, and confirmed with real failed logons. **Fix:** a rule built from the template that matches both names, with a threshold sized for a one-server lab; nine failed logons raised an incident about eight minutes later. Lesson: test content-hub templates against your own logs. ([Phase 4 → Problems & fixes](../projects/04-hybrid-cloud.md#5-problems--fixes) · problem 8)

| Per-VLAN firewall rules (default deny, floating lab → home block) | Live log: lab traffic to the home gateway dropped |
|---|---|
| ![OPNsense rules per VLAN](../projects/img/phase-1/55-opnsense-all-rules-per-vlan.png) | ![OPNsense live view with block hits](../projects/img/phase-1/35-opnsense-live-log-block-home.png) |

**Domain-joined client receives its policy:** `gpresult /r /scope computer` on WS01 — computer object in `OU=Workstations`, four GPOs applied (USB deny, Windows Firewall, Default Domain Policy, logon banner).

![gpresult on WS01](../projects/img/phase-1/111-ws01-gpresult-computer-ou-workstations-4-gpos.png)

## Possible extensions

Ideas that came up while building, kept here so the write-ups do not promise them. None is started.

- **OPNsense configuration as code** — export the firewall configuration and commit a sanitized copy (passwords and hashes removed).
- **Domain controller on Server Core** — rebuild DC01 without the desktop (smaller attack surface, fewer patches).
- **A second domain controller** — so a restored DC can catch up by replication instead of losing changes since the last backup.
- **File-server admin group and ACL audit** — a non-admin `DL-FS-Admins` group with Full control for the `adm.` accounts, and a scheduled audit for personal entries in folder permissions (Phase 1 problem 34).

## Skills

`Hyper-V` `802.1Q VLANs` `UniFi` `OPNsense` `Firewall rules` `Packet capture` `Active Directory` `DNS` `DHCP relay` `Group Policy` `File services (DFS, FSRM)` `PowerShell` `Linux` `Wazuh` `Sysmon` `Suricata` `Security Onion` `Zeek` `Atomic Red Team` `MITRE ATT&CK` `Detection engineering` `Microsoft Entra ID` `Azure Arc` `Microsoft Sentinel` `KQL`
