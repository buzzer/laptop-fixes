# Read-only: compares Storport 557 ("IO took more than 30000 ms") with the last resume before each event.
# If WaitDuration equals the time since the last resume, the event is a bookkeeping artifact of sleep/hibernate,
# not a real SSD stall. Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\storport-wait-vs-resume.ps1 -Days 10
param([int]$Days = 10)
$since = (Get-Date).AddDays(-$Days)
$sp = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Storage-Storport/Operational'; Id = 557; StartTime = $since } -ErrorAction SilentlyContinue)
$pw = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since } -ErrorAction SilentlyContinue |
    Where-Object { ($_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' -and $_.Id -in 507, 107) -or ($_.ProviderName -eq 'Microsoft-Windows-Kernel-General' -and $_.Id -eq 12) } | Sort-Object TimeCreated)
if (-not $sp) { 'Keine Storport-557-Ereignisse.'; return }
$rows = foreach ($e in $sp) {
    $d = @{}; ([xml]$e.ToXml()).Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
    $prev = $pw | Where-Object { $_.TimeCreated -le $e.TimeCreated } | Select-Object -Last 1
    $since_s = if ($prev) { [int64]($e.TimeCreated - $prev.TimeCreated).TotalSeconds } else { -1 }
    [pscustomobject]@{
        Zeit = $e.TimeCreated; Req_ms = [int64]$d.RequestDuration_ms; Wait_s = [int64]([int64]$d.WaitDuration_ms / 1000)
        Befehl = $d.Command; SeitAufwachen_s = $since_s
        Ereignis = if ($prev) { '{0} {1}' -f ($prev.ProviderName -replace 'Microsoft-Windows-', ''), $prev.Id } else { '' }
    }
}
$groups = $rows | Group-Object { $_.Zeit.ToString('yyyy-MM-dd HH:mm') }
$match = 0
foreach ($g in $groups) {
    $r = $g.Group | Sort-Object Wait_s -Descending | Select-Object -First 1
    $ok = ($r.Req_ms -le 100 -and $r.SeitAufwachen_s -ge 0 -and [math]::Abs($r.Wait_s - $r.SeitAufwachen_s) -le 25)
    if ($ok) { $match++ }
    '{0}  n={1,-3} Wait={2,7}s Req={3,9}ms  seit Aufwachen/Start {4,7}s ({5})  {6}' -f $g.Name, $g.Count, $r.Wait_s, $r.Req_ms, $r.SeitAufwachen_s, $r.Ereignis, $(if ($ok) { '-> Artefakt' } else { '' })
}
''
"Gruppen: $($groups.Count), davon Wartezeit = Zeit seit Aufwachen (+-25 s): $match"
