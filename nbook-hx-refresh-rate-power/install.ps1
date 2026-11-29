# Installs the refresh rate fix: protected folder C:\ProgramData\NbookHxRefreshRate + scheduled tasks in
# \NbookHxRefreshRate\ that run as the logged-on user (not elevated).
# Run as administrator.  Uninstall: uninstall.ps1
param(
    [string]$AcHz = 'max',   # mains: 'max' = highest rate offered, or a number such as 120
    [int]$DcHz = 60,         # battery
    [string]$User            # default: user logged on at the console
)
$ErrorActionPreference = 'Stop'
$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$dst = 'C:\ProgramData\NbookHxRefreshRate'
$taskPath = '\NbookHxRefreshRate\'
if ($AcHz -ne 'max' -and $AcHz -notmatch '^\d+$') { throw "AcHz muss 'max' oder eine Zahl sein" }

if (-not $User) { $User = (Get-CimInstance Win32_ComputerSystem).UserName }
if (-not $User) { throw 'Kein angemeldeter Benutzer gefunden, bitte -User DOMAIN\Name angeben' }
$sid = (New-Object System.Security.Principal.NTAccount $User).Translate([System.Security.Principal.SecurityIdentifier]).Value

New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item (Join-Path $src 'refresh-rate-power.ps1') $dst -Force

# Only SYSTEM and Administrators may modify the folder; users may read and execute.
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
$none = [System.Security.AccessControl.PropagationFlags]::None
foreach ($s in 'S-1-5-18', 'S-1-5-32-544') {
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier $s), 'FullControl', $inh, $none, 'Allow')))
}
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'ReadAndExecute', $inh, $none, 'Allow')))
$acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
Set-Acl -Path $dst -AclObject $acl
Get-ChildItem $dst | ForEach-Object { $a = Get-Acl $_.FullName; $a.SetAccessRuleProtection($false, $false); Set-Acl $_.FullName $a }

function Get-EventTrigger([string]$provider, [int]$id) {
    $q = "<QueryList><Query Id=`"0`" Path=`"System`"><Select Path=`"System`">*[System[Provider[@Name='$provider'] and EventID=$id]]</Select></Query></QueryList>"
    "<EventTrigger><Enabled>true</Enabled><Subscription>$([System.Security.SecurityElement]::Escape($q))</Subscription></EventTrigger>"
}
# One task per trigger, so the log shows what started the check.
$tasks = [ordered]@{
    'Anmeldung'  = "<LogonTrigger><Enabled>true</Enabled><UserId>$sid</UserId><Delay>PT5S</Delay></LogonTrigger>"
    'Entsperren' = "<SessionStateChangeTrigger><Enabled>true</Enabled><StateChange>SessionUnlock</StateChange><UserId>$sid</UserId></SessionStateChangeTrigger>"
    'Stromquelle-KP105' = Get-EventTrigger 'Microsoft-Windows-Kernel-Power' 105
    'Aufwachen-KP507'   = Get-EventTrigger 'Microsoft-Windows-Kernel-Power' 507
    'Aufwachen-PT1'     = Get-EventTrigger 'Microsoft-Windows-Power-Troubleshooter' 1
}

# conhost --headless: no console window flashes up (also with Windows Terminal as default terminal).
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
foreach ($name in $tasks.Keys) {
    $taskArgs = "--headless $ps -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dst\refresh-rate-power.ps1`" -Trigger $name -AcHz $AcHz -DcHz $DcHz"
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Setzt die Bildwiederholrate des internen Displays je nach Stromquelle (Akku $DcHz Hz, Netz $AcHz). Nur wenn sie abweicht. Protokoll: %LOCALAPPDATA%\NbookHxRefreshRate\refresh-rate.log</Description></RegistrationInfo>
  <Triggers>$($tasks[$name])</Triggers>
  <Principals><Principal id="Author"><UserId>$sid</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>Queue</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>false</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT3M</ExecutionTimeLimit>
    <Priority>5</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>C:\Windows\System32\conhost.exe</Command>
      <Arguments>$([System.Security.SecurityElement]::Escape($taskArgs))</Arguments>
    </Exec>
  </Actions>
</Task>
"@
    Register-ScheduledTask -TaskPath $taskPath -TaskName $name -Xml $xml -Force | Out-Null
}

"Aufgaben in ${taskPath} (Benutzer $User, nicht erhoeht):"
Get-ScheduledTask -TaskPath $taskPath | ForEach-Object { "  {0}: {1}" -f $_.TaskName, $_.State }
"Ordner: $dst"
(Get-Acl $dst).Access | ForEach-Object { "  {0}: {1}" -f $_.IdentityReference, $_.FileSystemRights }
"Probelauf: Start-ScheduledTask -TaskPath '$taskPath' -TaskName Anmeldung"
