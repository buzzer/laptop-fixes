# Read-only crash timeline: unexpected restarts (with bugcheck code), bluescreens, dumps, GPU watchdog reports
# and NVMe IO stalls. Run as administrator for LiveKernelReports and the Storport log.
#   powershell -ExecutionPolicy Bypass -File .\crash-timeline.ps1 -Days 14
param([int]$Days = 14)
$ErrorActionPreference = 'SilentlyContinue'
$since = (Get-Date).AddDays(-$Days)

'== Unerwartete Neustarts (Kernel-Power 41) =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } | ForEach-Object {
    $d = @{}; ([xml]$_.ToXml()).Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
    $bc = [int64]$d.BugcheckCode
    $kind = if ($bc -ne 0) { 'Bluescreen' } elseif ($d.LongPowerButtonPressDetected -eq 'true') { 'Einschaltknopf lang gedrueckt' } else { 'harter Reset/Einfrieren' }
    '{0:dd.MM.yyyy HH:mm:ss}  Bugcheck=0x{1:x}  P1={2}  ConnectedStandby={3}  -> {4}' -f $_.TimeCreated, $bc, $d.BugcheckParameter1, $d.ConnectedStandbyInProgress, $kind
}

'', '== Bluescreens (WER 1001) =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } |
    ForEach-Object { '{0:dd.MM.yyyy HH:mm:ss}  {1}' -f $_.TimeCreated, (($_.Message -replace '\s+', ' ') -replace '^.*?(0x[0-9a-fA-F]{8} \([^)]*\)).*$', '$1') }

'', '== Abbilder =='
Get-Item 'C:\Windows\MEMORY.DMP' -Force | ForEach-Object { '{0}  {1:N2} GB  {2:dd.MM.yyyy HH:mm}' -f $_.FullName, ($_.Length / 1GB), $_.LastWriteTime }
Get-ChildItem 'C:\Windows\Minidump' -File -Force | Sort-Object LastWriteTime -Descending | Select-Object -First 5 | ForEach-Object { '{0}  {1:dd.MM.yyyy HH:mm}' -f $_.FullName, $_.LastWriteTime }
Get-ChildItem 'C:\Windows\LiveKernelReports' -Recurse -File -Force | Where-Object { $_.LastWriteTime -gt $since } |
    Sort-Object LastWriteTime | ForEach-Object { '{0}  {1:dd.MM.yyyy HH:mm}' -f $_.FullName, $_.LastWriteTime }

'', '== SSD: IO ueber 30 s (Storport 557) und Warteschlange voll (554) =='
Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Storage-Storport/Operational'; Id = 554, 557; StartTime = $since } |
    Group-Object { $_.TimeCreated.ToString('dd.MM.yyyy HH:mm') } | ForEach-Object { '{0}  {1} Ereignisse' -f $_.Name, $_.Count }

'', '== Dateisystem/Registrierung (Ntfs 55, Kernel-General 6) =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since } | Where-Object { ($_.ProviderName -eq 'Ntfs' -and $_.Id -eq 55) -or ($_.ProviderName -eq 'Microsoft-Windows-Kernel-General' -and $_.Id -eq 6) } |
    ForEach-Object { '{0:dd.MM.yyyy HH:mm:ss}  {1} {2}' -f $_.TimeCreated, $_.ProviderName, $_.Id }

'', '== Standby/Ruhezustand =='
Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $since } |
    Where-Object { ($_.ProviderName -eq 'Microsoft-Windows-Kernel-Power' -and $_.Id -in 42, 506, 507) -or ($_.ProviderName -eq 'Microsoft-Windows-Kernel-Boot' -and $_.Id -eq 27) } |
    Sort-Object TimeCreated | Select-Object -Last 30 | ForEach-Object { '{0:dd.MM.yyyy HH:mm:ss}  {1} {2}  {3}' -f $_.TimeCreated, ($_.ProviderName -replace 'Microsoft-Windows-', ''), $_.Id, (($_.Message -replace '\s+', ' ')[0..80] -join '') }
