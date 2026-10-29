# Phase 3 — Detection & Response

> **Status:** 🟨 In progress — step 3.1 done (2026-10-28 / 29): a Wazuh SIEM on its own VM in the Security VLAN, Wazuh agents on all four lab machines, and Sysmon (the Windows built-in feature) collected centrally with a maintained, hash-verified configuration. Next: 3.2 Suricata on OPNsense, 3.3 Security Onion, 3.4 attack campaign, 3.5 comparison and MITRE ATT&CK mapping.
>
> **Evidence:** screenshots are published in [`img/phase-3/`](img/phase-3/). They contain only lab data (`10.10.x.x`, Bayside hosts), so none needed redaction. The Sysmon configuration and its documentation are in [`../scripts/phase-3/sysmon/`](../scripts/phase-3/sysmon/).

---

## 1. Goal

Give *Bayside Logistics* the ability to **see** what happens on its machines, so that Phase 3 can later attack the lab on purpose and measure what each sensor notices.

Phase 3 plan:

| Step | Content | Status |
|---|---|---|
| 3.1 | Wazuh SIEM + agents + Sysmon on the endpoints | ✅ 2026-10-28 / 29 |
| 3.2 | Suricata on OPNsense (IDS only) → Wazuh | ⬜ |
| 3.3 | Security Onion (Eval) with Hyper-V port mirroring | ⬜ |
| 3.4 | Attack campaign (Kali + Atomic Red Team), every sensor recording | ⬜ |
| 3.5 | Comparison "seen by endpoint / network / cloud / nobody", MITRE ATT&CK mapping, new detection rules, re-run | ⬜ |

The campaign runs **before** the Phase 4 Sentinel teardown, so Microsoft Sentinel acts as a third sensor next to the endpoint (Wazuh + Sysmon) and network (Suricata, Security Onion) ones.

This is a **lab**: all machines, users and data are fictional, and the findings below describe lab behavior, not production experience.

## 2. Architecture (after step 3.1)

```
VLAN 110 Servers        VLAN 120 Users          VLAN 140 Security
 DC01  agent 002         WS01  agent 004         SIEM01  10.10.40.10
 FS01  agent 001                                  Wazuh manager + indexer + dashboard
 LNX01 agent 003                                  (Ubuntu Server 24.04, not domain-joined)
        │                      │                          ▲
        └── TCP 1514/1515 ─────┴──────────────────────────┘
                 (events + enrolment, through FW01)

Dashboard https://10.10.40.10  ← reachable from VLAN 110 only
Windows hosts: built-in Sysmon → channel Microsoft-Windows-Sysmon/Operational → Wazuh agent
```

| Component | Detail |
|---|---|
| SIEM01 | Hyper-V Gen 2 VM, 4 vCPU, 8 GB static RAM, 80 GB disk, VLAN 140, `10.10.40.10`, Ubuntu Server 24.04.5, Wazuh 4.14 all-in-one |
| Agents | Wazuh 4.14.9 on FS01, DC01, LNX01, WS01 |
| Sysmon | Windows built-in feature on WS01, FS01, DC01; sysmon-modular *Balanced* configuration |
| Firewall | Aliases `WAZUH_SERVER`, `WAZUH_AGENT_PORTS`; one rule lets the Users VLAN reach SIEM01 on TCP 1514/1515 only |

## 3. Key design decisions

