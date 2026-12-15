# Removes the charge limit (scheduled task \NbookHxChargeLimit\Agent and C:\ProgramData\NbookHxChargeLimit).
# Run as administrator. Tells Node-RED once more to switch the plug on, so the laptop is not left without mains.
# config.json (Node-RED URL, token, limits) stays: the token must match TOKEN in Node-RED, and a new install would
# otherwise generate a different one. -RemoveConfig deletes the whole folder including the token.
param([switch]$KeepPlugState, [switch]$RemoveConfig)
$taskPath = '\NbookHxChargeLimit\'
$dst = 'C:\ProgramData\NbookHxChargeLimit'
Get-ScheduledTask -TaskPath $taskPath -ErrorAction SilentlyContinue | ForEach-Object {
    Stop-ScheduledTask -InputObject $_ -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -InputObject $_ -Confirm:$false
}
try {
    $svc = New-Object -ComObject Schedule.Service; $svc.Connect()
    $svc.GetFolder('\').DeleteFolder('NbookHxChargeLimit', 0)
} catch { }

if (-not $KeepPlugState) {
    try {
        $cfg = Get-Content (Join-Path $dst 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $headers = @{}; if ($cfg.Token) { $headers['X-Nbook-Token'] = [string]$cfg.Token }
        $body = @{ host = $env:COMPUTERNAME; want = 'on'; final = $true } | ConvertTo-Json -Compress
        Invoke-RestMethod -Uri $cfg.NodeRedUrl -Method Post -Body $body -ContentType 'application/json' -Headers $headers -TimeoutSec 5 -UseBasicParsing | Out-Null
        'Node-RED: Steckdose an'
    } catch { "Node-RED nicht erreicht ($($_.Exception.Message)); Steckdose ggf. von Hand einschalten" }
}

if ($RemoveConfig) { Remove-Item $dst -Recurse -Force -ErrorAction SilentlyContinue }
else { Get-ChildItem $dst -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'config.json' } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
"Ladegrenze entfernt (Aufgaben: $(@(Get-ScheduledTask -TaskPath $taskPath -ErrorAction SilentlyContinue).Count), Konfiguration mit Token behalten: $(Test-Path (Join-Path $dst 'config.json')))"
if (Test-Path (Join-Path $dst 'config.json')) { 'Ein erneutes install.ps1 verwendet denselben Token. Ganz loeschen: uninstall.ps1 -RemoveConfig' }
