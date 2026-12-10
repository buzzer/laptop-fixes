# Read-only check of the Nbook HX power settings. Works without administrator rights.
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

# State first: the targets for the timeouts are the values last set by apply.ps1 (seconds).
$stateFile = 'C:\ProgramData\NbookHxPower\state.json'
$state = if (Test-Path $stateFile) { Get-Content $stateFile -Raw | ConvertFrom-Json } else { $null }
function Has([string]$key) { $null -ne $state -and $null -ne $state.PSObject.Properties[$key] }
function Get-Target([string]$key, [long]$ac, [long]$dc) {
    $t = if (Has 'Targets') { $state.Targets.$key } else { $null }
    if ($t -and $null -ne $t.ac -and $null -ne $t.dc) { [pscustomobject]@{ ac = [long]$t.ac; dc = [long]$t.dc } }
    else { [pscustomobject]@{ ac = $ac; dc = $dc } }
}
$videoTarget = Get-Target 'VideoIdle' 180 180
$hibTarget = Get-Target 'HibernateIdle' 0 1800
$esTarget = Get-Target 'EnergySaver' 0 73

$p = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
Head '== Energieeinstellungen (Werte in Sekunden, 0 = nie) =='
Row 'PlatformAoAcOverride' ("$($p.PlatformAoAcOverride)") '0' 'NoModernStandby'
Row 'Bildschirm ausschalten nach' (Get-PowerValue 'SUB_VIDEO' 'VIDEOIDLE') "Netz=$($videoTarget.ac) Akku=$($videoTarget.dc)" 'DisplayTimeout'
Row 'Ruhezustand nach' (Get-PowerValue 'SUB_SLEEP' 'HIBERNATEIDLE') "Netz=$($hibTarget.ac) Akku=$($hibTarget.dc)" 'HibernateIdle'
$es = Get-PowerValue 'SUB_ENERGYSAVER' 'ESBATTTHRESHOLD'
$esCur = if ($es -match 'Akku=(\d+)') { "Akku=$($Matches[1]) %" } else { $es }
Row 'Energiesparmodus ab Akkustand' $esCur "Akku=$($esTarget.dc) %" 'EnergySaver'
Row 'Ruhezustand verfuegbar' ("HibernateEnabled=$($p.HibernateEnabled)") 'HibernateEnabled=1'
Row 'Energie sparen nach (Stabilitaet)' (Get-PowerValue 'SUB_SLEEP' 'STANDBYIDLE') 'Netz=0 Akku=0'
# Action index: 0 = nothing, 1 = sleep, 2 = hibernate, 3 = shut down
Row 'Deckel zuklappen (2=Ruhezustand)' (Get-PowerValue 'SUB_BUTTONS' 'LIDACTION') 'Netz=2 Akku=2'
Row 'Power-Taste (2=Ruhezustand)' (Get-PowerValue 'SUB_BUTTONS' 'PBUTTONACTION') 'Netz=2 Akku=2'

# Devices that must not wake the system; same list as in apply.ps1. Devices that are not plugged in get no line.
$noWake = [ordered]@{
    'USB-LAN-Adapter'    = '^USB\\VID_0BDA&PID_8153\\'
    'Fingerabdruckleser' = '^USB\\VID_2808&PID_C652\\'
    'Touchpad'           = '^HID\\PNP0C50&Col01\\'
    'USB4-Router'        = '^USB4\\ROOT_DEVICE_ROUTER&VID_1022&PID_162[EF]\\'
    'WLAN'               = '^PCI\\VEN_10EC&DEV_C821&'
}
Head '== Wecken aus dem Ruhezustand =='
$wake = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceWakeEnable)
$wakeCount = 0
foreach ($label in $noWake.Keys) {
    foreach ($d in @($wake | Where-Object { $_.InstanceName -match $noWake[$label] })) {
        $wakeCount++
        # The USB LAN driver keeps reporting Enable=True after the switch was turned off; the registry value that
        # the switch writes is correct (matches powercfg /devicequery wake_armed). Not every device has it.
        $id = $d.InstanceName -replace '_\d+$', ''
        $wdf = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Enum\$id\Device Parameters\WDF").WakeFromSleepState
        Row "Wecken: $label" $(if ($d.Enable -and $wdf -ne 0) { 'an' } else { 'aus' }) 'aus' 'UsbWake'
    }
}

