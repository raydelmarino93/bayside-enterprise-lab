# Microsoft Sentinel analytics rules (Phase 4 step 3, Phase 3.5)

The nine scheduled analytics rules that ran in the lab's Microsoft Sentinel workspace, exported on 2026-11-16 just before the workspace was deleted at the end of the Azure trial ([Phase 4](../../../projects/04-hybrid-cloud.md)). They are kept here as **detection-as-code**: the cloud sensor is gone, but the logic, schedule and MITRE ATT&CK mapping of every rule can still be read, reviewed and re-imported.

- `bayside-sentinel-analytics-rules.json` — the export exactly as Sentinel produced it: one Azure Resource Manager (ARM) template with all nine rules. It contains no subscription, tenant or workspace IDs; the workspace is a template parameter.
- `kql/` — the query of each rule as a plain `.kql` file with a short header (severity, ATT&CK, schedule), generated from the JSON so it can be read on GitHub without opening the template.

The Wazuh rules that cover the same techniques on the endpoint side are in [`../../phase-3/wazuh/`](../../phase-3/wazuh/README.md); the campaign results and the re-runs that proved each rule are in [Phase 3, sections 4.9–4.10](../../../projects/03-detection-and-response.md).

## The rules

| Rule (`Bayside - …`) | Severity | ATT&CK | Data (table · collection rule) | Runs every / looks back | Fires when |
|---|---|---|---|---|---|
| [SSH brute force on LNX01](kql/ssh-brute-force-on-lnx01.kql) | Low | T1110 | `Syslog` · `dcr-bayside-syslog` | 5 min / 1 h | More than 5 `Failed password for invalid user` lines from one IP in a 4-hour bin (lab-tuned copy of a Microsoft template) |
| [Excessive Windows logon failures on FS01](kql/excessive-windows-logon-failures-on-fs01.kql) | Low | T1110 | `SecurityEvent` 4625 · `dcr-bayside-winsec` | 5 min / 1 d | An account has 5+ failed logons in the last hour and at least a third of its failures of the previous 23 hours (lab-tuned copy of template *Excessive Windows Logon Failures* v2.0.3) |
| [Defender malware detection on FS01](kql/defender-malware-detection-on-fs01.kql) | High | — (see notes) | `Event`, Defender Operational 1006/1015/1116/1118/1119 · `dcr-bayside-defender` | 5 min / 5 min | Microsoft Defender Antivirus detects malware or a suspicious item, or fails to act on it |
| [Registry credential hive dump](kql/registry-credential-hive-dump.kql) | High | T1003.002 | `Event`, Sysmon 1 · `dcr-bayside-sysmon` | 5 min / 5 min | `reg save` / `reg export` of the SAM, SYSTEM or SECURITY hive |
| [Password spraying against Windows](kql/password-spraying-against-windows.kql) | Medium | T1110.003 | `SecurityEvent` 4625 · `dcr-bayside-winsec` | 5 min / 1 h | One source IP fails logons against 5 or more different accounts |
| [Privileged NTLM network logon from workstation](kql/privileged-ntlm-network-logon-from-workstation.kql) | High | T1021.002 | `SecurityEvent` 4624 + 4672 · `dcr-bayside-winsec` | 5 min / 5 min | A network logon (type 3) with NTLM from the Users VLAN (`10.10.20.0/24`) whose session also received special privileges (4672) |
| [Kerberos ticket for honeypot SPN](kql/kerberos-ticket-for-honeypot-spn.kql) | High | T1558.003 | `SecurityEvent` 4769 · `dcr-bayside-dc-kerberos` | 5 min / 5 min | Any Kerberos service ticket for the decoy account `svc-sqlreport` |
| [Defender tampering via PowerShell](kql/defender-tampering-via-powershell.kql) | High | T1562.001 | `Event`, PowerShell 4104 · `dcr-bayside-powershell` | 5 min / 5 min | A PowerShell script block runs `Set-`/`Add-MpPreference` with a `-Disable…` or `-Exclusion…` parameter (also when Tamper Protection blocks it) |
| [Archive created with makecab](kql/archive-created-with-makecab.kql) | Medium | T1560.001 | `Event`, Sysmon 11 · `dcr-bayside-sysmon` | 5 min / 5 min | `makecab.exe` creates a file |

All nine create an incident, one alert per query result. The data collection rules (DCRs) above sent the events from the Azure Arc-enabled servers (FS01, DC01, LNX01) to the workspace through the Azure Monitor Agent.

## Notes (kept as exported, not edited afterwards)

- **Defender malware detection has no ATT&CK mapping.** It forwards an antivirus verdict, so the technique depends on what Defender found. Its name says *on FS01*, but the query has no host filter: it covers every machine in `dcr-bayside-defender` (DC01 was added in Phase 3.5).
- **The SSH rule's description is the template's original text** (15 attempts in a 4-hour block over 24 hours); the lab copy uses a threshold of 5 and a 1-hour look-back.
- **Most rules run every 5 minutes over the last 5 minutes.** With Sentinel's ingestion delay an incident appeared about 10 minutes after the event in the re-runs (Phase 3, problem N).
- Field values are extracted from `RenderedDescription` or `EventData` with regular expressions because the `Event` table keeps Sysmon, Defender and PowerShell events as text (Phase 3, problems K and M).

## Re-import (not re-tested after the export)

Microsoft Sentinel (Defender portal) → *Configuration → Analytics → Import* → select `bayside-sentinel-analytics-rules.json`. The rules are created in the workspace that is open; up to 50 rules per file. The tables and DCRs listed above must exist for the queries to return data.
