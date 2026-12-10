# Attack coverage — what I tested and what detected it

> **One-page view of the lab's detection work.** Each row is an attack technique I ran against my own isolated lab (attacker VM with Kali Linux and Atomic Red Team), the sensor that detected it, and its status after the detection-engineering step. The layout follows the FBI's FLASH advisories (attack phase → observed activity → MITRE ATT&CK technique), adapted to a lab. Details, decisions and every screenshot are in the [Phase 3 write-up](03-detection-and-response.md) (§4.9 campaign, §4.10 new detections, §4.11 mapping to a current FBI advisory).
>
> This is a **lab, not production**: one small Active Directory domain, techniques run one at a time on purpose. Rows show what the lab's sensors saw, not a guarantee against real attackers.

**Sensors.** *Endpoint* = Wazuh SIEM (security information and event management) + Sysmon + Microsoft Defender on the Windows hosts. *Network* = Suricata on the OPNsense firewall + Security Onion on a mirrored port. *Cloud* = Microsoft Sentinel, run on a time-boxed trial and validated while it was live ([Phase 4](04-hybrid-cloud.md)).

**Status.** ✅ detected with an alert or incident · 🟡 recorded but not alerted, or only partly covered · ⬜ planned next.

**Key findings at a glance**
- **Logged is not detected.** Defender blocked an LSASS credential dump and Tamper Protection blocked an attempt to switch Defender off, yet neither SIEM showed either until the Defender Operational channel and PowerShell Script Block Logging (event 4104) were collected.
- **Sensor placement matters.** The same nmap scan raised about 14 Suricata signatures on Security Onion's mirrored port but only partial alerts on the firewall's own Suricata.
- **A decoy beat a threshold.** A volume-based Kerberoasting rule failed its negative control (a normal logon fired it); a decoy service account (`svc-sqlreport`) gave a single-event, high-severity alert in Wazuh and Sentinel, with no false positives in the negative-control test.

## Techniques tested

The campaign ran eleven techniques (Phase 3 §4.9). This table has 16 rows because it adds the SSH brute force from the pre-flight and splits three campaign techniques into their sub-techniques (persistence into three rows; credential dumping and archive-plus-exfiltration into two each).

