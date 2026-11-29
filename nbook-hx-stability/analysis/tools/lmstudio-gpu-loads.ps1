# Lists LM Studio model loads with GPU offload layers and context length from main.log,
# to correlate them with crash times (crash-timeline.ps1).
#   powershell -ExecutionPolicy Bypass -File .\lmstudio-gpu-loads.ps1 -Days 7
param(
    [string]$Log = "$env:APPDATA\LM Studio\logs\main.log",
    [int]$Days = 7
)
if (-not (Test-Path $Log)) { throw "LM-Studio-Log nicht gefunden: $Log" }
$since = (Get-Date).AddDays(-$Days)
Select-String -Path $Log -Pattern "^\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\.\d+\].*raw num offload layers '([^']+)' and context length '(\d+)'" | ForEach-Object {
    $t = [datetime]::ParseExact($_.Matches[0].Groups[1].Value, 'yyyy-MM-dd HH:mm:ss', $null)
    if ($t -ge $since) {
        $layers = $_.Matches[0].Groups[2].Value
        $gpu = if ($layers -eq '0') { 'nur CPU' } else { 'GPU' }
        '{0:dd.MM.yyyy HH:mm:ss}  GPU-Schichten={1,-4} Kontext={2,-7} {3}' -f $t, $layers, $_.Matches[0].Groups[3].Value, $gpu
    }
}
