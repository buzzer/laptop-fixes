# Read-only check: which measures are active, which AMD driver versions are installed.
# Run as administrator for complete results (Storport log, SYSTEM tasks):
#   powershell -ExecutionPolicy Bypass -File .\status.ps1
#   powershell -ExecutionPolicy Bypass -File .\status.ps1 -AsJson    # machine-readable, used by ..\nbook-hx-control
param([switch]$AsJson)
$ErrorActionPreference = 'SilentlyContinue'
$rows = New-Object System.Collections.Generic.List[object]
$diag = New-Object System.Collections.Generic.List[string]

# A check line. $measure links it to an apply.ps1 measure; without it the line is informational only.
function Row([string]$name, [string]$state, [string]$want, [string]$measure) {
    $ok = $state -eq $want
    $rows.Add([pscustomobject]@{ Measure = $measure; Name = $name; Current = $state; Target = $want; Ok = $ok })
    if (-not $AsJson) { '{0} {1,-34} {2,-28} (Soll: {3})' -f $(if ($ok) { 'OK ' } else { '-- ' }), $name, $state, $want }
}
# Section headers of the check list (text mode only).
function Head([string]$line) { if (-not $AsJson) { $line } }
# Diagnostic lines: printed in text mode, collected into "Diagnostics" in JSON mode.
function Emit([string]$line) { if ($AsJson) { $diag.Add($line) } else { $line } }
function Get-PowerValue([string]$sub, [string]$setting) {
    $vals = @(& powercfg /qh SCHEME_CURRENT $sub $setting 2>$null | ForEach-Object { if ($_ -match ':\s*0x([0-9a-fA-F]{8})\s*$') { [Convert]::ToInt64($Matches[1], 16) } })
    if ($vals.Count -ge 2) { "Netz=$($vals[-2]) Akku=$($vals[-1])" } else { 'unbekannt' }
}

# Slow queries only once (signed drivers ~2.5 s, PnP devices ~0.7 s, task scheduler ~0.7 s per call).
$signed = @(Get-CimInstance Win32_PnPSignedDriver)
$pnp = @(Get-PnpDevice)
$taskNames = 'AMD Install Manager - Check For Updates', 'AMDInstallLauncher', 'EC Wake Fix'
$tasks = @(Get-ScheduledTask -TaskName $taskNames)