| Phase (ATT&CK tactic) | What I ran in the lab | ATT&CK | Detected by | Status | Evidence |
|---|---|---|---|---|---|
| Discovery | Network service scan from the attacker VLAN (virtual LAN) with `nmap -sV` | T1046 | Security Onion (~14 scan signatures); firewall Suricata | ✅ from the start | [161](img/phase-3/161-securityonion-14-et-scan-signatures-nmap-PASS.png) |
| Credential Access | SSH brute force against the Linux server | T1110 | Wazuh (level 10, correlated); Security Onion; Sentinel incident | ✅ from the start | [§4.8](03-detection-and-response.md#48-step-34-preparation--attacker-test-tooling-and-sensors-ready-2026-11-03-to-2026-11-06) (text only: no screenshot of this run was saved); the same Sentinel rule's first incident in Phase 4: [74](img/phase-4/74-defender-incident-1-ssh-brute-force-lnx01-created.png) |
| Credential Access | Password spraying — eight accounts, one guess each | T1110.003 | Wazuh correlation rule (level 10); Sentinel incident after a new rule | ✅ cloud gap fixed | [263](img/phase-3/263-sentinel-t2-rerun-spraying-incident.png) |
| Discovery | Host and network discovery (`systeminfo`, `netstat`, `whoami`) | T1082, T1049, T1033 | Logged by Wazuh and Sentinel; low-level alerts only | 🟡 logged | [170a](img/phase-3/170a-wazuh-fs01-discovery-archives-30-logged.png) |
| Discovery | Domain account and group enumeration by an ordinary user | T1087.002, T1069.002 | Recorded by Security Onion (LDAP/RPC to the domain controller); low-level host alerts | 🟡 next: directory-service auditing | [177](img/phase-3/177-securityonion-ws01-to-dc01-zeek-ldap-dcerpc-dns-ad-recon-logged.png) |
| Defense Evasion | Turn off Defender real-time protection from PowerShell | T1562.001 | Blocked by Tamper Protection; Wazuh (level 12) via PowerShell Script Block Logging; Sentinel incident (tested on the server with a harmless no-op variant) | ✅ gap fixed (was invisible) | [312](img/phase-3/312-wazuh-rerun-t5-ws01-100330-L12-DETECTED-AFTER.png), [314](img/phase-3/314-sentinel-rerun-t5-fs01-incident-10-defender-tampering-high-DETECTED-AFTER.png) |
| Persistence | Registry Run key | T1547.001 | Wazuh (level 10) | ✅ from the start | [185a](img/phase-3/185a-wazuh-ws01-t1547-001-alerts-92041-L10-92302-L6-DETECTED.png) |
| Persistence | Scheduled task | T1053.005 | Wazuh (level 4) | 🟡 next: task-creation auditing | [187](img/phase-3/187-wazuh-ws01-t1053-005-schtasks-92154-92032-low-alerts.png) |
| Persistence | New local account | T1136.001 | Wazuh (level 8) | ✅ from the start | [190](img/phase-3/190-wazuh-ws01-t1136-001-4720-4726-60109-60111-L8-DETECTED.png) |
| Credential Access | Dump LSASS (Local Security Authority Subsystem Service) memory | T1003.001 | Blocked by Defender; Wazuh (level 12); Sentinel incident | ✅ gap fixed (SIEMs were blind) | [247](img/phase-3/247-wazuh-fs01-rerun-defender-1116-rule-62123-level-12-DETECTED-AFTER.png), [249](img/phase-3/249-sentinel-incident-4-defender-malware-detection-fs01-high-DETECTED-AFTER.png) |
| Credential Access | Save the SAM (Security Account Manager) registry hive | T1003.002 | Wazuh (level 14); Sentinel incident after a new rule | ✅ cloud gap fixed | [256](img/phase-3/256-sentinel-incident-5-registry-hive-dump-fs01-high-attack-graph-DETECTED-AFTER.png) |
| Credential Access | Search files for passwords (`findstr`) | T1552.001 | Logged by Wazuh and Sentinel; generic low alert only (level 4) | 🟡 logged | [206](img/phase-3/206-wazuh-fs01-t1552-001-archives-findstr-logged-no-alert.png) |
| Credential Access | Kerberoasting by an ordinary user | T1558.003 | Decoy service account: Wazuh (level 12) and Sentinel incident | ✅ gap fixed (was logged only) | [279](img/phase-3/279-wazuh-t11-rerun-100323-honeypot-L12.png), [293](img/phase-3/293-rerun-t11-sentinel-incident-8-honeypot-spn-high.png) |
| Lateral Movement | Domain-admin credentials used from a workstation to a server's admin share | T1021.002 | Wazuh (level 12; level 8 for an ordinary user); Sentinel incident; Security Onion | ✅ gap fixed (was level 6 for both) | [271a](img/phase-3/271a-wazuh-t10-rerun-target-users-ana-vs-adm.png), [272](img/phase-3/272-sentinel-t10-rerun-lateral-incident.png) |
| Collection | Compress data before exfiltration (`makecab`) | T1560.001 | Wazuh (levels 8 and 6); Sentinel incident | ✅ gap fixed (was logged only) | [316a](img/phase-3/316a-wazuh-rerun-t9-fs01-makecab-targetfilename-commandline.png), [317](img/phase-3/317-sentinel-rerun-t9-fs01-incident-9-makecab-archive-medium-DETECTED-AFTER.png) |
| Exfiltration | Upload the archive over HTTP to the attacker | T1048.003 | Security Onion reconstructed the whole transfer, low alert only | 🟡 next: Security Onion rule | [217](img/phase-3/217-securityonion-hunt-zeek-conn-http-file-exfil-reconstructed.png) |

## Next — planned hardening and detections

| Phase (ATT&CK tactic) | Planned control | ATT&CK it addresses | Status |
|---|---|---|---|
| Discovery | Directory-service auditing (event 4662) on the domain controller, to see AD enumeration | T1087.002 | ⬜ |
| Persistence / Lateral Movement | Object-access auditing: scheduled-task creation (4698) and file-share access (5140) | T1053.005, T1021.002 | ⬜ |
| Exfiltration | Security Onion rule for unusual outbound HTTP uploads from servers | T1048.003 | ⬜ |
| Credential Access | Windows LAPS (Local Administrator Password Solution): unique, rotated local-admin passwords, with read access restricted and audited | T1003.002, T1078.003 | ⬜ |
| Lateral Movement | Admin tiering: domain admins cannot sign in to workstations | T1021.002, T1078.002 | ⬜ |
| Credential Access | Disable LLMNR and NetBIOS over TCP/IP by Group Policy (named in the FBI's ARTEX FLASH) | T1557.001 | ⬜ |
| Exfiltration | Outbound allowlist for the Servers VLAN | T1048 | ⬜ |
| Execution | Disable Windows Script Host by Group Policy where no application needs it, or control scripts with AppLocker (named in the FBI's Gootloader FLASH) | T1059.007 | ⬜ |
| Lateral Movement / Execution | Collect the WMI-Activity and WinRM Operational logs and alert on remote WMI and WinRM use | T1047, T1021.006 | ⬜ |
| Defense Evasion | Wazuh rule for AMSI (Antimalware Scan Interface) tampering in PowerShell script blocks (event 4104) | T1562.001 | ⬜ |
| Credential Access | Re-run technique 8 (credentials in files) after tuning, to confirm it is still logged | T1552.001 | ⬜ |
| Detection quality | Two narrow tuning rules for known noise: the .NET native-image compiler (`mscorsvw.exe`) and Wazuh's own `secedit` scan seen through PowerShell (rule 91816) | — | ⬜ |

---

*Format reference:* FBI FLASH-20261113-001, "Threat Overview of ARTEX Autonomous Penetration Testing Framework", 13 November 2026, TLP:CLEAR (Traffic Light Protocol: no limits on sharing) — [ic3.gov/CSA/2026/261113.pdf](https://www.ic3.gov/CSA/2026/261113.pdf) (retrieved 2026-11-15, SHA256 `3dd86a94d33b29c65f56b4307919b74358e63cfde33a600b61adce5794d169e2`). How the lab's coverage maps to that advisory: [Phase 3 §4.11](03-detection-and-response.md#411-relevance-to-current-threats--fbi-flash-on-artex-2026-11-13).

*Also mapped:* FBI FLASH CC-111626-MW, "Gootloader Malware Using SEO Poisoning and Compromised Websites to Gain Initial Access", 16 November 2026, TLP:CLEAR — [ic3.gov/CSA/2026/261116.pdf](https://www.ic3.gov/CSA/2026/261116.pdf) (retrieved 2026-11-17, SHA256 `90c1fb335604e4728993fadd72b6c0f6bf9620a1ecc275cc709e377c96a58312`). How the lab's coverage maps to it: [Phase 3 §4.12](03-detection-and-response.md#412-relevance-to-current-threats--fbi-flash-on-gootloader-2026-11-16).