Emit ''; Emit '== Verfuegbare Standbyzustaende (powercfg /a) =='
# Language independent: the first block lists the available states, until the first empty line
$a = & powercfg /a
$avail = @(); foreach ($l in $a | Select-Object -Skip 1) { if (-not $l.Trim()) { break }; $avail += $l.Trim() }
$avail | ForEach-Object { Emit "   $_" }
$s0 = [bool]($avail -match 'S0')
Row 'Modern Standby (S0) verfuegbar' ("$s0") 'False'

Emit ''; Emit '== Letzte Standby-Uebergaenge (Kernel-Power 506/507, 7 Tage) =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 506, 507; StartTime = (Get-Date).AddDays(-7) } |
    Select-Object -First 10 | ForEach-Object { Emit ('{0:dd.MM. HH:mm:ss}  {1}' -f $_.TimeCreated, $(if ($_.Id -eq 506) { 'Eintritt' } else { 'Ende' })) }

if (-not $AsJson) { return }

# --- JSON: one entry per apply.ps1 measure, plus whether uninstall.ps1 can change anything ---
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')
$measures = New-Object System.Collections.Generic.List[object]
# $null = no original value recorded, $true = original differs from the fix, $false = original equals the fix
function Get-Revert([string]$key, [scriptblock]$differs) { if (Has $key) { [bool](& $differs $state.$key) } else { $null } }
function Add-Measure([string]$id, [bool]$present, $revert, [hashtable]$params) {
    $r = @($rows | Where-Object { $_.Measure -eq $id })
    $note = if (-not $present) { 'nicht vorhanden' }
            elseif ($null -eq $revert) { 'kein Ausgangswert gespeichert (nie ueber apply.ps1 gesetzt)' }
            elseif (-not $revert) { 'Ausgangswert entspricht dem Fix, Aus aendert nichts' } else { '' }
    $pending = (Has 'PendingReboot') -and $null -ne $state.PendingReboot.PSObject.Properties[$id] -and $state.PendingReboot.$id -eq $bootId
    $measures.Add([pscustomobject]@{
        Id = $id; Active = (@($r | Where-Object { -not $_.Ok }).Count -eq 0); Present = $present; CanRevert = [bool]$revert
        RebootPending = [bool]$pending; Note = $note; Details = @($r | Select-Object Name, Current, Target, Ok); Params = $params
    })
}
function Test-TimeoutDiffers($v, $target) { $null -ne $v -and ($v.ac -ne $target.ac -or $v.dc -ne $target.dc) }

# A stored null means "was not set", restoring it removes the value; that is a change as well.
Add-Measure 'NoModernStandby' $true (Get-Revert 'PlatformAoAcOverride' { param($v) "$($v)" -ne '0' }) @{}
Add-Measure 'DisplayTimeout' $true (Get-Revert 'VideoIdle' { param($v) Test-TimeoutDiffers $v $videoTarget }) @{
    DisplayAcMinutes = [int][math]::Round($videoTarget.ac / 60); DisplayDcMinutes = [int][math]::Round($videoTarget.dc / 60) }
Add-Measure 'HibernateIdle' $true (Get-Revert 'HibernateIdle' { param($v) Test-TimeoutDiffers $v $hibTarget }) @{
    HibernateAcMinutes = [int][math]::Round($hibTarget.ac / 60); HibernateDcMinutes = [int][math]::Round($hibTarget.dc / 60) }
Add-Measure 'EnergySaver' $true (Get-Revert 'EnergySaver' { param($v) $null -ne $v -and $v.dc -ne $esTarget.dc }) @{
    EnergySaverDcPercent = [int]$esTarget.dc }
Add-Measure 'UsbWake' ($wakeCount -gt 0) (Get-Revert 'UsbWake' { param($v) @($v.PSObject.Properties | Where-Object { $_.Value }).Count -gt 0 }) @{}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
[pscustomobject]@{
    Fix = 'power'; Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); StateFile = $null -ne $state
    Measures = $measures.ToArray(); Info = @($rows | Where-Object { -not $_.Measure } | Select-Object Name, Current, Target, Ok)
    Diagnostics = $diag.ToArray(); Log = @()
} | ConvertTo-Json -Depth 6