| Decision | Why |
|---|---|
| **SIEM01 on Ubuntu Server 24.04 LTS, not 26.04** | The Wazuh 4.14 quick start lists Ubuntu up to 24.04. The ready-made OVA targets VirtualBox/VMware, not Hyper-V. All-in-one is the documented option for up to 100 agents. |
| **Own VM in the Security VLAN (140), static `10.10.40.10`** | Phase 1 reserved VLAN 140 for security tooling; the existing Security → any rule gives it internet access, and the floating rule keeps lab → home blocked. |
| **SIEM01 is not domain-joined** | The system that watches the domain must not depend on it, nor be reachable through it if the domain is compromised. |
| **4 vCPU / 8 GB / 80 GB** | Wazuh's documented minimum for 1–25 agents is 4 vCPU, 8 GiB RAM, 50 GB. |
| **Start action *Nothing*, stop action *Shut down*** | 8 GB is only needed in Phase 3 sessions; a clean shutdown protects the indexer. |
| **Time from DC01 with chrony** | Correlating events across hosts needs the same clock as the sources. |
| **Checkpoint before installing Wazuh** | SIEM01 has no Azure Arc identity, so checkpoints are safe here (unlike FS01 and LNX01). |
| **Agents enrol with a one-liner (MSI parameters `WAZUH_MANAGER`, `WAZUH_AGENT_NAME`), manager by IP** | The documented path; reproducible in a Phase 2 script; no dependence on DNS. |
| **Users VLAN → SIEM01 only on TCP 1514/1515, via aliases; no 443** | Least privilege: workstations can report but never reach the dashboard. Proven with `Test-NetConnection` (1515 open, 443 blocked). |
| **WS01 agent installed from the local account `.\LocalAdmin`** | Local administration without using a privileged domain account on a user workstation. |
| **Built-in Sysmon instead of the Sysinternals download** | It is part of the OS, installed from *Optional features*, serviced by Windows Update; the two cannot coexist, so one source everywhere. |
| **Sysmon channel collected by the central `agent.conf` of group *default*** | One change reaches every Windows agent; the Linux agent ignores it. |
| **sysmon-modular *Balanced*, verified by SHA256 before deployment** | Maintained, tagged with MITRE ATT&CK technique IDs and listed by Microsoft's Sysmon documentation as a community configuration. Balanced, not verbose, to keep volume reasonable on 2-vCPU VMs. A matching hash proves **integrity** (the file is the one that was published), not **trust**; trust comes from the source's reputation and public review. |
| **No browser on DC01; configuration delivered by pull or paste** | A browser is a common entry point; the domain controller stays off the internet. |
| **Tier 0 credentials never typed on a lower-tier server** | DC01 pulled the file from FS01 instead of FS01 pushing it with a domain admin credential; FS01 will be a campaign target. |
| **Servers get a tuned configuration, WS01 keeps upstream** | The noise only exists where Windows Server Backup runs (problem B). The exclusion is limited to one binary **and** snapshot paths. |
| **Alerts from Windows maintenance and from the agents themselves are not silenced yet** | Tuning must be a narrow, reviewed rule, written knowing what the campaign will exercise. |
| **DC01 memory 4 → 6 GB, FS01 stays at 4 GB** | DC01 was at 82 % with AD, the Cloud Sync agent, Wazuh and Sysmon; FS01 at 70 %. Host RAM is reserved for Security Onion and Kali. |

## 4. Steps completed

### 4.1 Step 3.1a — SIEM01 and Wazuh (2026-10-28)

