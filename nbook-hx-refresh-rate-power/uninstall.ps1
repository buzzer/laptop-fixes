# Removes the refresh rate fix (scheduled tasks in \NbookHxRefreshRate\ and C:\ProgramData\NbookHxRefreshRate).
# Run as administrator. The display keeps its current refresh rate; the user's log stays unless -RemoveLog.
param([switch]$RemoveLog)
$taskPath = '\NbookHxRefreshRate\'
Get-ScheduledTask -TaskPath $taskPath -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false
try {
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    $svc.GetFolder('\').DeleteFolder('NbookHxRefreshRate', 0)
} catch { }
Remove-Item 'C:\ProgramData\NbookHxRefreshRate' -Recurse -Force -ErrorAction SilentlyContinue
if ($RemoveLog) { Remove-Item (Join-Path $env:LOCALAPPDATA 'NbookHxRefreshRate') -Recurse -Force -ErrorAction SilentlyContinue }
"Refresh-Rate-Fix entfernt (Aufgaben: $(@(Get-ScheduledTask -TaskPath $taskPath -ErrorAction SilentlyContinue).Count), Ordner vorhanden: $(Test-Path 'C:\ProgramData\NbookHxRefreshRate'))"
