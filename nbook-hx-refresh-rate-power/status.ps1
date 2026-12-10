# Read-only check of the refresh rate fix: scheduled tasks, target rates, power source, current rate, log.
# Does not run refresh-rate-power.ps1 (that one writes to the log and waits up to 20 s).
#   powershell -ExecutionPolicy Bypass -File .\status.ps1
#   powershell -ExecutionPolicy Bypass -File .\status.ps1 -AsJson    # machine-readable, used by ..\nbook-hx-control
param([switch]$AsJson)
$ErrorActionPreference = 'SilentlyContinue'
$rows = New-Object System.Collections.Generic.List[object]
$diag = New-Object System.Collections.Generic.List[string]

# A check line. $measure links it to a measure; without it the line is informational only.
# $ok overrides the plain comparison of current and target value.
function Row([string]$name, [string]$state, [string]$want, [string]$measure, [object]$ok = $null) {
    if ($null -eq $ok) { $ok = $state -eq $want }
    $ok = [bool]$ok
    $rows.Add([pscustomobject]@{ Measure = $measure; Name = $name; Current = $state; Target = $want; Ok = $ok })
    if (-not $AsJson) { '{0} {1,-34} {2,-28} (Soll: {3})' -f $(if ($ok) { 'OK ' } else { '-- ' }), $name, $state, $want }
}
# Section headers of the check list (text mode only).
function Head([string]$line) { if (-not $AsJson) { $line } }
# Diagnostic lines: printed in text mode, collected into "Diagnostics" in JSON mode.
function Emit([string]$line) { if ($AsJson) { $diag.Add($line) } else { $line } }
# Last log lines as plain strings. Lines from Get-Content carry provider note properties
# (PSPath, PSDrive, PSProvider ...) that make ConvertTo-Json take half a minute; -join/-split drops them.
function Get-LogTail([string]$path, [int]$count) {
    $l = @(Get-Content $path -Tail $count -Encoding UTF8)
    if ($l.Count -gt 0) { ($l -join "`n") -split "`n" }
}

$logFile = Join-Path $env:LOCALAPPDATA 'NbookHxRefreshRate\refresh-rate.log'
$tasks = @(Get-ScheduledTask -TaskPath '\NbookHxRefreshRate\')
$on = @($tasks | Where-Object { $_.State -ne 'Disabled' }).Count

# Target rates come from the task arguments written by install.ps1; defaults without tasks.
$ac = 'max'; $dc = 60
if ($tasks.Count -gt 0) {
    $taskArgs = [string]$tasks[0].Actions[0].Arguments
    if ($taskArgs -match '-AcHz\s+(\S+)') { $ac = $Matches[1] }
    if ($taskArgs -match '-DcHz\s+(\d+)') { $dc = [int]$Matches[1] }
}

Head '== Bildwiederholrate nach Stromquelle =='
Row 'Aufgaben in \NbookHxRefreshRate\' "$on von 5 aktiv" '5 von 5 aktiv' 'RefreshRate'
Row 'Sollwerte' "Netz=$ac Akku=$dc Hz" "Netz=$ac Akku=$dc Hz" 'RefreshRate'

Add-Type -AssemblyName System.Windows.Forms
$line = [string][System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus
$source = switch ($line) { 'Online' { 'Netz' } 'Offline' { 'Akku' } default { 'unbekannt' } }
# Pause of the charge limit (..\nbook-hx-charge-limit) counts as mains, as in refresh-rate-power.ps1.
if ($source -eq 'Akku') {
    try {
        $cl = Get-Content 'C:\ProgramData\NbookHxChargeLimit\state.json' -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        if ([bool]$cl.Pause -and (((Get-Date) - [datetime]$cl.Time).TotalSeconds -lt 120)) { $source = 'Netz' }
    } catch { }
}
Row 'Stromquelle' $source $source

# Only a hint: with an external monitor the adapter value may differ from the internal panel.
$hz = (Get-CimInstance Win32_VideoController | Where-Object { $_.CurrentRefreshRate } | Select-Object -First 1).CurrentRefreshRate
$cur = if ($hz) { "$hz Hz" } else { 'unbekannt' }
$want = switch ($source) { 'Netz' { if ($ac -eq 'max') { 'max' } else { "$ac Hz" } } 'Akku' { "$dc Hz" } default { $cur } }
Row 'Bildwiederholrate (Grafikadapter)' $cur $want '' ($want -eq 'max' -or $cur -eq $want)

Emit ''; Emit '== Letzte Protokollzeilen =='
if (-not $AsJson) { Get-Content $logFile -Tail 20 -Encoding UTF8 }

if (-not $AsJson) { return }

# --- JSON ---
$r = @($rows | Where-Object { $_.Measure -eq 'RefreshRate' })
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
[pscustomobject]@{
    Fix = 'refresh'; Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); StateFile = $false
    Measures = @([pscustomobject]@{
        Id = 'RefreshRate'; Active = (@($r | Where-Object { -not $_.Ok }).Count -eq 0); Present = $true
        CanRevert = ($tasks.Count -gt 0); RebootPending = $false
        Note = $(if ($tasks.Count -eq 0) { 'nicht installiert' } else { '' })
        Details = @($r | Select-Object Name, Current, Target, Ok); Params = @{ AcHz = "$ac"; DcHz = [int]$dc }
    })
    Info = @($rows | Where-Object { -not $_.Measure } | Select-Object Name, Current, Target, Ok)
    Diagnostics = $diag.ToArray(); Log = @(Get-LogTail $logFile 30)
} | ConvertTo-Json -Depth 6
