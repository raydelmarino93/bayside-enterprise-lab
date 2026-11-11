# Wazuh tuning rules (Phase 3.4 preparation)

`bayside_tuning.xml` holds five narrow child rules for false positives: four triaged in [Phase 3, section 4.6](../../../projects/03-detection-and-response.md) and one (100204) found while reviewing the noise of the campaign preparation. They were added before the Atomic Red Team campaign so that real attack activity is not buried under level-9/12/15 noise.

| Custom rule | Parent rule (level) | Downgraded to level 3 only when ALL of these match |
|---|---|---|
| 100200 | 92213 *Executable file dropped in folder commonly used by malware* (15) | Creator is `powershell.exe` / `powershell_ise.exe` / `sdiagnhost.exe` / `ServerManager.exe` in `C:\Windows\System32` **and** the file is `…\AppData\Local\Temp\[<session ID>\]__PSScriptPolicyTest_<8>.<3>.ps1` (PowerShell's AppLocker policy test at every start) |
| 100201 | 92151 *PowerShell automation library loaded* (12) | Loader is exactly `C:\Windows\System32\ServerManager.exe` |
| 100202 | 92910 *Explorer process was accessed…* (12) | Source is the per-user `…\AppData\Local\Microsoft\OneDrive\OneDrive.exe` **and** target is `C:\Windows\explorer.exe` (path only: Sysmon event 10 has no signature field) |
| 100203 | 92058 *Application Compatibility Database launched* (12) | `C:\Windows\System32\sdbinst.exe -m -bg` started by `svchost.exe -k LocalSystemNetworkRestricted -p -s PcaSvc` (hourly maintenance) |
| 100204 | 92205 *PowerShell process created an executable file in Windows root folder* (9) | Creator is `powershell.exe` in `C:\Windows\System32` or `C:\Windows\SysWOW64` (32-bit) **and** the file is exactly `C:\Windows\SystemTemp\__PSScriptPolicyTest_<8>.<3>.ps1` (the same policy test, run by PowerShell as SYSTEM at agent start / boot on every Windows VM) |

## Design choices
- **Downgraded, not silenced.** Level 3 keeps the event in the alerts index (searchable as "Bayside tuning"), so every suppression can be audited and tested. Level 0 would leave no trace.
- **Narrow by design.** Every field must match; anything else still raises the original rule (for example a different `.ps1` in Temp, or `sdbinst` with an `.sdb` argument).
- **Per-session temp folders:** on Windows Server, a Remote Desktop (or Hyper-V enhanced) session gets its own `Temp\<session ID>\` folder, so the first version of rule 100200 (Temp root only) did not match on FS01 — found by the live test on 2026-11-04 and fixed with an optional numeric subfolder.
- **Same file, different rule chain:** when PowerShell runs as SYSTEM, the policy-test file lands in `C:\Windows\SystemTemp\`. That path matches rule 92203 (*Executable file created by powershell*, level 6) and its child 92205 (level 9, because `SystemTemp` contains `system`), not 92213 — so 100200 can never see it and a separate child rule (100204) is needed. Found on 2026-11-05 by counting the top rules per agent after a cold boot.
- **Accepted risk:** a malicious script could reuse the `__PSScriptPolicyTest_` name from a PowerShell host — the same trade-off the public Sigma rule for this file makes.
- Field names and backslash escaping follow the upstream Wazuh v4.14.9 rules (`0800`, `0820`, `0830`, `0945-sysmon_id_*.xml`); Windows event-channel values carry doubled backslashes, hence `\\\\` in the patterns.

## Install (Wazuh dashboard)
*Server management → Rules → Add new rules file* → name `bayside_tuning.xml` → paste the file → *Save* → restart the manager when prompted.
