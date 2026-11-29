# Applies the Nbook HX power settings (see README.md): Modern Standby off, display timeout,
# hibernate after idle. Idempotent; remembers the original values in
# C:\ProgramData\NbookHxPower\state.json so that uninstall.ps1 can restore them.
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1                 # all measures
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -WhatIf         # show what would change
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -Measures DisplayTimeout,HibernateIdle
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('NoModernStandby', 'DisplayTimeout', 'HibernateIdle')]
    [string[]]$Measures = @('NoModernStandby', 'DisplayTimeout', 'HibernateIdle'),
    [int]$DisplayAcMinutes = 3,
    [int]$DisplayDcMinutes = 3,
    [int]$HibernateAcMinutes = 0,     # 0 = never
    [int]$HibernateDcMinutes = 30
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
    }
}
Write-State
Say "Ausgangswerte: $stateFile"
Say 'Fertig. NoModernStandby wirkt erst nach einem Neustart. Pruefen mit status.ps1.'
