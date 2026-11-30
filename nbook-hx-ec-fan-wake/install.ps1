# Installs the EC wake fix: protected folder C:\ProgramData\EcWakeFix + scheduled task "EC Wake Fix" (SYSTEM).
# Run as administrator.  Uninstall: uninstall.ps1
$ErrorActionPreference = 'Stop'
$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$dst = 'C:\ProgramData\EcWakeFix'
$taskName = 'EC Wake Fix'

if (-not (Get-Service PawnIO -ErrorAction SilentlyContinue)) { throw 'PawnIO ist nicht installiert (Voraussetzung, siehe README).' }
if (-not (Test-Path (Join-Path $src 'LpcACPIEC.bin'))) { throw 'LpcACPIEC.bin fehlt in diesem Ordner (siehe README).' }

New-Item -ItemType Directory -Force $dst | Out-Null
foreach ($f in 'ec-wake-fix.ps1', 'ec-pawnio.ps1', 'LpcACPIEC.bin') { Copy-Item (Join-Path $src $f) $dst -Force }

# Only SYSTEM and Administrators may modify the folder (the script runs as SYSTEM).
$acl = New-Object System.Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
$none = [System.Security.AccessControl.PropagationFlags]::None
foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier $sid), 'FullControl', $inh, $none, 'Allow')))
}
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'ReadAndExecute', $inh, $none, 'Allow')))
$acl.SetOwner((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
Set-Acl -Path $dst -AclObject $acl
Get-ChildItem $dst | ForEach-Object { $a = Get-Acl $_.FullName; $a.SetAccessRuleProtection($false, $false); Set-Acl $_.FullName $a }

$query = @"
<QueryList><Query Id="0" Path="System">
<Select Path="System">*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=507]]</Select>
<Select Path="System">*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and EventID=1]]</Select>
</Query></QueryList>
"@
$queryEsc = [System.Security.SecurityElement]::Escape($query)
$xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Holt nach dem Aufwachen die Lueftersteuerung des EC zurueck (ACPI _REG nachholen: EC[0x40]=0x11, Befehl 0x86). Nur wenn EC[0x40]=0x00. Protokoll: $dst\ec-wake-fix.log</Description></RegistrationInfo>
  <Triggers>
    <EventTrigger><Enabled>true</Enabled><Subscription>$queryEsc</Subscription></EventTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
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
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Priority>4</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "$dst\ec-wake-fix.ps1"</Arguments>
    </Exec>
  </Actions>
</Task>
"@
Register-ScheduledTask -TaskName $taskName -Xml $xml -Force | Out-Null
$t = Get-ScheduledTask -TaskName $taskName
"Aufgabe '$taskName': $($t.State), Ausfuehrung als $($t.Principal.UserId)"
"Ordner: $dst"
(Get-Acl $dst).Access | ForEach-Object { "  {0}: {1}" -f $_.IdentityReference, $_.FileSystemRights }
