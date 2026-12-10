# Applies the Nbook HX power settings (see README.md): Modern Standby off, display timeout,
# hibernate after idle, energy saver threshold, no wake by USB devices, touchpad and WLAN. Idempotent; remembers the original values in
# C:\ProgramData\NbookHxPower\state.json so that uninstall.ps1 can restore them.
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1                 # all measures
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -WhatIf         # show what would change
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -Measures DisplayTimeout,HibernateIdle
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('NoModernStandby', 'DisplayTimeout', 'HibernateIdle', 'EnergySaver', 'UsbWake')]
    [string[]]$Measures = @('NoModernStandby', 'DisplayTimeout', 'HibernateIdle', 'EnergySaver', 'UsbWake'),
    [int]$DisplayAcMinutes = 3,
    [int]$DisplayDcMinutes = 3,
    [int]$HibernateAcMinutes = 0,     # 0 = never
    [int]$HibernateDcMinutes = 30,
    # Energy saver turns on automatically on battery at or below this level (0 = never, 100 = always).
    # 73 = just below the lower limit of the charge limit (..\nbook-hx-charge-limit): a charge pause runs on battery
    # between 75 and 80 %, and with "always" Windows would dim the display to 70 % and throttle in every pause.
    [ValidateRange(0, 100)][int]$EnergySaverDcPercent = 73
)
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Bitte als Administrator ausfuehren.' }

$stateDir = 'C:\ProgramData\NbookHxPower'
$stateFile = Join-Path $stateDir 'state.json'
New-Item -ItemType Directory -Force $stateDir | Out-Null

