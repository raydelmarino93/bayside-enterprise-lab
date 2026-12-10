# Bayside Logistics — Enterprise Security Homelab

A virtual small-business network that I built, attacked and defended on one Hyper-V host, then connected to Microsoft Azure. It shows networking, Windows identity, detection engineering and hybrid cloud work end to end, with problems, fixes and detection misses documented. This is a **lab, not production**: the company, its users and passwords are fictional.

**Skills shown**
- **SOC and detection engineering:** SIEM monitoring, log analysis, alert triage and false-positive tuning, detection-as-code (Wazuh XML, KQL), deception (honeypot account), MITRE ATT&CK and threat-intel mapping, adversary emulation (Atomic Red Team), root-cause analysis
- **Network security:** VLAN segmentation, default-deny firewall policy (OPNsense), IDS (Suricata), network security monitoring on a mirrored port (Security Onion, Zeek), packet-capture validation
- **Windows and Linux infrastructure:** Active Directory, DNS, DHCP, Group Policy, file services, Hyper-V, Ubuntu domain join, backup and restore
- **Hybrid cloud and identity:** Microsoft Entra ID, MFA, Entra Cloud Sync, least-privilege service principals, Azure Arc, Azure Monitor Agent, Microsoft Sentinel, cost control

**Status:** ✅ Phases 1, 3 and 4 complete · ⏸ Phase 2 (automation) planned last on purpose — the Azure trial credit was time-limited, so detection and hybrid cloud came first.

**Quick links:** [Attack coverage matrix](projects/attack-coverage.md) · [Sample detection rules (KQL and Wazuh XML)](projects/03-detection-and-response.md#sample-detection-logic) · [Architecture and hardware](docs/lab-overview.md)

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
| Segmented network: OPNsense firewall, one VLAN per role, default-deny, lab isolated from home | Segmentation verified with packet captures, which caught and fixed a real leak | [Phase 1](projects/01-network-and-identity.md) |
| Active Directory: DNS, DHCP, Group Policy, file server, Windows 11 client, domain-joined Ubuntu | Least-privilege identity; backups proven by restoring the only domain controller | [Phase 1](projects/01-network-and-identity.md) · [build guide](docs/phase-1-build-guide.md) |
| Three monitoring layers: endpoint (Wazuh + Sysmon + Defender), network (Suricata, Security Onion), cloud (Sentinel, during the Azure trial) | Each layer measured during the attack campaign | [Phase 3](projects/03-detection-and-response.md) |
| 11-technique attack campaign (Kali, Atomic Red Team, MITRE ATT&CK) | Honest "seen by endpoint / network / cloud / nobody" table, gaps included | [Attack coverage](projects/attack-coverage.md) |
| New Wazuh and Sentinel detection rules | 8 detection gaps addressed and re-tested by re-running the attack; rules kept as code | [Wazuh rules](scripts/phase-3/wazuh/) · [Sentinel rules](scripts/phase-4/sentinel/) |
| Hybrid cloud: Entra ID with MFA, Cloud Sync, Azure Arc, Sentinel | Cloud identity and cloud SIEM; Arc and Sentinel removed after the trial, $0.00 cost | [Phase 4](projects/04-hybrid-cloud.md) |

**How it was tested:** one technique at a time from an isolated attacker VLAN → check what each layer logged and what it alerted on → write or fix a rule → re-run the same technique, with a negative control, to verify the detection. Full matrix: [attack coverage](projects/attack-coverage.md).

| Firewall rules per VLAN (Phase 1) | Security Onion: 14 signatures for one scan (Phase 3) |
|---|---|
| <img src="projects/img/phase-1/55-opnsense-all-rules-per-vlan.png" width="420" alt="OPNsense rules per VLAN"> | <img src="projects/img/phase-3/161-securityonion-14-et-scan-signatures-nmap-PASS.png" width="420" alt="Security Onion alerts for an nmap scan"> |
| **Sentinel incident for a gap that was invisible (Phase 3)** | **On-premises users synced to Entra ID (Phase 4)** |
| <img src="projects/img/phase-3/314-sentinel-rerun-t5-fs01-incident-10-defender-tampering-high-DETECTED-AFTER.png" width="420" alt="Sentinel incident: Defender tampering via PowerShell"> | <img src="projects/img/phase-4/38-entra-users-4-synced-admin-not-synced.png" width="420" alt="Entra ID users, four synced from Active Directory"> |

## More

- Write-ups (goal, decisions, steps, problems and fixes, evidence): [Phase 1](projects/01-network-and-identity.md) · [Phase 3](projects/03-detection-and-response.md) · [Phase 4](projects/04-hybrid-cloud.md)
- [Lab overview](docs/lab-overview.md): full architecture, defense in depth, hardware, repository layout and engineering highlights from Phases 1, 3 and 4
- Troubleshooting — every problem with its root cause and fix: [Phase 1](projects/01-network-and-identity.md#5-problems--fixes) · [Phase 3](projects/03-detection-and-response.md#5-problems--fixes) · [Phase 4](projects/04-hybrid-cloud.md#5-problems--fixes)
- Detection rules as code: [Wazuh](scripts/phase-3/wazuh/) · [Sentinel](scripts/phase-4/sentinel/) · all scripts in [`scripts/`](scripts/)

I designed, built, configured, attacked and verified the lab myself; the network layout (one VLAN per role: servers, users, DMZ, security) follows the segmentation I already run on my own home network. Claude (Anthropic) was my assistant for step-by-step planning, drafting queries and rules, and documentation; a rule was kept only after it fired on a live re-run in the lab. Some commits are co-authored by it.

*No credentials, public IP addresses or identifiers of the real home network (device addresses, MAC addresses, device names) are stored here. Screenshots are redacted before publishing, and the repository is scanned with gitleaks before every push.*