1. Created SIEM01 (Gen 2, 4 vCPU instead of the wizard's default 8, 8 GB static, 80 GB, `LAB-INT` VLAN 140, Secure Boot with the *Microsoft UEFI Certificate Authority* template, time synchronization off, start action *Nothing*, stop action *Shut down*).
2. Installed Ubuntu Server 24.04.5, static address `10.10.40.10`, gateway `10.10.40.1`, DNS `10.10.10.10`; chrony configured against DC01.
3. Took a checkpoint, then ran the Wazuh installer in all-in-one mode.
4. Opened the dashboard from VLAN 110 (`https://10.10.40.10`) — [screenshot 1](img/phase-3/1-siem01-wazuh-dashboard-overview-no-agents.png): no agents yet.

### 4.2 Step 3.1b — agents and firewall (2026-10-28)

1. FS01, DC01, LNX01: deployed from the dashboard's *Deploy new agent* wizard ([2](img/phase-3/2-wazuh-deploy-agent-wizard-windows-fs01.png)); all three **Active** ([4](img/phase-3/4-wazuh-agents-fs01-dc01-lnx01-active.png)). LNX01 runs Ubuntu 26.04, which Wazuh 4.14 does not list as supported; the agent works anyway (observed, not guaranteed).
2. OPNsense: aliases `WAZUH_SERVER` and `WAZUH_AGENT_PORTS` ([5](img/phase-3/5-opnsense-aliases-wazuh-server-and-ports.png)) and a Users → SIEM01 rule for TCP 1514/1515 **above** the Users → lab networks block ([6](img/phase-3/6-opnsense-users-rule-wazuh-agents-above-block.png)).
3. WS01: from `Test-NetConnection`, port 1515 open and 443 blocked ([8](img/phase-3/8-ws01-siem01-1515-open-443-blocked-PASS.png)); agent installed; four agents active ([9](img/phase-3/9-wazuh-agents-four-active-fs01-dc01-lnx01-ws01.png)).

### 4.3 Step 3.1c — Sysmon on Windows (2026-10-28)

1. Installed the *Sysmon* optional feature and started it with `sysmon -i` (the feature does not start by itself) — WS01 [10](img/phase-3/10-ws01-sysmon-builtin-installed-default-config.png), FS01 [15](img/phase-3/15-fs01-sysmon-feature-installed-server-2025.png). `sysmon -i` is a command because the GUI only adds the feature.
2. Events appear in *Event Viewer → Applications and Services Logs → Microsoft → Windows → Sysmon → Operational* ([11](img/phase-3/11-ws01-eventviewer-sysmon-operational-events.png)).
3. Collected centrally: *Agents management → Groups → default → Files → agent.conf* with a `<localfile>` for `Microsoft-Windows-Sysmon/Operational` (`eventchannel`), restricted to `os="Windows"` ([12](img/phase-3/12-wazuh-group-default-agentconf-sysmon-channel-saved.png)).
4. Sysmon-based alerts visible in *Threat Hunting* ([14](img/phase-3/14-wazuh-threat-hunting-ws01-rule-groups-sysmon-eid1.png), filter `rule.groups: sysmon_eid1`).

### 4.4 Step 3.1d — a real Sysmon configuration (2026-10-29)

The default built-in configuration has **no rules installed** and leaves network connection and image-loading events disabled (`sysmon -c` with no file dumps it), so only process creation (ID 1) and termination (ID 5) were logged.

1. Chose sysmon-modular *Balanced* (Olaf Hartong). Its configurations are release assets: `https://github.com/olafhartong/sysmon-modular/releases/latest/download/sysmonconfig.xml`. Built from commit `a45dedb`, generated for Sysmon 15.21 with `schemaversion="4.91"`, the same schema the built-in Sysmon reports (`sysmon -s`).
2. **Integrity check** before use: `Get-FileHash` gives SHA256 `64BEC37B…797E`, identical to the release's `SHA256SUMS` ([21](img/phase-3/21-ws01-sysmonconfig-sha256-matches-release.png)).
3. **WS01:** applied with `sysmon -c C:\Sysmon\sysmonconfig.xml` (takes effect immediately); new event IDs 3, 22, 13, 11, 7 start to appear ([22](img/phase-3/22-ws01-sysmon-modular-config-new-event-ids.png)).
4. **FS01:** same file, then replaced by the tuned one (problem B).
5. **DC01:** no browser on a domain controller. A first attempt to copy the file from FS01 to `\\DC01\C$` asked for credentials, because the FS01 session is not a domain admin on DC01 — the decision was **not to type Tier 0 credentials on FS01**; DC01 pulled the file from `\\FS01\C$\Sysmon` instead.
6. Reading a Sysmon event: the `RuleName` field carries the sysmon-modular tag (for example `technique_id=T1036,technique_name=Masquerading` on a network connection by Defender's `MpDefenderCoreService.exe`, [23](img/phase-3/23-ws01-sysmon-event3-rulename-mitre-tag.png)). It means "logged by the rule that watches for T1036", **not** "T1036 was detected".
7. Alert triage example: Wazuh rule 92058, level 12 (*Application Compatibility Database launched*, T1546.011) on WS01 for `sdbinst.exe -m -bg`, parent `svchost.exe … PcaSvc`, user SYSTEM, Microsoft-signed. This is the Program Compatibility Assistant doing maintenance; Elastic's detection rule explicitly excludes `-m` with `-bg`. Classified as a **false positive**; a tuning candidate (exact command line plus parent), not tuned yet.

## 5. Problems & fixes

| # | Problem | Root cause | Fix |
|---|---|---|---|
| A | On FS01 and DC01 the Wazuh agent logged `EvtSubscribe` errors for the Sysmon channel, and Event Viewer showed error **4201** when opening it ([16](img/phase-3/16-problem-fs01-ossec-log-evtsubscribe-sysmon-4201.png), [17](img/phase-3/17-problem-fs01-eventviewer-sysmon-operational-4201.png)). On WS01 the same feature worked immediately. | On the servers the Event Log service had been running since boot and had not loaded the new Sysmon channel; it only registers channels at start. | **One reboot** after enabling the feature. Afterwards the channel opens in Event Viewer on DC01 and FS01 ([18](img/phase-3/18-dc01-eventviewer-sysmon-operational-AFTER-reboot.png), [19](img/phase-3/19-fs01-eventviewer-sysmon-operational-AFTER-reboot.png)) and Wazuh shows Sysmon alerts from both ([20](img/phase-3/20-wazuh-threat-hunting-sysmon-fs01-dc01.png)). |
| B | Right after the sysmon-modular configuration was applied on DC01, **2,253 Sysmon event 2 ("file creation time changed")** appeared within minutes, all from `wbengine.exe` ([24](img/phase-3/24-problem-dc01-sysmon-event2-wbengine-timestomp-flood.png)). The System State backup ran 9:00–9:32, 20.69 GB, *Successful* ([25](img/phase-3/25-dc01-wsb-system-state-backup-0900-0932.png)). DC01 (2 vCPU) was near 100 % CPU while it ran. | Windows Server Backup touches every file inside its VSS snapshot (`\\?\Volume{…}\Windows\WinSxS\…`). The upstream rule "an `.exe` whose creation time changes" (T1070.006, *Timestomp*) fired with `CreationUtcTime` equal to `PreviousCreationUtcTime`, i.e. nothing was actually altered. **How much of the CPU load came from Sysmon and the Wazuh agent was not measured**: Task Manager's graph starts only when opened, so the CPU before 9:29 is unknown. | `scripts/phase-3/sysmon/sysmonconfig-bayside-servers.xml` = upstream plus **one narrow exclusion** in `FileCreateTime onmatch="exclude"` (`Image` is `C:\Windows\system32\wbengine.exe` **and** `TargetFilename` begins with `\\?\Volume{`). Applied on FS01 (09:46:41) and DC01 (09:48:26); Sysmon event 16 records the configuration path and its SHA256 `519AAE19…3DC2` ([27](img/phase-3/27-dc01-sysmon-event16-tuned-config-hash.png)). WS01 keeps the upstream file (no Windows Server Backup there). **AFTER evidence pending**: next 9:00 backup (CPU watched from before it starts, and no `wbengine` event 2). |
| C | Hash check of the tuned configuration on FS01 showed an **older hash** than expected ([26](img/phase-3/26-fs01-tuned-config-hash-stale-vs-correct.png)). | The copy delivered to FS01 was an earlier version of the file: an update written over the same path did not replace the old file on the host side. | Re-delivered under a new file name and verified: both servers now show `519AAE19…3DC2`. The check caught a stale file *because* it was not skipped. |

Smaller observations (no fix needed yet): the Wazuh installer wizard proposed 8 vCPU (set to 4 before first boot); Ubuntu 24.04 uses `systemd-timesyncd` by default and Ubuntu 26.04 chrony; OPNsense port aliases show no `Loaded#` column (expected, unlike problem 11 of Phase 1); a local account on WS01 needs the `.\LocalAdmin` form at the "Sign in to: BAYSIDE" screen; Wazuh's own SCA scan triggers Sysmon-based rules (92066, 92021) about the agent's directory.

### Known noise — tuning backlog (decide before the campaign; narrow rules only)

1. Wazuh SCA scan → rules 92066 / 92021 (SecEdit run from PowerShell in the agent directory).
2. `sdbinst.exe -m -bg` from PcaSvc → rule 92058.
3. Recurring 92052 / 92032 ("cmd started by abnormal process") on FS01 and DC01 around boot — origin not checked yet.
4. Sysmon `RuleName` tags on Defender and Azure Monitor Agent binaries (T1036, T1574.010) — collected, no Wazuh alert seen.

**Architecture note for the campaign:** Wazuh's *Threat Hunting* shows **alerts** (events that matched a rule with level > 0), not every raw event. A Sysmon event with no matching rule is not stored unless archives (`logall_json`) are enabled. Whether to enable archives temporarily (SIEM01 has ~75 GB free) must be decided before step 3.4, because it decides what "seen by the endpoint" can mean.

## 6. Lessons learned

*To be written in my own words at the end of the phase.*

## 7. Evidence (screenshot checklist)

Every screenshot is in [`img/phase-3/`](img/phase-3/). ✅ = captured.

| Evidence | File | |
|---|---|---|
| Wazuh dashboard before any agent | [`1-siem01-wazuh-dashboard-overview-no-agents.png`](img/phase-3/1-siem01-wazuh-dashboard-overview-no-agents.png) | ✅ |
| Deploy-agent wizard (Windows, FS01) | [`2-wazuh-deploy-agent-wizard-windows-fs01.png`](img/phase-3/2-wazuh-deploy-agent-wizard-windows-fs01.png) | ✅ |
| FS01, DC01, LNX01 active | [`4-wazuh-agents-fs01-dc01-lnx01-active.png`](img/phase-3/4-wazuh-agents-fs01-dc01-lnx01-active.png) | ✅ |
| OPNsense aliases | [`5-opnsense-aliases-wazuh-server-and-ports.png`](img/phase-3/5-opnsense-aliases-wazuh-server-and-ports.png) | ✅ |
| Users → SIEM01 rule above the block | [`6-opnsense-users-rule-wazuh-agents-above-block.png`](img/phase-3/6-opnsense-users-rule-wazuh-agents-above-block.png) | ✅ |
| WS01: 1515 open, 443 blocked (PASS) | [`8-ws01-siem01-1515-open-443-blocked-PASS.png`](img/phase-3/8-ws01-siem01-1515-open-443-blocked-PASS.png) | ✅ |
| Four agents active | [`9-wazuh-agents-four-active-fs01-dc01-lnx01-ws01.png`](img/phase-3/9-wazuh-agents-four-active-fs01-dc01-lnx01-ws01.png) | ✅ |
| Built-in Sysmon installed, default configuration (WS01) | [`10-ws01-sysmon-builtin-installed-default-config.png`](img/phase-3/10-ws01-sysmon-builtin-installed-default-config.png) | ✅ |
| Sysmon events in Event Viewer (WS01) | [`11-ws01-eventviewer-sysmon-operational-events.png`](img/phase-3/11-ws01-eventviewer-sysmon-operational-events.png) | ✅ |
| Central `agent.conf` with the Sysmon channel | [`12-wazuh-group-default-agentconf-sysmon-channel-saved.png`](img/phase-3/12-wazuh-group-default-agentconf-sysmon-channel-saved.png) | ✅ |
| Threat Hunting, `sysmon_eid1` | [`14-wazuh-threat-hunting-ws01-rule-groups-sysmon-eid1.png`](img/phase-3/14-wazuh-threat-hunting-ws01-rule-groups-sysmon-eid1.png) | ✅ |
| Sysmon feature installed on Server 2025 (FS01) | [`15-fs01-sysmon-feature-installed-server-2025.png`](img/phase-3/15-fs01-sysmon-feature-installed-server-2025.png) | ✅ |
| Problem A, BEFORE: agent log (FS01) | [`16-problem-fs01-ossec-log-evtsubscribe-sysmon-4201.png`](img/phase-3/16-problem-fs01-ossec-log-evtsubscribe-sysmon-4201.png) | ✅ |
| Problem A, BEFORE: Event Viewer 4201 (FS01) | [`17-problem-fs01-eventviewer-sysmon-operational-4201.png`](img/phase-3/17-problem-fs01-eventviewer-sysmon-operational-4201.png) | ✅ |
| Problem A, AFTER: DC01 | [`18-dc01-eventviewer-sysmon-operational-AFTER-reboot.png`](img/phase-3/18-dc01-eventviewer-sysmon-operational-AFTER-reboot.png) | ✅ |
| Problem A, AFTER: FS01 | [`19-fs01-eventviewer-sysmon-operational-AFTER-reboot.png`](img/phase-3/19-fs01-eventviewer-sysmon-operational-AFTER-reboot.png) | ✅ |
| Wazuh Sysmon alerts from FS01 and DC01 | [`20-wazuh-threat-hunting-sysmon-fs01-dc01.png`](img/phase-3/20-wazuh-threat-hunting-sysmon-fs01-dc01.png) | ✅ |
| Configuration hash matches the release | [`21-ws01-sysmonconfig-sha256-matches-release.png`](img/phase-3/21-ws01-sysmonconfig-sha256-matches-release.png) | ✅ |
| New event IDs after sysmon-modular | [`22-ws01-sysmon-modular-config-new-event-ids.png`](img/phase-3/22-ws01-sysmon-modular-config-new-event-ids.png) | ✅ |
| `RuleName` carries a MITRE tag (not a detection) | [`23-ws01-sysmon-event3-rulename-mitre-tag.png`](img/phase-3/23-ws01-sysmon-event3-rulename-mitre-tag.png) | ✅ |
| Problem B, BEFORE: event 2 flood | [`24-problem-dc01-sysmon-event2-wbengine-timestomp-flood.png`](img/phase-3/24-problem-dc01-sysmon-event2-wbengine-timestomp-flood.png) | ✅ |
| Problem B, BEFORE: the backup that caused it | [`25-dc01-wsb-system-state-backup-0900-0932.png`](img/phase-3/25-dc01-wsb-system-state-backup-0900-0932.png) | ✅ |
| Problem C: stale vs correct hash | [`26-fs01-tuned-config-hash-stale-vs-correct.png`](img/phase-3/26-fs01-tuned-config-hash-stale-vs-correct.png) | ✅ |
| Tuned configuration active (Sysmon event 16) | [`27-dc01-sysmon-event16-tuned-config-hash.png`](img/phase-3/27-dc01-sysmon-event16-tuned-config-hash.png) | ✅ |
| Problem B, AFTER: next 9:00 backup, CPU and no `wbengine` event 2 | — | ⬜ |
