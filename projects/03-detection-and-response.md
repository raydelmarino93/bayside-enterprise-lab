# Phase 3 — Detection & Response

> **Status:** 🟨 In progress — step 3.1 done (2026-10-28 / 29): a Wazuh SIEM on its own VM in the Security VLAN, Wazuh agents on all four lab machines, and Sysmon (the Windows built-in feature) collected centrally with a maintained, hash-verified configuration. Step 3.2 done (2026-10-29): Suricata on the OPNsense firewall in detection-only mode on the four internal VLANs, its alerts forwarded to Wazuh by a fifth agent on the firewall, tested end to end. Next: 3.3 Security Onion, 3.4 attack campaign, 3.5 comparison and MITRE ATT&CK mapping.
>
> **Evidence:** screenshots are published in [`img/phase-3/`](img/phase-3/). They contain only lab data (`10.10.x.x`, Bayside hosts), so none needed redaction. The Sysmon configuration and its documentation are in [`../scripts/phase-3/sysmon/`](../scripts/phase-3/sysmon/).

---

## 1. Goal

Give *Bayside Logistics* the ability to **see** what happens on its machines, so that Phase 3 can later attack the lab on purpose and measure what each sensor notices.

Phase 3 plan:

| Step | Content | Status |
|---|---|---|
| 3.1 | Wazuh SIEM + agents + Sysmon on the endpoints | ✅ 2026-10-28 / 29 |
| 3.2 | Suricata on OPNsense (IDS only) → Wazuh | ✅ 2026-10-29 |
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
| Network IDS (3.2) | Suricata built into OPNsense 26.7.7, *PCAP live mode (IDS)*, interfaces DMZ, Security, Servers, USERS (not WAN), ET Open rulesets; alerts read by the `os-wazuh-agent` plugin (Wazuh agent 4.14.8, agent 005, reports from `10.10.40.1`) |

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
| **Suricata on the firewall, not (only) a separate sensor** | FW01 is the only router between the lab VLANs and to the internet, so every inter-VLAN and outbound connection crosses it; Suricata is built into OPNsense (no extra VM or RAM). Limit, on purpose: traffic **inside** one VLAN (DC01 ↔ FS01 ↔ LNX01 on VLAN 110) never reaches the firewall — Security Onion with port mirroring (3.3) covers that, and the gap is part of the final comparison. |
| **IDS only (*PCAP live*), never IPS** | The sensor must observe, not change, the traffic: no risk of cutting the outbound 443 that Azure Arc and Sentinel need, and no automatic block in the middle of the campaign. |
| **Internal VLAN interfaces, not WAN** | On WAN the traffic is already NATed, so every alert would show the firewall instead of the real host (OPNsense documentation). Side effect accepted: a connection between two VLANs crosses two monitored interfaces and can be alerted twice. |
| **ET Open rulesets (free)** | No licence needed; the documentation warns it is not full coverage — that is something the campaign will measure. |
| **Firewall agent with Active response disabled** | The plugin enables it by default; it would let the Wazuh manager add firewall blocks on FW01. A sensor should not be able to change what it watches, and a compromised SIEM must not be able to steer the firewall. |
| **Test with a page served inside the lab** | The public test URL used by many guides no longer serves the test content (problem D); a page on SIEM01 fetched by LNX01 crosses the firewall, is repeatable and does not depend on a third-party site. |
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

### 4.5 Step 3.2 — Suricata on OPNsense → Wazuh (2026-10-29)

