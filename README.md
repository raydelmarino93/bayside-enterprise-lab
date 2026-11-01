# Bayside Logistics — Enterprise Security Homelab

A fully virtualized small-business network built, automated, attacked, defended and connected to the cloud — designed to practice real-world **networking**, **cybersecurity** and **hybrid cloud** skills.

**Stack:** Hyper-V · OPNsense · 802.1Q VLANs · Active Directory (DNS, DHCP, Group Policy) · Windows 11 · Ubuntu · PowerShell / Ansible · Wazuh · Suricata · Security Onion · Microsoft Entra ID / Azure Arc / Microsoft Sentinel

**Built to practice the work of:** network / systems administrator, SOC analyst, cloud & infrastructure engineer.

> **Status:** ✅ Phase 1 complete (October 2026) — isolated lab VLAN, OPNsense firewall, Active Directory with DNS, DHCP relay and Group Policy, a domain-joined Windows 11 client, a dedicated file server (department drives with AGDLP permissions, DFS, quotas and file screening), a domain-joined Ubuntu server, and tested backups (file and domain controller restores). 🟨 Phase 4 (hybrid cloud on Azure) in progress — an own Entra tenant with MFA for every account, an emergency access account and a budget on the Azure credit; the domain's users synchronized to Entra ID with Entra Cloud Sync (custom domain, admin accounts kept out of scope, password hash sync), the file server and the Linux server managed from Azure with Azure Arc (onboarded with a least-privilege service principal), and their authentication logs sent to Microsoft Sentinel, where a custom analytics rule detected a real SSH brute-force test (the stock template silently missed it on Ubuntu 26.04). The Azure part is time-boxed to a free-trial credit and torn down afterwards. 🟨 Phase 3 (detection & response) started — a Wazuh SIEM on its own VM, Wazuh agents on all four lab machines, and Sysmon (the Windows built-in feature) with a hash-verified community configuration, tuned after Windows Server Backup flooded it with false timestomp events; Suricata on the OPNsense firewall in detection-only mode, its alerts forwarded to Wazuh and tested end to end; Security Onion fed by a mirrored copy of the firewall's traffic, after tracking down why Hyper-V stopped mirroring about a minute after every boot. The attack campaign comes next.
> This is a **lab**, not a production network: every company, user and password in it is fictional.

---

## Highlights — what Phase 1 actually taught me