# --- state (original values, only stored the first time) ---
$state = @{}
if (Test-Path $stateFile) {
    (Get-Content $stateFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $state[$_.Name] = $_.Value }
}
function Save-Original([string]$key, $value) { if (-not $state.ContainsKey($key)) { $state[$key] = $value } }
function Write-State { if (-not $WhatIfPreference) { $state | ConvertTo-Json -Depth 6 | Set-Content -Path $stateFile -Encoding UTF8 } }
function Say([string]$m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
# Loaded JSON gives PSCustomObject, values set in this run are hashtables; normalize to a hashtable.
function ConvertTo-Map($o) {
    if ($o -is [System.Collections.IDictionary]) { return $o }
    $m = @{}; if ($o) { $o.PSObject.Properties | ForEach-Object { $m[$_.Name] = $_.Value } }; return $m
}
function Set-StateMap([string]$group, [string]$key, $value) { $m = ConvertTo-Map $state[$group]; $m[$key] = $value; $state[$group] = $m }
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')

# powercfg /qh prints AC first, then DC as "...: 0x00000000" (language independent parse)
function Get-PowerValue([string]$sub, [string]$setting) {
    $lines = & powercfg /qh SCHEME_CURRENT $sub $setting 2>$null
    $vals = @($lines | ForEach-Object { if ($_ -match ':\s*0x([0-9a-fA-F]{8})\s*$') { [Convert]::ToInt64($Matches[1], 16) } })
    if ($vals.Count -ge 2) { return @{ ac = $vals[-2]; dc = $vals[-1] } }
    return $null
}
function Set-PowerValue([string]$sub, [string]$setting, [long]$ac, [long]$dc) {
    & powercfg /setacvalueindex SCHEME_CURRENT $sub $setting $ac
    & powercfg /setdcvalueindex SCHEME_CURRENT $sub $setting $dc
    & powercfg /setactive SCHEME_CURRENT
}
function Set-Timeout([string]$key, [string]$label, [string]$sub, [string]$setting, [long]$ac, [long]$dc) {
    $v = Get-PowerValue $sub $setting
    Save-Original $key $v
    Set-StateMap 'Targets' $key @{ ac = $ac; dc = $dc }   # target for status.ps1, also when already set
    if ($v -and $v.ac -eq $ac -and $v.dc -eq $dc) { Say "$label ist bereits Netz=$ac s, Akku=$dc s." }
    elseif ($PSCmdlet.ShouldProcess($setting, "Netz $($v.ac) -> $ac s, Akku $($v.dc) -> $dc s")) {
        Set-PowerValue $sub $setting $ac $dc; Say "$label -> Netz=$ac s, Akku=$dc s (0 = nie)."
    }
}

# Devices that must not wake the system, matched by hardware id (display names are localized and numbered).
$noWake = [ordered]@{
    'USB-LAN-Adapter'    = '^USB\\VID_0BDA&PID_8153\\'
    'Fingerabdruckleser' = '^USB\\VID_2808&PID_C652\\'
    'Touchpad'           = '^HID\\PNP0C50&Col01\\'
    'USB4-Router'        = '^USB4\\ROOT_DEVICE_ROUTER&VID_1022&PID_162[EF]\\'
    'WLAN'               = '^PCI\\VEN_10EC&DEV_C821&'
}

foreach ($m in $Measures) {
    Say "== $m =="
    switch ($m) {

        'NoModernStandby' {
            # Modern Standby (S0 low power idle) off. On this device display-off enters Modern Standby;
            # with the override the display can turn off while the system keeps running.
            # The firmware has no S3, so afterwards only hibernate is left.
            $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power'
            $cur = (Get-ItemProperty $k).PlatformAoAcOverride
            Save-Original 'PlatformAoAcOverride' $cur
            if ($cur -eq 0) { Say 'PlatformAoAcOverride ist bereits 0.' }
            elseif ($PSCmdlet.ShouldProcess($k, "PlatformAoAcOverride $cur -> 0")) {
                New-ItemProperty -Path $k -Name PlatformAoAcOverride -PropertyType DWord -Value 0 -Force | Out-Null
                Say 'PlatformAoAcOverride = 0 (wirksam nach Neustart).'
                Set-StateMap 'PendingReboot' 'NoModernStandby' $bootId
            }
        }

        'DisplayTimeout' {
            Set-Timeout 'VideoIdle' 'Bildschirm ausschalten nach' 'SUB_VIDEO' 'VIDEOIDLE' ($DisplayAcMinutes * 60) ($DisplayDcMinutes * 60)
        }

        'HibernateIdle' {
            if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power').HibernateEnabled -ne 1) {
                Say 'Warnung: Ruhezustand ist deaktiviert (powercfg /hibernate on), Zeitlimit hat keine Wirkung.'
            }
            Set-Timeout 'HibernateIdle' 'Ruhezustand nach' 'SUB_SLEEP' 'HIBERNATEIDLE' ($HibernateAcMinutes * 60) ($HibernateDcMinutes * 60)
        }

        'EnergySaver' {
            # Only the battery value; the mains value stays as it is (energy saver does not turn on on mains).
            $v = Get-PowerValue 'SUB_ENERGYSAVER' 'ESBATTTHRESHOLD'
            if (-not $v) { throw 'Energiesparmodus-Einstellung ESBATTTHRESHOLD nicht lesbar.' }
            Save-Original 'EnergySaver' $v
            Set-StateMap 'Targets' 'EnergySaver' @{ ac = $v.ac; dc = $EnergySaverDcPercent }
            if ($v.dc -eq $EnergySaverDcPercent) { Say "Energiesparmodus ab Akkustand ist bereits $EnergySaverDcPercent %." }
            elseif ($PSCmdlet.ShouldProcess('ESBATTTHRESHOLD', "Akku $($v.dc) -> $EnergySaverDcPercent %")) {
                Set-PowerValue 'SUB_ENERGYSAVER' 'ESBATTTHRESHOLD' $v.ac $EnergySaverDcPercent
                Say "Energiesparmodus ab Akkustand -> $EnergySaverDcPercent % (vorher $($v.dc) %)."
            }
        }

        'UsbWake' {
            # Same switch as "allow this device to wake the computer" in Device Manager. The power button is not
            # a device in this list. Devices that are not plugged in are skipped.
            $all = @(Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceWakeEnable)
            foreach ($label in $noWake.Keys) {
                $found = @($all | Where-Object { $_.InstanceName -match $noWake[$label] })
                if (-not $found) { Say "$label nicht vorhanden, uebersprungen." }
                foreach ($d in $found) {
                    $id = $d.InstanceName -replace '_\d+$', ''
                    if (-not (ConvertTo-Map $state['UsbWake']).Contains($id)) { Set-StateMap 'UsbWake' $id ([bool]$d.Enable) }
                    Write-State   # before the change, so the original survives a later error
                    if (-not $d.Enable) { Say "$label darf bereits nicht wecken." }
                    elseif ($PSCmdlet.ShouldProcess($id, 'Wecken ausschalten')) {
                        Set-CimInstance -InputObject $d -Property @{ Enable = $false }
                        Say "$label darf nicht mehr wecken."
                    }
                }
            }
        }
    }
}
Write-State
Say "Ausgangswerte: $stateFile"
Say 'Fertig. NoModernStandby wirkt erst nach einem Neustart. Pruefen mit status.ps1.'
