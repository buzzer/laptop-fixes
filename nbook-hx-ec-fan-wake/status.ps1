# Read-only check of the EC wake fix: scheduled task, installed script and module, PawnIO and the last log lines.
# Run as administrator for complete results (the task runs as SYSTEM and may be hidden from normal users):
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

$dir = 'C:\ProgramData\EcWakeFix'
$logFile = Join-Path $dir 'ec-wake-fix.log'
$t = Get-ScheduledTask -TaskName 'EC Wake Fix'
$pio = Get-Service PawnIO
$installed = (Test-Path (Join-Path $dir 'ec-wake-fix.ps1')) -and (Test-Path (Join-Path $dir 'ec-pawnio.ps1')) -and (Test-Path (Join-Path $dir 'LpcACPIEC.bin'))
$inp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64').Start

Head '== EC Wake Fix =='
# "Running" counts as ok as well, only a missing or disabled task is not.
Row 'Aufgabe EC Wake Fix' ($(if ($t) { [string]$t.State } else { 'nicht vorhanden' })) 'Ready' 'EcWakeFix' ($t -and $t.State -ne 'Disabled')
Row 'Skript und Modul in C:\ProgramData\EcWakeFix' ([string]$installed) 'True' 'EcWakeFix'
Row 'PawnIO (Voraussetzung)' ($(if ($pio) { [string]$pio.Status } else { 'nicht installiert' })) 'Running' '' ([bool]$pio)
# inpoutx64 is no longer needed; it should stay disabled or be removed.
Row 'inpoutx64 (nicht mehr benoetigt)' ($(if ($null -ne $inp) { "Start=$inp" } else { 'nicht installiert' })) 'Start=4 oder entfernt' '' (($null -eq $inp) -or ($inp -eq 4))

Emit ''; Emit '== Letzte Protokollzeilen =='
if (-not $AsJson) { Get-Content $logFile -Tail 20 -Encoding UTF8 }

if (-not $AsJson) { return }

# --- JSON ---
$present = [bool]$pio -or [bool]$t
$r = @($rows | Where-Object { $_.Measure -eq 'EcWakeFix' })
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
[pscustomobject]@{
    Fix = 'ec'; Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); StateFile = $false
    Measures = @([pscustomobject]@{
        Id = 'EcWakeFix'; Active = (@($r | Where-Object { -not $_.Ok }).Count -eq 0); Present = $present
        CanRevert = ([bool]$t -or (Test-Path $dir)); RebootPending = $false
        Note = $(if (-not $pio) { 'PawnIO nicht installiert (Voraussetzung, siehe README)' } else { '' })
        Details = @($r | Select-Object Name, Current, Target, Ok); Params = @{}
    })
    Info = @($rows | Where-Object { -not $_.Measure } | Select-Object Name, Current, Target, Ok)
    Diagnostics = $diag.ToArray(); Log = @(Get-LogTail $logFile 30)
} | ConvertTo-Json -Depth 6
