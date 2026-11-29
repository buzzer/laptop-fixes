# Read-only check: which measures are active, which AMD driver versions are installed.
# Run as administrator for complete results (Get-WindowsDriver, Storport log):
#   powershell -ExecutionPolicy Bypass -File .\status.ps1
$ErrorActionPreference = 'SilentlyContinue'
function Row([string]$name, [string]$state, [string]$want) {
    $ok = if ($state -eq $want) { 'OK ' } else { '-- ' }
    '{0} {1,-34} {2,-28} (Soll: {3})' -f $ok, $name, $state, $want
}
function Get-PowerValue([string]$sub, [string]$setting) {
    $vals = @(& powercfg /qh SCHEME_CURRENT $sub $setting 2>$null | ForEach-Object { if ($_ -match ':\s*0x([0-9a-fA-F]{8})\s*$') { [Convert]::ToInt64($Matches[1], 16) } })
    if ($vals.Count -ge 2) { "Netz=$($vals[-2]) Akku=$($vals[-1])" } else { 'unbekannt' }
}

'== Massnahmen (Standard) =='
Row 'Kernel-Speicherabbild' ('CrashDumpEnabled=' + (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl').CrashDumpEnabled) 'CrashDumpEnabled=2'
foreach ($n in 'AMD Install Manager - Check For Updates', 'AMDInstallLauncher') {
    $t = Get-ScheduledTask -TaskName $n; $st = if ($t) { [string]$t.State } else { 'nicht vorhanden' }
    $want = if ($t) { 'Disabled' } else { 'nicht vorhanden' }
    Row "Aufgabe $n" $st $want
}
$gpio = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -eq 'AMD GPIO Controller' }
Row 'AMD GPIO Controller' ([string]$gpio.DriverVersion) '2.2.0.136'
$slate = Get-PnpDevice | Where-Object { $_.InstanceId -like 'ACPI\INT33D3*' } | Select-Object -First 1
Row 'Slate-Indikator (INT33D3)' ($(if ($slate) { [string]$slate.Problem } else { 'nicht vorhanden' })) 'CM_PROB_DISABLED'
$inp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64').Start
Row 'inpoutx64 Starttyp' ($(if ($null -ne $inp) { "Start=$inp" } else { 'nicht installiert' })) 'Start=4'

'', '== Optionale Massnahmen =='
$sub = '0012ee47-9041-4b5d-9b77-535fba8b1442'
foreach ($g in 'd639518a-e56d-4345-8af2-b9f32fb26109', 'd3d55efd-c1ff-424e-9dc3-441be7833010', 'fc95af4d-40e7-4b6d-835a-56d131dbc80e', 'dbc9e238-6de9-49e3-92cd-8c2b4946b472') {
    Row "NVMe APST $($g.Substring(0,8)) (nicht noetig)" (Get-PowerValue $sub $g) 'Netz=0 Akku=0'
}
$rode = Get-PnpDevice | Where-Object { $_.Service -eq 'RODEConnect_VirtualAudio' } | Select-Object -First 1
Row 'RODE Connect Virtual Audio' ($(if ($rode) { [string]$rode.Problem } else { 'nicht vorhanden' })) 'CM_PROB_DISABLED'
$gd = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
Row 'TdrDelay (nicht wirksam)' ("TdrDelay=$($gd.TdrDelay)") 'TdrDelay=60'
Row 'Energie sparen nach Leerlauf' (Get-PowerValue 'SUB_SLEEP' 'STANDBYIDLE') 'Netz=0 Akku=0'
Row 'EC Wake Fix (anderer Ordner)' ([string](Get-ScheduledTask -TaskName 'EC Wake Fix').State) 'Ready'

'', '== AMD-Treiber =='
Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -match 'Radeon|AMD (GPIO|I2C|PSP|SMBus|Micro PEP)' } |
    Sort-Object DeviceName | ForEach-Object { '{0,-24} {1,-18} {2:dd.MM.yyyy}' -f $_.DeviceName, $_.DriverVersion, $_.DriverDate }
Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object { $_.DisplayName -match '^AMD (Software|Chipset|_Chipset)|AMD_Chipset' } | ForEach-Object { '{0,-24} {1}' -f $_.DisplayName, $_.DisplayVersion }
$store = Get-WindowsDriver -Online | Where-Object { $_.OriginalFileName -match '\\amdgpio2\.inf$' }
if ($store) { 'amdgpio2 im Treiberspeicher: ' + (($store | ForEach-Object { "$($_.Driver)=$($_.Version)" }) -join ', ') }

'', '== Letzte Ereignisse (7 Tage) =='
$kp = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-7) })
"Unerwartete Neustarts (Kernel-Power 41): $($kp.Count)"
$io = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Storage-Storport/Operational'; Id = 557; StartTime = (Get-Date).AddDays(-7) })
"SSD-IO ueber 30 s (Storport 557): $($io.Count)"
$wd = @(Get-ChildItem 'C:\Windows\LiveKernelReports\WATCHDOG' -File -Force | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-7) })
"GPU-Watchdog-Berichte (LiveKernelReports\WATCHDOG): $($wd.Count)"
