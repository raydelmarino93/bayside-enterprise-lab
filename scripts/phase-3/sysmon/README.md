# Sysmon configuration (Phase 3)

Sysmon is the **built-in Windows feature** (Windows 11 / Windows Server 2025), not the Sysinternals download.
Its schema is `4.91`, the same schema as the sysmon-modular configs generated for Sysmon 15.21.

| File | Used on | Source |
|---|---|---|
| upstream `sysmonconfig.xml` (not stored here) | WS01 | [sysmon-modular](https://github.com/olafhartong/sysmon-modular) latest release, *Balanced* profile, commit `a45dedb`, SHA256 `64BEC37BA849C5F2934A55D2A29E7DDFAE46A30D56F7F2908D1F8A454898797E` (matches the release `SHA256SUMS`) |
| `sysmonconfig-bayside-servers.xml` | FS01, DC01 | Same file + one Bayside exclusion (below). SHA256 `519AAE19D93CBCEA025294FE79B370428733A0DEAD355C918DB2AFBC74943DC2` |

## Bayside change (2026-10-29)

Added to the `FileCreateTime onmatch="exclude"` group:

```xml
<Rule groupRelation="and">
  <Image condition="is">C:\Windows\system32\wbengine.exe</Image>
  <TargetFilename condition="begin with">\\?\Volume{</TargetFilename>
</Rule>
```

**Why:** during DC01's daily System State backup, Windows Server Backup (`wbengine.exe`) touches every file inside its VSS snapshot.
The upstream rule "any `.exe` whose creation time changes" (T1070.006 Timestomp) then fired for thousands of files with
unchanged timestamps (2,000+ events in a few minutes). DC01 (2 vCPU) was near 100 % CPU during the backup; how much of that
Sysmon and the Wazuh agent added on top of the backup itself was not measured (the next backup with the exclusion is the comparison).
The exclusion is deliberately narrow: only that exact binary, and only for snapshot paths.

## Apply / update

```powershell
Get-FileHash C:\Sysmon\sysmonconfig-bayside-servers.xml   # compare with the hash above
sysmon -c C:\Sysmon\sysmonconfig-bayside-servers.xml        # takes effect immediately, no reboot
```

`sysmon -c --` resets to the default configuration.

sysmon-modular is distributed under the license in `LICENSE-sysmon-modular.md`.
