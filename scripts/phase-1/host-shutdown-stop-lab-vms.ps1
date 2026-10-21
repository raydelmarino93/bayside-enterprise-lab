<#
.SYNOPSIS
    Ordered shutdown of the Bayside lab VMs before the Hyper-V host powers off.

.DESCRIPTION
    Runs on the Hyper-V host (Windows Server 2025) as a computer SHUTDOWN script
    (Local Group Policy: Computer Configuration > Windows Settings > Scripts > Shutdown > PowerShell Scripts).

    Why: the VMs' Automatic Stop Action ("Shut down the guest OS") is not enough on its own.
    On 2026-10-20 at 22:03:59 the host logged Hyper-V-VMMS 14100 ("Shut down physical computer.
    Stopping/saving all virtual machines...") and DC01 was cut off 16 s later, mid-shutdown
    (DC01 events 41 / 6008). A domain controller needs more time than that to close AD DS, DNS and DHCP.

    Order: clients first, then member servers, then the domain controller, and the firewall last
    (the others may still need the network while they shut down).
    Stop-VM without -TurnOff asks the guest OS to shut down and waits until the VM is Off.
    Group Policy caps a shutdown script at 10 minutes by default, so a hung guest can't block the host forever.

    No credentials, no network access: only local Hyper-V cmdlets.
#>

$order   = 'WS01', 'FS01', 'LNX01', 'WIN11-MASTER-TEMPLATE', 'DC01', 'FW01'
$logFile = 'C:\ProgramData\BaysideLab\host-shutdown.log'

New-Item -ItemType Directory -Force -Path (Split-Path $logFile) | Out-Null
function Write-Log([string]$Message) {
    "{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message | Add-Content -Path $logFile
}

Write-Log '--- Host shutdown: stopping lab VMs in order ---'

foreach ($name in $order) {
    $vm = Get-VM -Name $name -ErrorAction SilentlyContinue
    if (-not $vm -or $vm.State -ne 'Running') { continue }

    $start = Get-Date
    Write-Log "Stopping $name ..."
    try {
        Stop-VM -Name $name -Force -ErrorAction Stop      # guest OS shutdown, waits until Off
        $secs = [int]((Get-Date) - $start).TotalSeconds
        Write-Log "$name is $((Get-VM -Name $name).State) after $secs s"
    }
    catch {
        Write-Log "ERROR stopping ${name}: $($_.Exception.Message)"
    }
}

# Any other VM still running (e.g. nested Proxmox, test VMs) is stopped last.
Get-VM | Where-Object State -eq 'Running' | ForEach-Object {
    Write-Log "Stopping $($_.Name) (not in the ordered list) ..."
    try   { Stop-VM -VM $_ -Force -ErrorAction Stop; Write-Log "$($_.Name) is Off" }
    catch { Write-Log "ERROR stopping $($_.Name): $($_.Exception.Message)" }
}

Write-Log '--- Done ---'