1. New encrypted OPNsense configuration backup before changing the firewall (kept offline).
2. FW01 resources checked first: 502 MB of 4 GB RAM in use, load 0.35 — no resize needed.
3. *Services → Intrusion Detection → Administration → Download*: all **ET open/** rulesets enabled and downloaded ([28](img/phase-3/28-opnsense-ids-et-open-rulesets-downloaded-enabled.png)).
4. *Settings*: **Enabled**, *Capture mode* **PCAP live mode (IDS)**, promiscuous mode off, interfaces **DMZ, Security, Servers, USERS** (WAN not selected), default pattern matcher and logging ([29](img/phase-3/29-opnsense-ids-settings-pcap-live-ids-four-internal-vlans.png)). Rule `2100498` (*GPL ATTACK_RESPONSE id check returned root*, `emerging-attack_response.rules`) checked as enabled with action *alert*.
5. **Test inside the lab:** SIEM01 served a text file containing `uid=0(root) gid=0(root) groups=0(root)` — what the `id` command returns on a compromised host — with a temporary `python3 -m http.server 8000` ([30a](img/phase-3/30a-siem01-python-http-server-test-page-uid-root.png)); LNX01 fetched it with `curl` ([30b](img/phase-3/30b-lnx01-curl-test-page-from-siem01.png)). Suricata raised `2100498` on the **Security** and the **Servers** interface (the same connection seen entering and leaving the firewall) plus `2034636` *ET INFO Python SimpleHTTP ServerBanner*, all with action **allowed** ([30](img/phase-3/30-opnsense-ids-alerts-test-2100498-security-and-servers-PASS.png)).
6. *System → Firmware → Plugins → community plugins*: installed **os-wazuh-agent 1.3_1**, which brings **wazuh-agent 4.14.8** — older than the 4.14.9 manager, which Wazuh accepts ([31](img/phase-3/31-opnsense-plugin-os-wazuh-agent-install-agent-4-14-8.png)).
7. *Services → Wazuh Agent → Settings*: manager `10.10.40.10`, enrolment port 1515, **Intrusion detection events** on, no syslog applications yet, **Active response off** ([32](img/phase-3/32-opnsense-wazuh-agent-settings-ids-events-active-response-off.png)). FW01 enrolled as **agent 005**, address `10.10.40.1` (the firewall's own address in the Security VLAN); the red dot next to its version is Wazuh flagging an agent older than the manager ([33](img/phase-3/33-wazuh-agents-five-active-fw01-005-agent-4-14-8.png)).
8. **End-to-end test** (same page, 15:02 UTC): Wazuh shows both Suricata alerts from `FW01.bayside.internal`, rule **86601**, groups `ids, suricata` ([34](img/phase-3/34-wazuh-threat-hunting-fw01-suricata-alerts-86601-PASS.png)). OPNsense shows the same two alerts for that test ([35](img/phase-3/35-opnsense-ids-alerts-second-test-servers-only-matches-wazuh.png)), so nothing was lost between the firewall and the SIEM.

Observations, not explained yet: in the second test Suricata alerted only on the **Servers** interface, while the first test produced the same rule on both interfaces — to be checked in the pre-flight test before the campaign, because it affects how network alerts are counted. Wazuh gives every Suricata alert the same **level 3** (rule 86601) whatever the signature — raising severity for selected signatures belongs to step 3.5. Right after enrolling, FW01 produced a batch of *rootcheck* alerts (rule 510, level 7) — added to the tuning backlog, not reviewed yet.

### 4.6 Alert triage — every high-severity Windows alert of the first day (2026-10-29)

Before adding more sensors, every Wazuh alert of **level 12 or higher** from the Windows agents in the last 24 hours was traced to the process behind it. Method: filter by `rule.id` in *Threat Hunting*, add the Sysmon fields as columns (`image`, `targetFilename`, `imageLoaded`, `commandLine`, `parentCommandLine`), correlate the time with what was being done in the lab, and check the binary's signature when the path alone does not settle it.

| Rule | Level | What it said | What it actually was | Verdict |
|---|---|---|---|---|
| 92213 *Executable file dropped in folder commonly used by malware* (T1105) | **15** | 1× DC01, 4× FS01 | Every file was `…\AppData\Local\Temp\__PSScriptPolicyTest_<random>.ps1`: PowerShell writes and deletes this file at start-up to test whether AppLocker allows scripts. Created by `powershell.exe` (4×, each time an admin opened PowerShell — the DC01 one 7 s before the Sysmon configuration was applied by the same user) and once by `sdiagnhost.exe` (Windows troubleshooting host; what started it at 10:17 is not known). The Sigma rule for this file excludes exactly these processes ([36](evidence/phase-3/36-wazuh-alert-92213-dc01-psscriptpolicytest.json), [37](img/phase-3/37-wazuh-92213-fs01-all-psscriptpolicytest-powershell-sdiagnhost.png)) | False positive — **every PowerShell start = level-15 alert** |
| 92151 *PowerShell automation library loaded – possible unmanaged PowerShell* | 12 | 1× DC01 | `C:\Windows\System32\ServerManager.exe` loading `System.Management.Automation.ni.dll` — Server Manager uses PowerShell internally ([38](img/phase-3/38-wazuh-92151-dc01-servermanager-loads-system-management-automation.png)) | False positive |
| 92910 *Explorer process was accessed by … possible process injection* | 12 | WS01 every 30 min | `C:\Users\LocalAdmin\AppData\Local\Microsoft\OneDrive\OneDrive.exe` (standard per-user path); signature *OK*, Microsoft Corporation, *Microsoft Windows Code Signing PCA 2024* ([39](img/phase-3/39-ws01-onedrive-exe-signature-ok-microsoft-corporation.png)). A valid signature proves who published the file and that it is unmodified, not what it does — the verdict rests on path + signature + a regular, known behavior (shell integration) | False positive |
| 92058 *Application Compatibility Database launched* (T1546.011) | 12 | FS01 and DC01 at :19, WS01 at :54, every hour | All 8 identical: `sdbinst.exe -m -bg`, parent `svchost.exe -k LocalSystemNetworkRestricted -p -s PcaSvc` ([40](img/phase-3/40-wazuh-92058-all-sdbinst-m-bg-pcasvc-hourly.png)) | False positive (scheduled maintenance) |

Result: **no true positive; four rules that would bury the campaign in noise** — Atomic Red Team runs most of its tests through PowerShell, so rule 92213 alone would raise a level-15 alert for each one. Each gets a narrow tuning candidate in the backlog below; none is applied yet.

## 5. Problems & fixes

| # | Problem | Root cause | Fix |
|---|---|---|---|
| A | On FS01 and DC01 the Wazuh agent logged `EvtSubscribe` errors for the Sysmon channel, and Event Viewer showed error **4201** when opening it ([16](img/phase-3/16-problem-fs01-ossec-log-evtsubscribe-sysmon-4201.png), [17](img/phase-3/17-problem-fs01-eventviewer-sysmon-operational-4201.png)). On WS01 the same feature worked immediately. | On the servers the Event Log service had been running since boot and had not loaded the new Sysmon channel; it only registers channels at start. | **One reboot** after enabling the feature. Afterwards the channel opens in Event Viewer on DC01 and FS01 ([18](img/phase-3/18-dc01-eventviewer-sysmon-operational-AFTER-reboot.png), [19](img/phase-3/19-fs01-eventviewer-sysmon-operational-AFTER-reboot.png)) and Wazuh shows Sysmon alerts from both ([20](img/phase-3/20-wazuh-threat-hunting-sysmon-fs01-dc01.png)). |
| B | Right after the sysmon-modular configuration was applied on DC01, **a flood of Sysmon event 2 ("file creation time changed")** appeared within minutes, all from `wbengine.exe` ([24](img/phase-3/24-problem-dc01-sysmon-event2-wbengine-timestomp-flood.png)). 2,253 were counted that day; the same filter showed 1,576 the next day, with the log far below its size limit ([46](img/phase-3/46-dc01-sysmon-operational-log-properties-12mb-of-64mb-overwrite-as-needed-30-10.png)) — the difference is **unexplained**, so the exact count is not used as evidence. The System State backup ran 9:00–9:32, 20.69 GB, *Successful* ([25](img/phase-3/25-dc01-wsb-system-state-backup-0900-0932.png)). DC01 (2 vCPU) was near 100 % CPU while it ran. | Windows Server Backup touches every file inside its VSS snapshot (`\\?\Volume{…}\Windows\WinSxS\…`). The upstream rule "an `.exe` whose creation time changes" (T1070.006, *Timestomp*) fired with `CreationUtcTime` equal to `PreviousCreationUtcTime`, i.e. nothing was actually altered. **How much of the CPU load came from Sysmon and the Wazuh agent was not measured**: Task Manager's graph starts only when opened, so the CPU before 9:29 is unknown. | `scripts/phase-3/sysmon/sysmonconfig-bayside-servers.xml` = upstream plus **one narrow exclusion** in `FileCreateTime onmatch="exclude"` (`Image` is `C:\Windows\system32\wbengine.exe` **and** `TargetFilename` begins with `\\?\Volume{`). Applied on FS01 (09:46:41) and DC01 (09:48:26); Sysmon event 16 records the configuration path and its SHA256 `519AAE19…3DC2` ([27](img/phase-3/27-dc01-sysmon-event16-tuned-config-hash.png)). WS01 keeps the upstream file (no Windows Server Backup there). **Verified on 30/10**: a System State backup started at 10:52 (scheduled 9:00; DC01 was powered on late) and ended *Successful* at 11:26, 20.70 GB ([47](img/phase-3/47-dc01-wsb-backup-details-successful-1052-1126-20gb-30-10.png)). The event 2 filter still shows the same 1,576 events and the newest is from 29/10 09:32:17, i.e. **no event 2 during the backup** ([45](img/phase-3/45-dc01-sysmon-event2-filter-newest-is-29-10-0932-none-today-AFTER.png), [48](img/phase-3/48-dc01-sysmon-event2-filter-after-backup-still-1576-newest-29-10-0932.png)), while the log grew to 12,142 events (7,244 when checked mid-backup), so Sysmon was logging ([43](img/phase-3/43-dc01-sysmon-operational-live-events-during-backup-AFTER-no-flood.png)) with the tuned hash still active ([44](img/phase-3/44-dc01-sysmon-event16-tuned-config-hash-still-active-30-10.png)). **Caveats:** about 4,900 other events were logged during the backup and their types were not reviewed. CPU was a single snapshot (about 69 % on DC01, Defender 37.8 % above `wbengine` 15.1 %, Sysmon 0 %; [41](img/phase-3/41-dc01-taskmanager-cpu-69pct-during-backup-AFTER-wbengine-exclusion.png), [42](img/phase-3/42-dc01-taskmanager-processes-defender-top-wbengine-second-AFTER.png)); it does not show where the near-100 % of 29/10 came from, so no like-for-like CPU comparison is claimed. |
| C | Hash check of the tuned configuration on FS01 showed an **older hash** than expected ([26](img/phase-3/26-fs01-tuned-config-hash-stale-vs-correct.png)). | The copy delivered to FS01 was an earlier version of the file: an update written over the same path did not replace the old file on the host side. | Re-delivered under a new file name and verified: both servers now show `519AAE19…3DC2`. The check caught a stale file *because* it was not skipped. |
| D | The test from the Suricata quick start and many Wazuh guides (`curl http://testmynids.org/uid/index.html`) raised **no alert**: the response was a parked *"This domain may be for sale"* page. | The domain no longer serves the test content (an earlier test domain, `testmyids.com`, had already stopped working — Wazuh documentation issue #4354). Nothing in the response matched the signature, so silence was the correct result. | Built an **in-lab test**: SIEM01 serves the `uid=0(root)…` text on a temporary port and LNX01 fetches it across the firewall → rule 2100498 fires ([30](img/phase-3/30-opnsense-ids-alerts-test-2100498-security-and-servers-PASS.png)). Lesson: a test that "shows nothing" must be checked before concluding the sensor is broken — or working. |

Smaller observations (no fix needed yet): the Wazuh installer wizard proposed 8 vCPU (set to 4 before first boot); Ubuntu 24.04 uses `systemd-timesyncd` by default and Ubuntu 26.04 chrony; OPNsense port aliases show no `Loaded#` column (expected, unlike problem 11 of Phase 1); a local account on WS01 needs the `.\LocalAdmin` form at the "Sign in to: BAYSIDE" screen; Wazuh's own SCA scan triggers Sysmon-based rules (92066, 92021) about the agent's directory.

### Known noise — tuning backlog (decide before the campaign; narrow rules only)

1. Wazuh SCA scan → rules 92066 / 92021 (SecEdit run from PowerShell in the agent directory).
2. `sdbinst.exe -m -bg` from PcaSvc → rule 92058.
3. Recurring 92052 / 92032 ("cmd started by abnormal process") on FS01 and DC01 around boot — origin not checked yet.
4. Sysmon `RuleName` tags on Defender and Azure Monitor Agent binaries (T1036, T1574.010) — collected, no Wazuh alert seen.
5. FW01 *rootcheck* alerts (rule 510, level 7) right after the agent enrolled — origin not reviewed.
6. Rule 92213 on PowerShell's `__PSScriptPolicyTest_*.ps1` — candidate: level 0 only when `image` is a PowerShell host (or `sdiagnhost.exe` / `ServerManager.exe`) **and** the file name matches that exact pattern in a `\AppData\Local\Temp\` path. Accepted risk, the same one the Sigma rule accepts: a malicious script could use that name on purpose.
7. Rule 92151 — candidate: exclude `C:\Windows\System32\ServerManager.exe` only.
8. Rule 92910 — candidate: exclude the per-user `OneDrive.exe` path as source with `explorer.exe` as target (path only — Sysmon event 10 carries no signature, so the exclusion is weaker than it looks).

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
| Problem B, AFTER: CPU during the backup (69 %) | [`41-dc01-taskmanager-cpu-69pct-during-backup-AFTER-wbengine-exclusion.png`](img/phase-3/41-dc01-taskmanager-cpu-69pct-during-backup-AFTER-wbengine-exclusion.png) | ✅ |
| Problem B, AFTER: processes (Defender top, `wbengine` second) | [`42-dc01-taskmanager-processes-defender-top-wbengine-second-AFTER.png`](img/phase-3/42-dc01-taskmanager-processes-defender-top-wbengine-second-AFTER.png) | ✅ |
| Problem B, AFTER: Sysmon logging live, no flood | [`43-dc01-sysmon-operational-live-events-during-backup-AFTER-no-flood.png`](img/phase-3/43-dc01-sysmon-operational-live-events-during-backup-AFTER-no-flood.png) | ✅ |
| Problem B, AFTER: tuned configuration still active (event 16) | [`44-dc01-sysmon-event16-tuned-config-hash-still-active-30-10.png`](img/phase-3/44-dc01-sysmon-event16-tuned-config-hash-still-active-30-10.png) | ✅ |
| Problem B, AFTER: newest event 2 is from the day before | [`45-dc01-sysmon-event2-filter-newest-is-29-10-0932-none-today-AFTER.png`](img/phase-3/45-dc01-sysmon-event2-filter-newest-is-29-10-0932-none-today-AFTER.png) | ✅ |
| Sysmon log: 12 MB of 64 MB, overwrite as needed | [`46-dc01-sysmon-operational-log-properties-12mb-of-64mb-overwrite-as-needed-30-10.png`](img/phase-3/46-dc01-sysmon-operational-log-properties-12mb-of-64mb-overwrite-as-needed-30-10.png) | ✅ |
| Problem B, AFTER: backup *Successful* 10:52–11:26 | [`47-dc01-wsb-backup-details-successful-1052-1126-20gb-30-10.png`](img/phase-3/47-dc01-wsb-backup-details-successful-1052-1126-20gb-30-10.png) | ✅ |
| Problem B, AFTER: filter after the backup, still no new event 2 | [`48-dc01-sysmon-event2-filter-after-backup-still-1576-newest-29-10-0932.png`](img/phase-3/48-dc01-sysmon-event2-filter-after-backup-still-1576-newest-29-10-0932.png) | ✅ |
| ET Open rulesets downloaded and enabled | [`28-opnsense-ids-et-open-rulesets-downloaded-enabled.png`](img/phase-3/28-opnsense-ids-et-open-rulesets-downloaded-enabled.png) | ✅ |
| Suricata settings: PCAP live (IDS), four internal VLANs | [`29-opnsense-ids-settings-pcap-live-ids-four-internal-vlans.png`](img/phase-3/29-opnsense-ids-settings-pcap-live-ids-four-internal-vlans.png) | ✅ |
| Test alerts in OPNsense (PASS) | [`30-opnsense-ids-alerts-test-2100498-security-and-servers-PASS.png`](img/phase-3/30-opnsense-ids-alerts-test-2100498-security-and-servers-PASS.png) | ✅ |
| Test page served by SIEM01 | [`30a-siem01-python-http-server-test-page-uid-root.png`](img/phase-3/30a-siem01-python-http-server-test-page-uid-root.png) | ✅ |
| Test page fetched by LNX01 | [`30b-lnx01-curl-test-page-from-siem01.png`](img/phase-3/30b-lnx01-curl-test-page-from-siem01.png) | ✅ |
| `os-wazuh-agent` install, agent 4.14.8 | [`31-opnsense-plugin-os-wazuh-agent-install-agent-4-14-8.png`](img/phase-3/31-opnsense-plugin-os-wazuh-agent-install-agent-4-14-8.png) | ✅ |
| Firewall agent settings (IDS events on, Active response off) | [`32-opnsense-wazuh-agent-settings-ids-events-active-response-off.png`](img/phase-3/32-opnsense-wazuh-agent-settings-ids-events-active-response-off.png) | ✅ |
| Five agents active, FW01 = 005 | [`33-wazuh-agents-five-active-fw01-005-agent-4-14-8.png`](img/phase-3/33-wazuh-agents-five-active-fw01-005-agent-4-14-8.png) | ✅ |
| Suricata alerts in Wazuh (PASS) | [`34-wazuh-threat-hunting-fw01-suricata-alerts-86601-PASS.png`](img/phase-3/34-wazuh-threat-hunting-fw01-suricata-alerts-86601-PASS.png) | ✅ |
| Same alerts in OPNsense for the second test | [`35-opnsense-ids-alerts-second-test-servers-only-matches-wazuh.png`](img/phase-3/35-opnsense-ids-alerts-second-test-servers-only-matches-wazuh.png) | ✅ |
| Triage: 92213 on DC01 is PowerShell's policy-test file (alert JSON) | [`36-wazuh-alert-92213-dc01-psscriptpolicytest.json`](evidence/phase-3/36-wazuh-alert-92213-dc01-psscriptpolicytest.json) | ✅ |
| Triage: all 92213 on FS01 are the same file | [`37-wazuh-92213-fs01-all-psscriptpolicytest-powershell-sdiagnhost.png`](img/phase-3/37-wazuh-92213-fs01-all-psscriptpolicytest-powershell-sdiagnhost.png) | ✅ |
| Triage: 92151 = Server Manager | [`38-wazuh-92151-dc01-servermanager-loads-system-management-automation.png`](img/phase-3/38-wazuh-92151-dc01-servermanager-loads-system-management-automation.png) | ✅ |
| Triage: OneDrive signature OK | [`39-ws01-onedrive-exe-signature-ok-microsoft-corporation.png`](img/phase-3/39-ws01-onedrive-exe-signature-ok-microsoft-corporation.png) | ✅ |
| Triage: all 92058 identical (`sdbinst -m -bg`, PcaSvc) | [`40-wazuh-92058-all-sdbinst-m-bg-pcasvc-hourly.png`](img/phase-3/40-wazuh-92058-all-sdbinst-m-bg-pcasvc-hourly.png) | ✅ |
