# Bayside Logistics — Enterprise Security Homelab

A virtual small-business network that I built, attacked and defended on one Hyper-V host, then connected to Microsoft Azure. It shows networking, Windows identity, detection engineering and hybrid cloud work end to end, with every problem and every miss documented. This is a **lab, not production**: the company, its users and passwords are fictional.

**Status:** ✅ Phase 1 complete · 🟨 Phase 3 in progress (attack campaign done, closing detection gaps) · 🟨 Phase 4 in progress (Azure part torn down on 2026-11-16, final cost check 2026-11-20) · ⏸ Phase 2, a small automation phase, planned after Phases 3 and 4.

```mermaid
flowchart LR
    NET((Internet)) --- UCG["Home gateway<br/>isolated lab VLAN 50"] --- FW["FW01 · OPNsense firewall<br/>Suricata IDS"]
    subgraph LAB["Hyper-V host · private virtual switch"]
        FW
        S["VLAN 110 Servers<br/>DC01 · FS01 · LNX01"]
        U["VLAN 120 Users<br/>WS01 (Windows 11)"]
        D["VLAN 130 DMZ<br/>(reserved)"]
        SEC["VLAN 140 Security<br/>SIEM01 Wazuh · SO01 Security Onion"]
        RED["VLAN 160 Red<br/>KALI01 attacker"]
    end
    FW --- S & U & D & SEC & RED
    S -. "Entra Cloud Sync · Azure Arc · logs" .-> AZ[("Microsoft Azure<br/>Entra ID · Sentinel")]
```

## Results

| What I built | What it proves | Details |
|---|---|---|
| Segmented network: OPNsense firewall, one VLAN (virtual LAN) per role, default-deny rules, lab isolated from the home network by two independent layers | Network segmentation verified with packet captures — which found and closed a real leak of home device names into the lab | [Phase 1](projects/01-network-and-identity.md) |
| Active Directory (AD) domain: DNS, DHCP relay, Group Policy, a file server with role-based permissions, a Windows 11 client and a domain-joined Ubuntu server | Identity and access management with least-privilege accounts, and backups proven by restoring the only domain controller | [Phase 1](projects/01-network-and-identity.md) · [build guide](docs/phase-1-build-guide.md) |
| Three sensor layers: Wazuh SIEM (security information and event management) with Sysmon on the endpoints, Suricata IDS (intrusion detection system) on the firewall, Security Onion on a mirrored port | Endpoint and network monitoring built, tuned and tested end to end | [Phase 3](projects/03-detection-and-response.md) |
| An 11-technique attack campaign from Kali Linux with Atomic Red Team, mapped to MITRE ATT&CK | An honest "seen by endpoint / network / cloud / nobody" table, gaps included | [Attack coverage](projects/attack-coverage.md) |
| New Wazuh and Microsoft Sentinel detection rules, each proven by re-running the attack | Detection engineering: eight gaps closed, rules kept as code | [Wazuh rules](scripts/phase-3/wazuh/) · [Sentinel rules](scripts/phase-4/sentinel/) |
| Hybrid cloud: own Microsoft Entra ID tenant with multi-factor authentication (MFA), Entra Cloud Sync, three servers in Azure Arc sending logs to Microsoft Sentinel, then a full teardown | Cloud identity, cloud SIEM and cost control on a time-boxed trial credit | [Phase 4](projects/04-hybrid-cloud.md) |

| Firewall rules per VLAN (Phase 1) | Security Onion: 14 signatures for one scan (Phase 3) |
|---|---|
| <img src="projects/img/phase-1/55-opnsense-all-rules-per-vlan.png" width="420" alt="OPNsense rules per VLAN"> | <img src="projects/img/phase-3/161-securityonion-14-et-scan-signatures-nmap-PASS.png" width="420" alt="Security Onion alerts for an nmap scan"> |
| **Sentinel incident for a gap that was invisible (Phase 3)** | **On-premises users synced to Entra ID (Phase 4)** |
| <img src="projects/img/phase-3/314-sentinel-rerun-t5-fs01-incident-10-defender-tampering-high-DETECTED-AFTER.png" width="420" alt="Sentinel incident: Defender tampering via PowerShell"> | <img src="projects/img/phase-4/38-entra-users-4-synced-admin-not-synced.png" width="420" alt="Entra ID users, four synced from Active Directory"> |

## More

- Write-ups (goal, decisions, steps, problems and fixes, evidence): [Phase 1](projects/01-network-and-identity.md) · [Phase 3](projects/03-detection-and-response.md) · [Phase 4](projects/04-hybrid-cloud.md)
- [Lab overview](docs/lab-overview.md): full architecture, defense in depth, hardware, repository layout and the Phase 1 highlights
- Scripts and detection content: [`scripts/`](scripts/)

I built, configured and attacked the lab myself; I used Claude (Anthropic) as an assistant for planning, documentation and review, so some commits are co-authored by it.

*No credentials, public IP addresses or details of the real home network are stored here. Screenshots are redacted before publishing, and the repository is scanned with gitleaks before every push.*
