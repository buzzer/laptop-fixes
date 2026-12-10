# Restores the original values saved by apply.ps1 (C:\ProgramData\NbookHxPower\state.json).
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                 # everything that was recorded
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -Measures NoModernStandby
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveState    # also delete the state folder
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('NoModernStandby', 'DisplayTimeout', 'HibernateIdle', 'EnergySaver', 'UsbWake')]
    [string[]]$Measures = @('NoModernStandby', 'DisplayTimeout', 'HibernateIdle', 'EnergySaver', 'UsbWake'),
    [switch]$RemoveState
)
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Bitte als Administrator ausfuehren.' }

$stateDir = 'C:\ProgramData\NbookHxPower'
$stateFile = Join-Path $stateDir 'state.json'
if (-not (Test-Path $stateFile)) { throw "Keine Ausgangswerte gefunden ($stateFile). apply.ps1 wurde hier nicht ausgefuehrt." }
$s = Get-Content $stateFile -Raw | ConvertFrom-Json
function Has([string]$n) { $null -ne $s.PSObject.Properties[$n] }
function Say([string]$m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
$pending = @()   # measure ids changed in this run that need a reboot
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')
function Set-PowerValue([string]$sub, [string]$setting, [long]$ac, [long]$dc) {
    & powercfg /setacvalueindex SCHEME_CURRENT $sub $setting $ac
    & powercfg /setdcvalueindex SCHEME_CURRENT $sub $setting $dc
    & powercfg /setactive SCHEME_CURRENT
}

foreach ($m in $Measures) {
    switch ($m) {
        'NoModernStandby' {
            if (Has 'PlatformAoAcOverride') {
                $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
                $v = $s.PlatformAoAcOverride
                if ($null -eq $v) {
                    if ($PSCmdlet.ShouldProcess($k, 'PlatformAoAcOverride entfernen')) {
                        Remove-ItemProperty -Path $k -Name PlatformAoAcOverride -ErrorAction SilentlyContinue
                        Say 'PlatformAoAcOverride entfernt, Modern Standby wieder aktiv (nach Neustart).'; $pending += 'NoModernStandby'
                    }
                } elseif ($PSCmdlet.ShouldProcess($k, "PlatformAoAcOverride -> $v")) {
                    New-ItemProperty -Path $k -Name PlatformAoAcOverride -PropertyType DWord -Value ([int]$v) -Force | Out-Null
                    Say "PlatformAoAcOverride -> $v (nach Neustart)."; $pending += 'NoModernStandby'
                }
            }
        }
        'DisplayTimeout' {
            if ((Has 'VideoIdle') -and $s.VideoIdle) {
                if ($PSCmdlet.ShouldProcess('VIDEOIDLE', "Netz=$($s.VideoIdle.ac) Akku=$($s.VideoIdle.dc)")) { Set-PowerValue 'SUB_VIDEO' 'VIDEOIDLE' $s.VideoIdle.ac $s.VideoIdle.dc; Say 'Bildschirm-Zeitlimit zurueckgesetzt.' }
            }
        }
        'HibernateIdle' {
            if ((Has 'HibernateIdle') -and $s.HibernateIdle) {
                if ($PSCmdlet.ShouldProcess('HIBERNATEIDLE', "Netz=$($s.HibernateIdle.ac) Akku=$($s.HibernateIdle.dc)")) { Set-PowerValue 'SUB_SLEEP' 'HIBERNATEIDLE' $s.HibernateIdle.ac $s.HibernateIdle.dc; Say 'Ruhezustand-Zeitlimit zurueckgesetzt.' }
            }
        }
        'EnergySaver' {
            if ((Has 'EnergySaver') -and $s.EnergySaver) {
                if ($PSCmdlet.ShouldProcess('ESBATTTHRESHOLD', "Netz=$($s.EnergySaver.ac) Akku=$($s.EnergySaver.dc)")) { Set-PowerValue 'SUB_ENERGYSAVER' 'ESBATTTHRESHOLD' $s.EnergySaver.ac $s.EnergySaver.dc; Say "Energiesparmodus ab Akkustand zurueckgesetzt ($($s.EnergySaver.dc) %)." }
            }
        }
        'UsbWake' {
            if ((Has 'UsbWake') -and $s.UsbWake) {
                $all = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceWakeEnable)
                foreach ($p in $s.UsbWake.PSObject.Properties) {
                    if (-not $p.Value) { continue }   # could not wake before either
                    $d = $all | Where-Object { ($_.InstanceName -replace '_\d+$', '') -eq $p.Name } | Select-Object -First 1
                    if (-not $d) { Say "Nicht angeschlossen, bleibt ohne Wecken: $($p.Name) (angesteckt erneut ausschalten)." }
                    elseif ($PSCmdlet.ShouldProcess($p.Name, 'Wecken einschalten')) {
                        Set-CimInstance -InputObject $d -Property @{ Enable = $true }
                        Say "Darf wieder wecken: $($p.Name)"
                    }
                }
            }
        }
    }
}
# Remember changes that only take effect after a reboot (read by status.ps1 -AsJson).
if ($pending -and -not $WhatIfPreference -and -not $RemoveState) {
    $raw = Get-Content $stateFile -Raw | ConvertFrom-Json
    $map = @{}; if ($raw.PendingReboot) { $raw.PendingReboot.PSObject.Properties | ForEach-Object { $map[$_.Name] = $_.Value } }
    foreach ($id in $pending) { $map[$id] = $bootId }
    $raw | Add-Member -NotePropertyName PendingReboot -NotePropertyValue $map -Force
    $raw | ConvertTo-Json -Depth 6 | Set-Content -Path $stateFile -Encoding UTF8
}
if ($RemoveState -and $PSCmdlet.ShouldProcess($stateDir, 'Remove')) { Remove-Item -Recurse -Force $stateDir; Say "$stateDir geloescht." }
Say 'Fertig. Modern Standby kommt erst nach einem Neustart zurueck.'