Head '== Massnahmen (Standard) =='
Row 'Kernel-Speicherabbild' ('CrashDumpEnabled=' + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl').CrashDumpEnabled) 'CrashDumpEnabled=2' 'CrashDump'
$amdPresent = $false
foreach ($n in 'AMD Install Manager - Check For Updates', 'AMDInstallLauncher') {
    $t = $tasks | Where-Object { $_.TaskName -eq $n } | Select-Object -First 1; $st = if ($t) { [string]$t.State } else { 'nicht vorhanden' }
    $want = if ($t) { 'Disabled' } else { 'nicht vorhanden' }
    if ($t) { $amdPresent = $true }
    Row "Aufgabe $n" $st $want 'AmdUpdateTasks'
}
$gpio = $signed | Where-Object { $_.DeviceName -eq 'AMD GPIO Controller' }
Row 'AMD GPIO Controller' ([string]$gpio.DriverVersion) '2.2.0.136' 'GpioDriver'
$slate = $pnp | Where-Object { $_.InstanceId -like 'ACPI\INT33D3*' } | Select-Object -First 1
Row 'Slate-Indikator (INT33D3)' ($(if ($slate) { [string]$slate.Problem } else { 'nicht vorhanden' })) 'CM_PROB_DISABLED' 'SlateIndicator'
$inp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64').Start
Row 'inpoutx64 Starttyp' ($(if ($null -ne $inp) { "Start=$inp" } else { 'nicht installiert' })) 'Start=4' 'Inpoutx64'

Head ''; Head '== Optionale Massnahmen =='
$sub = '0012ee47-9041-4b5d-9b77-535fba8b1442'
foreach ($g in 'd639518a-e56d-4345-8af2-b9f32fb26109', 'd3d55efd-c1ff-424e-9dc3-441be7833010', 'fc95af4d-40e7-4b6d-835a-56d131dbc80e', 'dbc9e238-6de9-49e3-92cd-8c2b4946b472') {
    Row "NVMe APST $($g.Substring(0,8)) (nicht noetig)" (Get-PowerValue $sub $g) 'Netz=0 Akku=0' 'NvmeApst'
}
$rode = $pnp | Where-Object { $_.Service -eq 'RODEConnect_VirtualAudio' } | Select-Object -First 1
Row 'RODE Connect Virtual Audio' ($(if ($rode) { [string]$rode.Problem } else { 'nicht vorhanden' })) 'CM_PROB_DISABLED' 'RodeConnect'
$gd = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
Row 'TdrDelay (nicht wirksam)' ("TdrDelay=$($gd.TdrDelay)") 'TdrDelay=60' 'TdrDelay'
Row 'Energie sparen nach Leerlauf' (Get-PowerValue 'SUB_SLEEP' 'STANDBYIDLE') 'Netz=0 Akku=0' 'NoIdleSleep'
Row 'EC Wake Fix (anderer Ordner)' ([string]($tasks | Where-Object { $_.TaskName -eq 'EC Wake Fix' } | Select-Object -First 1).State) 'Ready'

Emit ''; Emit '== AMD-Treiber =='
$signed | Where-Object { $_.DeviceName -match 'Radeon|AMD (GPIO|I2C|PSP|SMBus|Micro PEP)' } |
    Sort-Object DeviceName | ForEach-Object { Emit ('{0,-24} {1,-18} {2:dd.MM.yyyy}' -f $_.DeviceName, $_.DriverVersion, $_.DriverDate) }
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object { $_.DisplayName -match '^AMD (Software|Chipset|_Chipset)|AMD_Chipset' } | ForEach-Object { Emit ('{0,-24} {1}' -f $_.DisplayName, $_.DisplayVersion) }
# Third-party amdgpio2 packages in the driver store (same list as Get-WindowsDriver -Online, which takes 10+ s):
# published name oemNN.inf from the driver database, version from the DriverVer line of the package INF.
$oemOf = @{}
Get-ChildItem 'HKLM:\SYSTEM\DriverDatabase\DriverInfFiles' | Where-Object { $_.PSChildName -like 'oem*.inf' } | ForEach-Object {
    foreach ($p in @($_.GetValue(''))) { if ($p -like 'amdgpio2.inf_*') { $oemOf[$p] = $_.PSChildName } }
}
$store = @(Get-ChildItem "$env:SystemRoot\System32\DriverStore\FileRepository" -Directory -Filter 'amdgpio2.inf_*' | Where-Object { $oemOf[$_.Name] } | ForEach-Object {
    $m = Select-String -Path (Join-Path $_.FullName 'amdgpio2.inf') -Pattern '^\s*DriverVer\s*=\s*[^,]*,\s*([\d.]+)' | Select-Object -First 1
    [pscustomobject]@{ Driver = $oemOf[$_.Name]; Version = $(if ($m) { $m.Matches[0].Groups[1].Value } else { '?' }) }
} | Sort-Object Driver)
if ($store) { Emit ('amdgpio2 im Treiberspeicher: ' + (($store | ForEach-Object { "$($_.Driver)=$($_.Version)" }) -join ', ')) }

Emit ''; Emit '== Letzte Ereignisse (7 Tage) =='
$kp = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-7) })
Emit "Unerwartete Neustarts (Kernel-Power 41): $($kp.Count)"
$io = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Storage-Storport/Operational'; Id = 557; StartTime = (Get-Date).AddDays(-7) })
Emit "SSD-IO ueber 30 s (Storport 557): $($io.Count)"
$wd = @(Get-ChildItem 'C:\Windows\LiveKernelReports\WATCHDOG' -File -Force | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-7) })
Emit "GPU-Watchdog-Berichte (LiveKernelReports\WATCHDOG): $($wd.Count)"

