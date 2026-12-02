<#
.SYNOPSIS
  Writes nvdriver onto the Linux USB stick so it builds, loads, verifies,
  logs, and reboots automatically on the stick's next boot.

.DESCRIPTION
  Must run from an elevated (Administrator) PowerShell because
  `wsl --mount` needs elevation. Attaches the USB disk to WSL2, runs
  stage_usb_from_wsl.sh (mount root partition, copy repo to /opt/nvdriver,
  enable nvdriver-autorun.service), then detaches the disk. Nothing is
  formatted or repartitioned.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\linux-autorun\Write-NvdriverToUsb.ps1
#>
[CmdletBinding()]
param(
    [string]$FriendlyNameMatch = 'STORE N GO',
    [int]$DiskNumber = -1,
    [string]$Distro = 'Inkling2-Build-v011-preserved'
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this from an elevated (Administrator) PowerShell: wsl --mount requires it.'
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$logDir = Join-Path $repoRoot 'reports'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir ("usb-write-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
Start-Transcript -Path $logFile -Append | Out-Null

$mounted = $false
$physical = $null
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

    Write-Host ("Target: Disk {0} '{1}' {2:N1} GB" -f $disk.Number, $disk.FriendlyName, ($disk.Size / 1GB))
    $physical = "\\.\PHYSICALDRIVE$($disk.Number)"

    & wsl.exe --mount $physical --bare
    if ($LASTEXITCODE -ne 0) { throw "wsl --mount $physical --bare failed (exit $LASTEXITCODE)" }
    $mounted = $true

    $wslRepo = (& wsl.exe -d $Distro --exec wslpath -a ($repoRoot -replace '\\', '/')).Trim()
    $stage = "$wslRepo/tools/linux-autorun/stage_usb_from_wsl.sh"
    & wsl.exe -d $Distro -u root --exec bash $stage $disk.Size $wslRepo
    if ($LASTEXITCODE -ne 0) { throw "USB staging failed inside WSL (exit $LASTEXITCODE)" }

    Write-Host ''
    Write-Host 'Done. Boot the USB Linux: nvdriver will build, load, verify, log and reboot automatically.'
    Write-Host 'Logs on the stick: /opt/nvdriver/reports/linux-usb-autorun-latest.log and /var/log/nvdriver-autorun/latest.log'
}
finally {
    if ($mounted) {
        & wsl.exe --unmount $physical
        if ($LASTEXITCODE -ne 0) { Write-Warning "wsl --unmount $physical failed; run it manually before removing the stick." }
    }
    Stop-Transcript | Out-Null
    Write-Host "Write log: $logFile"
}