Real problems found while building the lab. Each one was detected, explained and fixed, and the fix was verified with evidence (captures, logs, re-tests). Full details: [Phase 1 write-up → Problems & fixes](projects/01-network-and-identity.md#5-problems--fixes).

**1. The "isolated" lab VLAN was receiving the home network's device inventory.**
While investigating unexpected hits on a gateway block policy, a packet capture on the firewall's WAN showed the home gateway's **mDNS proxy** re-broadcasting the names, IPs and services of real home devices (a smart speaker, a phone, a file share) into the lab VLAN. Isolation blocked *connections*, not this reflected discovery traffic: anyone in the lab could have mapped the home network passively, without sending a packet (MITRE ATT&CK **T1018**). **Fix:** mDNS proxy off, confirmed by a second, empty capture. ([redacted capture](projects/evidence/phase-1/44-pcap-mdns-reflection-REDACTED.txt) · problem 16)

**2. A firewall does not filter its own traffic.**
The lab → home block rule passed its tests, yet a ping sourced from the firewall itself still reached the home gateway: interface rules only see traffic *entering* an interface. A control that must survive a compromised firewall cannot live on that firewall, so a **second layer** was added on the home gateway (the lab uplink may only renew DHCP; everything else to the gateway is blocked) and re-tested from both sides. (problems 8 and 12)

**3. A rule that looked right matched nothing.**
The block rule was in the right position, but the first re-test still got through. Root cause: OPNsense applies **aliases and rules separately**; the alias table had never been loaded, so the rule meant "block traffic to an empty set". Lesson: a rule proves nothing until a test shows it blocking — check that the alias is loaded and re-test after every change. (problem 11)

**4. Proving a least-privilege service account really works.**
The DHCP server registers clients' DNS records with a dedicated low-privilege account (`svc-dhcp-dns`) instead of the domain controller's own computer account. The proof is in DNS itself: the PTR record created for the first workstation is **owned by `svc-dhcp-dns`**. (step 8 verification)

**5. A Domain Admin signed in on a workstation — and why that matters.**
The first logon on the new Windows 11 client was made with the separate admin account by mistake. Signed out, used the standard account, and documented the risk: an interactive logon leaves credentials in the workstation's LSASS memory, so one compromised PC could hand over the whole domain (MITRE ATT&CK **T1003.001**). Planned for Phase 3: a workstation-only admin tier, a GPO denying Domain Admins logon on workstations, and Windows LAPS. (problem 31)

**6. Restoring the only domain controller — and what the restore revealed.**
A System State backup of DC01 was restored in Directory Services Restore Mode (non-authoritative). A test user created *after* the backup disappeared, and a Windows 11 client still signed in and mapped its department drive through the restored DC. The test also exposed a setting nobody had written down: the DNS Server service on delayed start, which left the domain without name resolution for the first minutes of every boot and explained batches of ~30 Netlogon errors at boot (down to one after the fix). Lesson: a backup is only proven by a restore, and every change gets documented when it's made. (step 10 · problems 39, 40)

### Key evidence

| Per-VLAN firewall rules (default deny, floating lab → home block) | Live log: lab traffic to the home gateway dropped |
|---|---|
| ![OPNsense rules per VLAN](projects/img/phase-1/55-opnsense-all-rules-per-vlan.png) | ![OPNsense live view with block hits](projects/img/phase-1/35-opnsense-live-log-block-home.png) |

**Domain-joined client receives its policy:** `gpresult /r /scope computer` on WS01 — computer object in `OU=Workstations`, four GPOs applied (USB deny, Windows Firewall, Default Domain Policy, logon banner).

![gpresult on WS01](projects/img/phase-1/111-ws01-gpresult-computer-ou-workstations-4-gpos.png)

## The scenario

*Bayside Logistics* is a fictional company with offices, servers and a public-facing service. This lab recreates its IT environment end to end:

1. **Build** a segmented network with a firewall and an Active Directory domain.
2. **Automate** the deployment with PowerShell and Ansible.
3. **Attack and defend** it, watching the same attack from the endpoints and from the network, and mapping detections to MITRE ATT&CK.
4. **Extend** it to Microsoft Azure as a hybrid environment.

## Architecture

![Phase 1 network diagram](diagrams/phase-1-network.png)

<details>
<summary>Same topology as a Mermaid diagram (including later phases)</summary>

```mermaid
flowchart TB
    Internet((Internet))
    UCG["Ubiquiti UCG Max<br/>VLAN 50 · isolated lab uplink"]
    SW["802.1Q managed switch<br/>VLAN 50 tagged to the host"]
    FW["FW01 · OPNsense<br/>Firewall / Router"]

    subgraph HV["Hyper-V host · Windows Server 2025"]
        FW
        subgraph V110["VLAN 110 · Servers · 10.10.10.0/24"]
            DC01["DC01<br/>AD DS · DNS · DHCP"]
            FS01["FS01<br/>File server · DFS · FSRM"]
            LNX01["LNX01<br/>Ubuntu Server"]
        end
        subgraph V120["VLAN 120 · Users · 10.10.20.0/24"]
            WS01["WS01<br/>Windows 11"]
        end
        subgraph V130["VLAN 130 · DMZ · 10.10.30.0/24"]
            WEB["Public-facing service<br/>(planned)"]
        end
        subgraph V140["VLAN 140 · Security · 10.10.40.0/24"]
            SIEM["SIEM01<br/>Wazuh"]
            SO["SO01<br/>Security Onion"]
            KALI["KALI01<br/>Kali Linux"]
        end
    end

    Azure[("Microsoft Azure<br/>Entra ID · Azure Arc · Sentinel")]

    Internet --- UCG --- SW --- FW
    FW --- V110 & V120 & V130 & V140
    DC01 -. "Entra Cloud Sync (Phase 4)" .-> Azure
    FS01 & LNX01 -. "Azure Arc + logs to Sentinel (Phase 4)" .-> Azure
```

</details>

### Defense in depth

| Layer | Control |
|---|---|
| Home network edge | The lab's only physical uplink is VLAN 50, isolated on the gateway from every other home network and limited to internet access |
| Home gateway | Zone policy: the lab uplink may only renew its DHCP lease with the gateway; everything else to the gateway is blocked (covers traffic originated by the lab firewall itself) |
| Host boundary | Only the OPNsense WAN interface is tagged into VLAN 50; the Hyper-V host itself is not part of the lab |
| Lab perimeter | OPNsense firewall with default-deny rules, plus a floating block from every lab VLAN toward all home networks |
| Segmentation | Users, servers, DMZ and security tools on separate VLANs inside a private virtual switch |
| Identity | Separate admin accounts, low-privilege service account for DNS updates, 14-character password policy with lockout, GPO baseline (firewall, USB deny, logon banner) |
| Data | Dedicated file server; AGDLP group model, access-based enumeration, SMB encryption, executable file screening and per-department quotas; shadow copies for self-service restores |
| Endpoints | Sysmon + Wazuh agents on every host (Phase 3) |
| Network monitoring | Suricata on OPNsense and Security Onion (Zeek, full packet capture) on a mirrored port (Phase 3) |
| Backups | VM exports go from the Hyper-V host to a NAS share; lab VMs have no route to the NAS |

**Why a VLAN instead of IP-based firewall rules?** Hosts on the same subnet talk directly through the switch at Layer 2 and never reach the gateway's firewall, and an IP address can simply be changed from inside a compromised VM. VLAN membership is enforced by the switch.

## Hardware

| Component | Spec |
|---|---|
| Host | AMD Ryzen 7 9800X3D · 64 GB DDR5 · dedicated 1 TB SSD for VMs · 5 GbE NIC |
| Hypervisor | Hyper-V on Windows Server 2025 |
| Gateway | Ubiquiti Cloud Gateway Max |
| Switching | 802.1Q managed multi-gig switch |
| Backup target | UGREEN NAS |

## Roadmap

- [x] **Phase 1 — Network & identity:** isolated lab VLAN, OPNsense, AD DS, DNS, DHCP relay, GPOs, file server with department drives, domain-joined Windows and Linux hosts → [write-up](projects/01-network-and-identity.md) · [build guide](docs/phase-1-build-guide.md)
- [ ] **Phase 2 — Automation:** PowerShell deployment of VMs, OUs, users and GPOs; Ansible for Linux hosts; the OPNsense configuration exported and sanitized as code
- [ ] **Phase 3 — Detection & response** (*in progress: Wazuh + Sysmon, Suricata → Wazuh and Security Onion done* → [write-up](projects/03-detection-and-response.md)): Wazuh + Sysmon on the endpoints, Suricata on OPNsense and Security Onion on the network; one scripted attack campaign (Kali, Atomic Red Team) recorded by every sensor at once, a host-vs-network visibility comparison, detections mapped to MITRE ATT&CK, then the same campaign re-run against the new rules
- [ ] **Phase 4 — Hybrid cloud:** Entra Cloud Sync (done), Azure Arc–managed servers (done for FS01 and LNX01), Microsoft Sentinel (done: logs from both servers, one tested analytics rule; teardown planned before the trial credit expires) — *in progress* → [write-up](projects/04-hybrid-cloud.md)

## Write-ups

Each write-up follows the same structure: **Goal · Architecture · Key design decisions · Steps · Problems & fixes · Lessons learned · Evidence**.

| Phase | Write-up (EN) | Build guide |
|---|---|---|
| 1 — Network & identity | [01-network-and-identity.md](projects/01-network-and-identity.md) | [phase-1-build-guide.md](docs/phase-1-build-guide.md) |
| 3 — Detection & response (in progress) | [03-detection-and-response.md](projects/03-detection-and-response.md) | — |
| 4 — Hybrid cloud (in progress) | [04-hybrid-cloud.md](projects/04-hybrid-cloud.md) | — |

## Repository layout

```
├── README.md             ← you are here
├── diagrams/             ← network topology (SVG source + PNG)
├── docs/
│   └── phase-1-build-guide.md ← step-by-step build guide
├── projects/             ← write-ups: goal → steps → problems → lessons learned
│   ├── img/phase-N/      ← redacted screenshots
│   └── evidence/phase-1/ ← redacted text evidence (captures, command output)
└── scripts/
    ├── phase-1/          ← scripts generated or required during the GUI build
    └── phase-3/sysmon/   ← Sysmon configuration (tuned for Windows Server Backup) + notes
```

## Skills demonstrated

`Hyper-V` `802.1Q VLANs` `UniFi` `OPNsense` `Firewall rules` `Packet capture` `Active Directory` `DNS` `DHCP relay` `Group Policy` `File services (DFS, FSRM)` `PowerShell` `Linux` `Wazuh` `Sysmon` `Suricata` `Security Onion` `Zeek` `MITRE ATT&CK` `Microsoft Entra ID` `Azure Arc` `Microsoft Sentinel` `KQL`

---

*No credentials, public IPs, keys or identifying details of the real home network are stored in this repository. Screenshots and captures are redacted before they are published; secrets for later phases will live in git-ignored `.env` files with `.env.example` templates.*