if (-not $AsJson) { return }

# --- JSON: one entry per apply.ps1 measure, plus whether uninstall.ps1 can change anything ---
$stateFile = 'C:\ProgramData\NbookHxStability\state.json'
$state = if (Test-Path $stateFile) { Get-Content $stateFile -Raw | ConvertFrom-Json } else { $null }
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')
$measures = New-Object System.Collections.Generic.List[object]
function Has([string]$key) { $null -ne $state -and $null -ne $state.PSObject.Properties[$key] }
# $null = no original value recorded, $true = original differs from the fix, $false = original equals the fix
function Get-Revert([string]$key, [scriptblock]$differs) { if (Has $key) { [bool](& $differs $state.$key) } else { $null } }
function Add-Measure([string]$id, [bool]$present, $revert) {
    $r = @($rows | Where-Object { $_.Measure -eq $id })
    $note = if (-not $present) { 'nicht vorhanden' }
            elseif ($null -eq $revert) { 'kein Ausgangswert gespeichert (nie ueber apply.ps1 gesetzt)' }
            elseif (-not $revert) { 'Ausgangswert entspricht dem Fix, Aus aendert nichts' } else { '' }
    $pending = (Has 'PendingReboot') -and $null -ne $state.PendingReboot.PSObject.Properties[$id] -and $state.PendingReboot.$id -eq $bootId
    $measures.Add([pscustomobject]@{
        Id = $id; Active = (@($r | Where-Object { -not $_.Ok }).Count -eq 0); Present = $present; CanRevert = [bool]$revert
        RebootPending = [bool]$pending; Note = $note; Details = @($r | Select-Object Name, Current, Target, Ok); Params = @{}
    })
}
Add-Measure 'CrashDump' $true (Get-Revert 'CrashDumpEnabled' { param($v) [int]$v -ne 2 })
Add-Measure 'AmdUpdateTasks' $amdPresent (Get-Revert 'AmdUpdateTasks' { param($v) @($v.PSObject.Properties | Where-Object { $_.Value -ne 'Disabled' }).Count -gt 0 })
Add-Measure 'GpioDriver' ([bool]$gpio) (Get-Revert 'GpioRemoved' { param($v) @(@($v) | Where-Object { $_ -and (Test-Path $_.Inf) }).Count -gt 0 })
Add-Measure 'SlateIndicator' ([bool]$slate) (Get-Revert 'SlateIndicator' { param($v) -not $v.WasDisabled })
Add-Measure 'Inpoutx64' ($null -ne $inp) (Get-Revert 'Inpoutx64Start' { param($v) [int]$v -ne 4 })
Add-Measure 'NvmeApst' $true (Get-Revert 'NvmeApst' { param($v) @($v.PSObject.Properties | Where-Object { $_.Value.ac -ne 0 -or $_.Value.dc -ne 0 }).Count -gt 0 })
Add-Measure 'RodeConnect' ([bool]$rode) (Get-Revert 'RodeConnect' { param($v) -not $v.WasDisabled })
Add-Measure 'TdrDelay' $true (Get-Revert 'TdrDelay' { param($v) $v.TdrDelay -ne 60 })
Add-Measure 'NoIdleSleep' $true (Get-Revert 'StandbyIdle' { param($v) $v -and ($v.ac -ne 0 -or $v.dc -ne 0) })

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
[pscustomobject]@{
    Fix = 'stability'; Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); StateFile = $null -ne $state
    Measures = $measures.ToArray(); Info = @($rows | Where-Object { -not $_.Measure } | Select-Object Name, Current, Target, Ok)
    Diagnostics = $diag.ToArray(); Log = @()
} | ConvertTo-Json -Depth 6
