# Read-only check of the Nbook HX power settings. Works without administrator rights.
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

$p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
'== Energieeinstellungen (Werte in Sekunden, 0 = nie) =='
Row 'PlatformAoAcOverride' ("$($p.PlatformAoAcOverride)") '0'
Row 'Bildschirm ausschalten nach' (Get-PowerValue 'SUB_VIDEO' 'VIDEOIDLE') 'Netz=180 Akku=180'
Row 'Ruhezustand nach' (Get-PowerValue 'SUB_SLEEP' 'HIBERNATEIDLE') 'Netz=0 Akku=1800'
Row 'Ruhezustand verfuegbar' ("HibernateEnabled=$($p.HibernateEnabled)") 'HibernateEnabled=1'
Row 'Energie sparen nach (Stabilitaet)' (Get-PowerValue 'SUB_SLEEP' 'STANDBYIDLE') 'Netz=0 Akku=0'
# Action index: 0 = nothing, 1 = sleep, 2 = hibernate, 3 = shut down
Row 'Deckel zuklappen (2=Ruhezustand)' (Get-PowerValue 'SUB_BUTTONS' 'LIDACTION') 'Netz=2 Akku=2'
Row 'Power-Taste (2=Ruhezustand)' (Get-PowerValue 'SUB_BUTTONS' 'PBUTTONACTION') 'Netz=2 Akku=2'

'', '== Verfuegbare Standbyzustaende (powercfg /a) =='
# Language independent: the first block lists the available states, until the first empty line
$a = & powercfg /a
$avail = @(); foreach ($l in $a | Select-Object -Skip 1) { if (-not $l.Trim()) { break }; $avail += $l.Trim() }
$avail | ForEach-Object { "   $_" }
$s0 = [bool]($avail -match 'S0')
Row 'Modern Standby (S0) verfuegbar' ("$s0") 'False'

'', '== Letzte Standby-Uebergaenge (Kernel-Power 506/507, 7 Tage) =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 506, 507; StartTime = (Get-Date).AddDays(-7) } |
    Select-Object -First 10 | ForEach-Object { '{0:dd.MM. HH:mm:ss}  {1}' -f $_.TimeCreated, $(if ($_.Id -eq 506) { 'Eintritt' } else { 'Ende' }) }
