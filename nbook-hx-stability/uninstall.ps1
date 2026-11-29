# Restores the original values saved by apply.ps1 (C:\ProgramData\NbookHxStability\state.json).
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1                 # everything that was recorded
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -Measures NvmeApst
#   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1 -RemoveState    # also delete the state folder
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('CrashDump', 'AmdUpdateTasks', 'GpioDriver', 'SlateIndicator', 'NvmeApst', 'Inpoutx64',
                 'RodeConnect', 'TdrDelay', 'NoIdleSleep')]
    [string[]]$Measures = @('CrashDump', 'AmdUpdateTasks', 'GpioDriver', 'SlateIndicator', 'NvmeApst', 'Inpoutx64',
                            'RodeConnect', 'TdrDelay', 'NoIdleSleep'),
    [switch]$RemoveState
)
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Bitte als Administrator ausfuehren.' }

$stateDir = 'C:\ProgramData\NbookHxStability'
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
        'CrashDump' {
            if (Has 'CrashDumpEnabled') {
                $v = [int]$s.CrashDumpEnabled
                if ($PSCmdlet.ShouldProcess('CrashDumpEnabled', "-> $v")) { Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' -Name CrashDumpEnabled -Value $v -Type DWord; Say "CrashDumpEnabled -> $v"; $pending += 'CrashDump' }
            }
        }
        'AmdUpdateTasks' {
            if (Has 'AmdUpdateTasks') {
                foreach ($p in $s.AmdUpdateTasks.PSObject.Properties) {
                    if ($p.Value -ne 'Disabled' -and (Get-ScheduledTask -TaskName $p.Name -ErrorAction SilentlyContinue)) {
                        if ($PSCmdlet.ShouldProcess($p.Name, 'Enable-ScheduledTask')) { Enable-ScheduledTask -TaskName $p.Name | Out-Null; Say "Aufgabe '$($p.Name)' aktiviert." }
                    }
                }
            }
        }
        'GpioDriver' {
            if (Has 'GpioRemoved') {
                foreach ($d in @($s.GpioRemoved)) {
                    if ($d -and (Test-Path $d.Inf) -and $PSCmdlet.ShouldProcess($d.Inf, 'pnputil /add-driver /install')) {
                        & pnputil /add-driver $d.Inf /install | Out-Null; Say "amdgpio2 $($d.Version) wieder installiert (Neustart noetig)."; $pending += 'GpioDriver'
                    }
                }
            }
        }
        'SlateIndicator' {
            if ((Has 'SlateIndicator') -and -not $s.SlateIndicator.WasDisabled) {
                if ($PSCmdlet.ShouldProcess($s.SlateIndicator.InstanceId, 'pnputil /enable-device')) { & pnputil /enable-device $s.SlateIndicator.InstanceId | Out-Null; Say 'Slate-Indikator aktiviert (Neustart noetig).'; $pending += 'SlateIndicator' }
            }
        }
        'NvmeApst' {
            if (Has 'NvmeApst') {
                foreach ($p in $s.NvmeApst.PSObject.Properties) {
                    if ($PSCmdlet.ShouldProcess($p.Name, "Netz=$($p.Value.ac) Akku=$($p.Value.dc)")) { Set-PowerValue '0012ee47-9041-4b5d-9b77-535fba8b1442' $p.Name $p.Value.ac $p.Value.dc; Say "NVMe $($p.Name) -> Netz=$($p.Value.ac) Akku=$($p.Value.dc)" }
                }
            }
        }
        'Inpoutx64' {
            if ((Has 'Inpoutx64Start') -and (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64')) {
                $map = @{ 2 = 'auto'; 3 = 'demand'; 4 = 'disabled' }; $t = $map[[int]$s.Inpoutx64Start]
                if ($t -and $PSCmdlet.ShouldProcess('inpoutx64', "start= $t")) { & sc.exe config inpoutx64 start= $t | Out-Null; Say "inpoutx64 Start -> $t" }
            }
        }
        'RodeConnect' {
            if ((Has 'RodeConnect') -and -not $s.RodeConnect.WasDisabled) {
                if ($PSCmdlet.ShouldProcess($s.RodeConnect.InstanceId, 'Enable-PnpDevice')) { Enable-PnpDevice -InstanceId $s.RodeConnect.InstanceId -Confirm:$false; Say 'RODE Connect aktiviert.' }
            }
        }
        'TdrDelay' {
            if (Has 'TdrDelay') {
                $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
                if ($PSCmdlet.ShouldProcess($k, 'TdrDelay/TdrDdiDelay zuruecksetzen')) {
                    foreach ($n in 'TdrDelay', 'TdrDdiDelay') {
                        $v = $s.TdrDelay.$n
                        if ($null -eq $v) { Remove-ItemProperty $k -Name $n -ErrorAction SilentlyContinue } else { Set-ItemProperty $k -Name $n -Value ([int]$v) -Type DWord }
                    }
                    Say 'TdrDelay/TdrDdiDelay zurueckgesetzt (Neustart noetig).'; $pending += 'TdrDelay'
                }
            }
        }
        'NoIdleSleep' {
            if ((Has 'StandbyIdle') -and $s.StandbyIdle) {
                if ($PSCmdlet.ShouldProcess('STANDBYIDLE', "Netz=$($s.StandbyIdle.ac) Akku=$($s.StandbyIdle.dc)")) { Set-PowerValue 'SUB_SLEEP' 'STANDBYIDLE' $s.StandbyIdle.ac $s.StandbyIdle.dc; Say 'Energie sparen nach Leerlauf zurueckgesetzt.' }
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
if ($RemoveState -and $PSCmdlet.ShouldProcess($stateDir, 'entfernen')) { Remove-Item $stateDir -Recurse -Force; Say "$stateDir entfernt." }
Say 'Fertig. Fuer Treiber- und Geraeteaenderungen neu starten.'
