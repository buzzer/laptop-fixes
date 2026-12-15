# Installs the charge limit: folder C:\ProgramData\NbookHxChargeLimit (agent, config, state, log) and the scheduled
# task \NbookHxChargeLimit\Agent (SYSTEM, starts at boot and runs until shutdown). Starts the agent right away.
# Run as administrator. Running it again changes the limits and keeps the token.  Uninstall: uninstall.ps1
param(
    [int]$MaxPercent = 80,       # plug off at this level (100 = no limit)
    [int]$MinPercent = 75,       # plug on again at this level
    [string]$NodeRedUrl,         # default: value of the existing config, else https://nr.home.rockel.cc/nbook-hx/charge
    [string]$Token,              # shared secret for Node-RED (header X-Nbook-Token); default: keep or generate; 'none' = without
    [string]$HomeNetwork         # send only if the Node-RED host resolves into this network; default: keep, else
                                 # 192.168.66.0/24; 'none' = always send
)
$ErrorActionPreference = 'Stop'
$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$dst = 'C:\ProgramData\NbookHxChargeLimit'
$cfgFile = Join-Path $dst 'config.json'
$taskPath = '\NbookHxChargeLimit\'
$taskName = 'Agent'

if ($MaxPercent -lt 50 -or $MaxPercent -gt 100) { throw 'MaxPercent muss zwischen 50 und 100 liegen' }
if ($MinPercent -lt 20 -or $MinPercent -ge $MaxPercent) { throw 'MinPercent muss mindestens 20 und kleiner als MaxPercent sein' }

$old = $null
if (Test-Path $cfgFile) { try { $old = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
if (-not $NodeRedUrl) { $NodeRedUrl = if ($old -and $old.NodeRedUrl) { [string]$old.NodeRedUrl } else { 'https://nr.home.rockel.cc/nbook-hx/charge' } }
if ($NodeRedUrl -notmatch '^https?://') { throw "NodeRedUrl muss mit http:// oder https:// beginnen: $NodeRedUrl" }
if ($HomeNetwork -eq 'none') { $HomeNetwork = '' }
elseif (-not $HomeNetwork) {
    $HomeNetwork = if ($old -and $null -ne $old.PSObject.Properties['HomeNetwork']) { [string]$old.HomeNetwork } else { '192.168.66.0/24' }
}
if ($HomeNetwork -and $HomeNetwork -notmatch '^\d+\.\d+\.\d+\.\d+/\d+$') { throw "HomeNetwork muss die Form a.b.c.d/n haben: $HomeNetwork" }
$newToken = $false
if ($Token -eq 'none') { $Token = '' }
elseif (-not $Token) {
    if ($old -and $null -ne $old.Token) { $Token = [string]$old.Token }
    else {
        $bytes = New-Object byte[] 18
        [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
        $Token = [Convert]::ToBase64String($bytes) -replace '[+/=]', 'x'
        $newToken = $true
    }
}

# Stop a running agent so that the new script version is used.
$existing = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction SilentlyContinue
if ($existing) { Stop-ScheduledTask -InputObject $existing -ErrorAction SilentlyContinue }

New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item (Join-Path $src 'charge-limit.ps1') $dst -Force

# Folder: SYSTEM and Administrators may modify, users may read (the refresh rate fix reads state.json as the user).
$inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
$none = [System.Security.AccessControl.PropagationFlags]::None
function New-Rule([string]$sid, [string]$rights, $inherit) {
    New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier $sid), $rights, $inherit, $none, 'Allow')
}
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
foreach ($s in 'S-1-5-18', 'S-1-5-32-544') { $acl.AddAccessRule((New-Rule $s 'FullControl' $inh)) }
$acl.AddAccessRule((New-Rule 'S-1-5-32-545' 'ReadAndExecute' $inh))
$acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
Set-Acl -Path $dst -AclObject $acl
Get-ChildItem $dst | ForEach-Object { $a = Get-Acl $_.FullName; $a.SetAccessRuleProtection($false, $false); Set-Acl $_.FullName $a }

# Config holds the token: only SYSTEM and Administrators may read it.
[ordered]@{
    NodeRedUrl = $NodeRedUrl; Token = $Token; MaxPercent = $MaxPercent; MinPercent = $MinPercent
    PollSeconds = 20; HeartbeatSeconds = 60; HomeNetwork = $HomeNetwork
} | ConvertTo-Json | Set-Content -Path $cfgFile -Encoding UTF8
$facl = New-Object System.Security.AccessControl.FileSecurity
$facl.SetAccessRuleProtection($true, $false)
foreach ($s in 'S-1-5-18', 'S-1-5-32-544') { $facl.AddAccessRule((New-Rule $s 'FullControl' ([System.Security.AccessControl.InheritanceFlags]::None))) }
$facl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
Set-Acl -Path $cfgFile -AclObject $facl

$taskArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst\charge-limit.ps1`""
$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Ladegrenze ueber Node-RED: Steckdose aus bei $MaxPercent %, an bei $MinPercent %. Konfiguration und Protokoll: $dst</Description></RegistrationInfo>
  <Triggers>
    <BootTrigger><Enabled>true</Enabled><Delay>PT30S</Delay></BootTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RestartOnFailure><Interval>PT1M</Interval><Count>999</Count></RestartOnFailure>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe</Command>
      <Arguments>$([System.Security.SecurityElement]::Escape($taskArgs))</Arguments>
    </Exec>
  </Actions>
</Task>
"@
Register-ScheduledTask -TaskPath $taskPath -TaskName $taskName -Xml $xml -Force | Out-Null
Start-ScheduledTask -TaskPath $taskPath -TaskName $taskName
Start-Sleep -Seconds 3

$t = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName
"Aufgabe ${taskPath}${taskName}: $($t.State), Ausfuehrung als $($t.Principal.UserId)"
"Grenzen: Steckdose aus bei $MaxPercent %, an bei $MinPercent %$(if ($MaxPercent -ge 100) { ' (keine Grenze, Steckdose bleibt an)' })"
"Node-RED: $NodeRedUrl$(if ($HomeNetwork) { " (nur im Heimnetz $HomeNetwork)" } else { ' (immer)' })"
if ($newToken) { "Neuer Token fuer Node-RED (Umgebungsvariable TOKEN im Flow): $Token" }
elseif ($Token -and $PSBoundParameters.ContainsKey('Token')) { "Token: aus -Token uebernommen (steht in $cfgFile, nur fuer Administratoren lesbar)" }
elseif ($Token) { "Token: unveraendert aus der bestehenden Konfiguration (steht in $cfgFile, nur fuer Administratoren lesbar)" }
else { 'Token: keiner (Node-RED prueft nichts)' }
"Ordner: $dst"
$log = Join-Path $dst 'charge-limit.log'
if (Test-Path $log) { 'Letzte Protokollzeilen:'; Get-Content $log -Tail 3 -Encoding UTF8 | ForEach-Object { "  $_" } }
