# Wazuh custom rules (Phase 3.4 tuning, Phase 3.5 detections)

Two files, two jobs: `bayside_tuning.xml` **lowers** known false positives; `bayside_detections.xml` **raises** attacks the default ruleset missed in the Phase 3.4 campaign. Both are loaded from the Wazuh dashboard and kept here as the source of truth.

## Tuning rules — `bayside_tuning.xml` (Phase 3.4 preparation)

`bayside_tuning.xml` holds five narrow child rules for false positives: four triaged in [Phase 3, section 4.6](../../../projects/03-detection-and-response.md) and one (100204) found while reviewing the noise of the campaign preparation. They were added before the Atomic Red Team campaign so that real attack activity is not buried under level-9/12/15 noise.

| Custom rule | Parent rule (level) | Downgraded to level 3 only when ALL of these match |
|---|---|---|
| 100200 | 92213 *Executable file dropped in folder commonly used by malware* (15) | Creator is `powershell.exe` / `powershell_ise.exe` / `sdiagnhost.exe` / `ServerManager.exe` in `C:\Windows\System32` **and** the file is `…\AppData\Local\Temp\[<session ID>\]__PSScriptPolicyTest_<8>.<3>.ps1` (PowerShell's AppLocker policy test at every start) |
| 100201 | 92151 *PowerShell automation library loaded* (12) | Loader is exactly `C:\Windows\System32\ServerManager.exe` |
| 100202 | 92910 *Explorer process was accessed…* (12) | Source is the per-user `…\AppData\Local\Microsoft\OneDrive\OneDrive.exe` **and** target is `C:\Windows\explorer.exe` (path only: Sysmon event 10 has no signature field) |
| 100203 | 92058 *Application Compatibility Database launched* (12) | `C:\Windows\System32\sdbinst.exe -m -bg` started by `svchost.exe -k LocalSystemNetworkRestricted -p -s PcaSvc` (hourly maintenance) |
| 100204 | 92205 *PowerShell process created an executable file in Windows root folder* (9) | Creator is `powershell.exe` in `C:\Windows\System32` or `C:\Windows\SysWOW64` (32-bit) **and** the file is exactly `C:\Windows\SystemTemp\__PSScriptPolicyTest_<8>.<3>.ps1` (the same policy test, run by PowerShell as SYSTEM at agent start / boot on every Windows VM) |

### Design choices
- **Downgraded, not silenced.** Level 3 keeps the event in the alerts index (searchable as "Bayside tuning"), so every suppression can be audited and tested. Level 0 would leave no trace.
- **Narrow by design.** Every field must match; anything else still raises the original rule (for example a different `.ps1` in Temp, or `sdbinst` with an `.sdb` argument).
- **Per-session temp folders:** on Windows Server, a Remote Desktop (or Hyper-V enhanced) session gets its own `Temp\<session ID>\` folder, so the first version of rule 100200 (Temp root only) did not match on FS01 — found by the live test on 2026-11-04 and fixed with an optional numeric subfolder.
- **Same file, different rule chain:** when PowerShell runs as SYSTEM, the policy-test file lands in `C:\Windows\SystemTemp\`. That path matches rule 92203 (*Executable file created by powershell*, level 6) and its child 92205 (level 9, because `SystemTemp` contains `system`), not 92213 — so 100200 can never see it and a separate child rule (100204) is needed. Found on 2026-11-05 by counting the top rules per agent after a cold boot.
- **Accepted risk:** a malicious script could reuse the `__PSScriptPolicyTest_` name from a PowerShell host — the same trade-off the public Sigma rule for this file makes.
- Field names and backslash escaping follow the upstream Wazuh v4.14.9 rules (`0800`, `0820`, `0830`, `0945-sysmon_id_*.xml`); Windows event-channel values carry doubled backslashes, hence `\\\\` in the patterns.

### Install (Wazuh dashboard)
*Server management → Rules → Add new rules file* → name `bayside_tuning.xml` → paste the file → *Save* → restart the manager when prompted.

## Detection rules — `bayside_detections.xml` (Phase 3.5)

Written to close the gaps found by the attack campaign ([Phase 3, sections 4.9–4.10](../../../projects/03-detection-and-response.md)). Each rule was proven by re-running the same campaign technique, and checked with a **negative control** (normal activity must not fire it). IDs 100300–100399; 100300–100309 are reserved (password spraying is already covered by built-in rule 60204).

| Rule | Level | Fires when | Campaign technique |
|---|---|---|---|
| 100310 | 8 | Child of 92657: NTLM network logon (type 3) to FS01 or DC01 from the Users VLAN (`10.10.20.0/24`) | Lateral movement over SMB (T1021.002) |
| 100311 | 12 | Child of 100310: the account name starts with `adm.` (the lab's privileged-account convention) | Lateral movement with admin credentials |
| 100320 | 3 | A user account (not a computer account, not `krbtgt`) requests a Kerberos service ticket (event 4769) — **visibility only** | Kerberoasting (T1558.003) |
| 100323 | 12 | Any service ticket for the decoy account `svc-sqlreport` (honeypot SPN that no application uses) | Kerberoasting / SPN reconnaissance |
| 100324 | 5 | Child of 100320: the ticket uses RC4 (`0x17`), the type cracking tools request | Kerberoasting with RC4 |
| 100321 | 10 | 3 or more RC4 tickets (100324) for the same account within 120 s | Kerberoasting with RC4 |

### Design choices
- **Why 4769 needed its own base rule:** built-in 60106 covers event 4769, but its child 92651 is **level 0** for any remote IPv4 address, so tickets requested from another machine never raised an alert. Rule 100320 has both 60106 and 92651 as parents, so it applies whichever branch the event takes.
- **Why a honeypot instead of a volume threshold:** the first version counted tickets for different services from one account in two minutes and fired on an ordinary user logon — a Windows logon requests five to seven service tickets in under a second, as many as the attack. Also, `different_field` only requires each earlier event to differ from the **current** one, not from each other (Wazuh v4.14.9 source, `Search_LastSids`), and `frequency="N"` means N events in total. The decoy account turns any ticket for it into a single, high-confidence event. The account has a long random password, so a stolen ticket for it cannot be cracked; it stays in AD as a permanent control.
- **Lateral-movement limits:** 100310 also fires when an ordinary user authenticates and is then refused by the share's permissions (the refusal itself needs object-access auditing, event 5140). 100311 depends on the `adm.` naming convention; admin tiering is the real fix.
- Field names checked against upstream Wazuh v4.14.9 (`0580-win-security_rules.xml`, `0840-win_event_channel.xml`) and against real 4769 events from the lab.

### Install (Wazuh dashboard)
*Server management → Rules → Add new rules file* → name `bayside_detections.xml` → paste the file → *Save* → *Server management → Status → Restart manager*.
