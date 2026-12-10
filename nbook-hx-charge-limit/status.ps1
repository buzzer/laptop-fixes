# Read-only check of the charge limit: scheduled task, agent state, Node-RED connection, battery, log.
# Run as administrator for complete results (the task runs as SYSTEM, config.json is only readable by administrators):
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
function Head([string]$line) { if (-not $AsJson) { $line } }
function Emit([string]$line) { if ($AsJson) { $diag.Add($line) } else { $line } }
function Get-LogTail([string]$path, [int]$count) {
    $l = @(Get-Content $path -Tail $count -Encoding UTF8)
    if ($l.Count -gt 0) { ($l -join "`n") -split "`n" }
}

$dir = 'C:\ProgramData\NbookHxChargeLimit'
$logFile = Join-Path $dir 'charge-limit.log'
$task = Get-ScheduledTask -TaskPath '\NbookHxChargeLimit\' -TaskName 'Agent'
$cfg = $null; try { $cfg = Get-Content (Join-Path $dir 'config.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
$st = $null; try { $st = Get-Content (Join-Path $dir 'state.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }

$max = 80; $min = 75
if ($cfg) { $max = [int]$cfg.MaxPercent; $min = [int]$cfg.MinPercent }
elseif ($st) { $max = [int]$st.MaxPercent; $min = [int]$st.MinPercent }

Head '== Akku-Ladegrenze =='
$taskState = if ($task) { [string]$task.State } else { 'fehlt' }
Row 'Aufgabe \NbookHxChargeLimit\Agent' $taskState 'Running' 'ChargeLimit'

$age = $null
if ($st -and $st.Time) { $age = [int]((Get-Date) - [datetime]$st.Time).TotalSeconds }
$agentText = if ($null -eq $age) { 'keine Daten' } else { "letzte Runde vor $age s" }
Row 'Agent' $agentText 'unter 2 min' 'ChargeLimit' ($null -ne $age -and $age -lt 120)

$away = $st -and $st.Away -eq $true
$nrText = if (-not $st) { 'unbekannt' } elseif ($away) { 'unterwegs (nicht im Heimnetz), sendet nicht' }
          elseif ($st.LastSendOk -eq $true) { 'erreichbar' } elseif ($st.LastSendOk -eq $false) { "Fehler: $($st.LastError)" } else { 'noch nicht gesendet' }
Row 'Node-RED' $nrText 'erreichbar' 'ChargeLimit' ($st -and ($away -or $st.LastSendOk -eq $true))
Row 'Grenzen' "aus bei $max %, an bei $min %" "aus bei $max %, an bei $min %" 'ChargeLimit'

Add-Type -AssemblyName System.Windows.Forms
$ps = [System.Windows.Forms.SystemInformation]::PowerStatus
$pct = [int][math]::Round($ps.BatteryLifePercent * 100)
$src = switch ([string]$ps.PowerLineStatus) { 'Online' { 'Netz' } 'Offline' { 'Akku' } default { 'unbekannt' } }
$charging = ([int]$ps.BatteryChargeStatus -band 8) -ne 0
Row 'Akkustand' "$pct %$(if ($charging) { ', lädt' })" "bis $max %" '' ($max -ge 100 -or $pct -le $max + 2)
Row 'Stromquelle' $src $src
if ($st) {
    $plug = if ($st.Want -eq 'off') { 'aus (Pause bis ' + $min + ' %)' } else { 'an' }
    if ($st.PlugReported -and $st.PlugReported -ne $st.Want) { $plug += " (Node-RED meldet: $($st.PlugReported))" }
    Row 'Steckdose (Soll des Agenten)' $plug $plug
}

Emit "Konfiguration: $(if ($cfg) { "Node-RED $($cfg.NodeRedUrl), Token $(if ($cfg.Token) { 'gesetzt' } else { 'keiner' }), Abfrage alle $($cfg.PollSeconds) s, Heartbeat alle $($cfg.HeartbeatSeconds) s, Heimnetz $(if ($cfg.HomeNetwork) { $cfg.HomeNetwork } else { 'keine Pruefung' })" } else { 'nicht lesbar (nicht installiert oder ohne Administratorrechte)' })"
if ($st) { Emit "Agent: Version $($st.Agent), PID $($st.Pid), letzte Meldung an Node-RED $($st.LastSend)" }
if ($task) {
    $ti = Get-ScheduledTaskInfo -InputObject $task
    Emit "Aufgabe: letzter Start $($ti.LastRunTime), Ergebnis 0x$('{0:X}' -f $ti.LastTaskResult)"
}
Emit ''; Emit '== Letzte Protokollzeilen =='
if (-not $AsJson) { Get-Content $logFile -Tail 20 -Encoding UTF8 }

if (-not $AsJson) { return }

# --- JSON ---
$r = @($rows | Where-Object { $_.Measure -eq 'ChargeLimit' })
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$note = if (-not $task) { 'nicht installiert' } elseif ($away) { 'unterwegs: lädt normal, keine Steckdose zu schalten' }
        elseif ($st -and $st.LastSendOk -eq $false) { 'Node-RED nicht erreichbar, Steckdose wird nicht geschaltet' } else { '' }
[pscustomobject]@{
    Fix = 'charge'; Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); StateFile = [bool]$st
    Measures = @([pscustomobject]@{
        Id = 'ChargeLimit'; Active = (@($r | Where-Object { -not $_.Ok }).Count -eq 0); Present = $true
        CanRevert = [bool]$task; RebootPending = $false; Note = $note
        Details = @($r | Select-Object Name, Current, Target, Ok); Params = @{ MaxPercent = $max; MinPercent = $min }
    })
    Info = @($rows | Where-Object { -not $_.Measure } | Select-Object Name, Current, Target, Ok)
    Diagnostics = $diag.ToArray(); Log = @(Get-LogTail $logFile 30)
} | ConvertTo-Json -Depth 6
