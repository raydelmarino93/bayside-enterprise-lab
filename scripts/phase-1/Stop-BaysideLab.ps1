<#
.SYNOPSIS
    Shuts the Bayside lab down in order, then (optionally) the Hyper-V host.

.DESCRIPTION
    Run it BY HAND instead of Start > Shut down (desktop shortcut, "Run as administrator").

    Why not a computer shutdown script: on 2026-10-21 the Group Policy shutdown script
    (host-shutdown-stop-lab-vms.ps1) started in time, but Hyper-V's Virtual Machine
    Management service began its own shutdown handling in parallel; after ~6 s it stopped
    accepting requests ("The Virtual Machine Management service is not running") and
    DC01/FW01 were left to the Automatic Stop Action again (write-up problem 35).
    Doing the ordered stop BEFORE asking Windows to shut down removes the race.

    Order: the attacker VM (KALI01; added in Phase 3.4), clients, security sensors
    (SO01, SIEM01; added in Phase 3), member servers,
    admin VM, the domain controller, the firewall last.
    Each VM gets a guest shutdown (Stop-VM without -TurnOff) and up to 5 minutes.
    A VM that doesn't stop in time is reported, never forced off; the host is then
    NOT shut down, so a hung DC is never cut by accident.
    No credentials, no network access: local Hyper-V cmdlets only.
#>
#Requires -RunAsAdministrator

$order    = 'KALI01', 'WS01', 'SO01', 'SIEM01', 'LNX01', 'FS01', 'WIN11-MASTER-TEMPLATE', 'DC01', 'FW01'
$timeout  = 300   # seconds per VM
$logFile  = 'C:\ProgramData\BaysideLab\lab-shutdown.log'

New-Item -ItemType Directory -Force -Path (Split-Path $logFile) | Out-Null
function Write-Log([string]$Message) {
    $line = "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $logFile -Value $line
    Write-Host $line
}

function Stop-LabVM([string]$Name) {
    $vm = Get-VM -Name $Name -ErrorAction SilentlyContinue
    if (-not $vm -or $vm.State -eq 'Off') { return $true }
    Write-Log "Stopping $Name (state: $($vm.State)) ..."
    $start = Get-Date
    $job = Stop-VM -Name $Name -Force -AsJob       # guest OS shutdown
    if (Wait-Job $job -Timeout $timeout) {
        $err = $job.ChildJobs[0].Error
        Remove-Job $job
        if ($err.Count -gt 0) { Write-Log "ERROR stopping ${Name}: $($err[0])"; return $false }
        $secs = [int]((Get-Date) - $start).TotalSeconds
        Write-Log "$Name is $((Get-VM -Name $Name).State) after $secs s"
        return ((Get-VM -Name $Name).State -eq 'Off')
    }
    Write-Log "TIMEOUT: $Name still $((Get-VM -Name $Name).State) after $timeout s - not forced off"
    return $false
}

Write-Log '--- Lab shutdown: stopping VMs in order ---'
$allOff = $true
foreach ($name in $order) { if (-not (Stop-LabVM $name)) { $allOff = $false } }

# Any other running VM (test VMs, nested Proxmox...) last
foreach ($other in (Get-VM | Where-Object State -ne 'Off' | Select-Object -ExpandProperty Name)) {
    if (-not (Stop-LabVM $other)) { $allOff = $false }
}

if ($allOff) {
    Write-Log '--- All VMs are Off ---'
    $answer = Read-Host 'All lab VMs are off. Shut down the host now? (Y/N)'
    if ($answer -match '^[Yy]') { Write-Log 'Host shutdown requested'; Stop-Computer -Force }
} else {
    Write-Log '--- NOT all VMs stopped: host left running. Check the VMs above. ---'
    Read-Host 'Some VMs did not stop. Press Enter to close'
}
