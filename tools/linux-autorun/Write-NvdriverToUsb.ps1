<#
.SYNOPSIS
  Writes nvdriver onto the Linux USB stick via usbipd-win + WSL2 so it builds,
  loads, verifies, logs, and reboots automatically on the stick's next boot.

.DESCRIPTION
  Uses usbipd-win (because `wsl --mount` does not support removable USB flash
  drives, error 0x8007000f). Must run from an elevated (Administrator)
  PowerShell for `usbipd bind`. Attaches the USB stick to WSL2, runs
  stage_usb_from_wsl.sh (mount Linux root, copy repo to /opt/nvdriver, enable
  nvdriver-autorun.service, sync & unmount), then detaches and unbinds the USB
  stick cleanly. Nothing is formatted or repartitioned.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\linux-autorun\Write-NvdriverToUsb.ps1
#>
[CmdletBinding()]
param(
    [string]$FriendlyNameMatch = 'STORE N GO',
    [string]$VidPid = '18a5:0243',
    [string]$BusId = '',
    [int]$DiskNumber = -1,
    [string]$Distro = 'Inkling2-Build-v011-preserved'
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this from an elevated (Administrator) PowerShell: usbipd bind requires it.'
}

if (-not (Get-Command usbipd -ErrorAction SilentlyContinue)) {
    throw 'usbipd-win is not installed or not in PATH.'
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$logDir = Join-Path $repoRoot 'reports'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir ("usb-write-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
Start-Transcript -Path $logFile -Append | Out-Null

$boundHere = $false
$attached = $false
try {
    if ($DiskNumber -ge 0) {
        $disk = Get-Disk -Number $DiskNumber
    } else {
        $disks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.FriendlyName -like "*$FriendlyNameMatch*" })
        if ($disks.Count -ne 1) {
            throw "Expected exactly 1 USB disk matching '$FriendlyNameMatch', found $($disks.Count). Pass -DiskNumber explicitly."
        }
        $disk = $disks[0]
    }
    if ($disk.BusType -ne 'USB') { throw "Disk $($disk.Number) is not a USB disk (BusType=$($disk.BusType)); refusing." }
    if ($disk.IsBoot -or $disk.IsSystem) { throw "Disk $($disk.Number) is a Windows boot/system disk; refusing." }
    $diskBytes = [int64]$disk.Size

    if (-not $BusId) {
        $listLines = & usbipd list
        $matches = @($listLines | Where-Object { $_ -match "^\s*(\d+-\d+)\s+$([regex]::Escape($VidPid))\s+" })
        if ($matches.Count -ne 1) {
            throw "Expected exactly 1 usbipd device with VID:PID $VidPid, found $($matches.Count). Pass -BusId explicitly."
        }
        $null = $matches[0] -match '^\s*(\d+-\d+)\s+'
        $BusId = $Matches[1]
    }

    Write-Host ("Target: Disk {0} '{1}' ({2:N1} GB, {3} bytes), usbipd BUSID {4}" -f $disk.Number, $disk.FriendlyName, ($diskBytes / 1GB), $diskBytes, $BusId)

    # Ensure WSL distro is running before usbipd attach.
    & wsl.exe -d $Distro -u root --exec true
    if ($LASTEXITCODE -ne 0) { throw "Failed to start WSL distro $Distro (exit $LASTEXITCODE)" }

    $stateLine = (& usbipd list | Where-Object { $_ -match "^\s*$([regex]::Escape($BusId))\s+" } | Select-Object -First 1)
    if ($stateLine -match 'Not shared') {
        & usbipd bind --busid $BusId
        if ($LASTEXITCODE -ne 0) { throw "usbipd bind --busid $BusId failed (exit $LASTEXITCODE)" }
        $boundHere = $true
    }

    & usbipd attach --wsl $Distro --busid $BusId
    if ($LASTEXITCODE -ne 0) { throw "usbipd attach --wsl $Distro --busid $BusId failed (exit $LASTEXITCODE)" }
    $attached = $true

    $wslRepo = (& wsl.exe -d $Distro --exec wslpath -a ($repoRoot -replace '\\', '/')).Trim()
    $stage = "$wslRepo/tools/linux-autorun/stage_usb_from_wsl.sh"
    & wsl.exe -d $Distro -u root --exec bash $stage $diskBytes $wslRepo
    if ($LASTEXITCODE -ne 0) { throw "USB staging failed inside WSL (exit $LASTEXITCODE)" }

    Write-Host ''
    Write-Host 'Done! Boot the USB Linux: nvdriver will build, load (P2P + ReBAR + 3D SLI), verify, log, and reboot automatically.'
    Write-Host 'Logs on the stick: /opt/nvdriver/reports/linux-usb-autorun-latest.log and /var/log/nvdriver-autorun/latest.log'
}
finally {
    if ($attached) {
        & usbipd detach --busid $BusId
        if ($LASTEXITCODE -ne 0) { Write-Warning "usbipd detach --busid $BusId failed; run it manually before removing the stick." }
        Start-Sleep -Seconds 2
    }
    if ($boundHere) {
        & usbipd unbind --busid $BusId 2>$null
        if ($LASTEXITCODE -ne 0) { Write-Host "Note: usbipd unbind skipped (device re-enumerating)." }
    }
    Stop-Transcript | Out-Null
    Write-Host "Write log: $logFile"
}
