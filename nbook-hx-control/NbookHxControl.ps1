# Nbook HX Control: one window that shows and switches all fixes in this repository.
# The app has no check or switch logic of its own. It only calls the scripts of the individual fixes:
#   state: <fix>\status.ps1 -AsJson    on: apply.ps1 -Measures X / install.ps1    off: uninstall.ps1 [-Measures X]
# Start: double-click start.cmd (the app elevates itself via UAC), or
#   powershell -ExecutionPolicy Bypass -File .\NbookHxControl.ps1
#   powershell -ExecutionPolicy Bypass -File .\NbookHxControl.ps1 -NoShow   # self-test without window and without elevation
#   ... -NoShow -Theme dark -Screenshot C:\Temp\app.png                     # self-test that also renders the UI to a PNG
# -Theme auto (default) follows the Windows app mode (light/dark) and switches while running.
# Target: Windows PowerShell 5.1 + WPF. This file is saved as UTF-8 with BOM (German UI texts with umlauts).
param(
    [switch]$NoShow,
    [ValidateSet('auto', 'light', 'dark')][string]$Theme = 'auto',
    [string]$Screenshot
)

$ErrorActionPreference = 'Stop'

# --- elevation: restart elevated and end this instance (not for the self-test) ---
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $NoShow -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Theme $Theme"
    } catch { }   # UAC prompt declined: end silently
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Native helpers: dark title bar (DWM) and the taskbar identity of this process.
if (-not ('NbookHxNative' -as [type])) {
    try {
        Add-Type -Namespace '' -Name NbookHxNative -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);
'@
    } catch { }
}
# Same AppUserModelID as the Start menu shortcut (install-shortcut.ps1): the taskbar then shows the window under the
# pinned app icon instead of a separate PowerShell button. Must be set before the first window is created.
$AppId = 'NbookHx.Control'
if (-not $NoShow -and ('NbookHxNative' -as [type])) { [void][NbookHxNative]::SetCurrentProcessExplicitAppUserModelID($AppId) }

# The window runs from a hidden console: show every unexpected error instead of disappearing silently.
trap {
    $msg = "Unerwarteter Fehler:`n$($_.Exception.Message)`n$($_.InvocationInfo.PositionMessage)"
    if ($NoShow) { [Console]::Error.WriteLine($msg); exit 1 }
    [void][System.Windows.MessageBox]::Show($msg, 'Nbook HX Control', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error)
    exit 1
}

# --- global app state (global so that button closures and timer handlers can reach it) ---
$global:App = @{
    RepoRoot = Split-Path -Parent $PSScriptRoot
    Queue    = New-Object System.Collections.Concurrent.ConcurrentQueue[string]
    Job      = $null
    Status   = @{}          # fix -> @{ Data = <parsed JSON> } or @{ Error = <text> }
    Ctl      = @{}          # named XAML elements
    Built    = New-Object System.Collections.Generic.List[string]   # summary of the last panel build (self-test)
    Theme    = $Theme       # auto | light | dark
    Dark     = $null        # theme currently applied
    Ticks    = 0
    Counts   = $null        # option counter of the last panel build (self-test)
    # Live fan display: fan-monitor.ps1 runs as a child process in its own runspace and writes JSON lines to Queue.
    Fan      = @{
        Queue   = New-Object System.Collections.Concurrent.ConcurrentQueue[string]
        PS      = $null          # runspace running the child process
        Handle  = $null
        Event   = $null          # EventWaitHandle that tells the child to stop
        Runs    = 0              # counter for unique event names
        Enabled = $true          # state of the "Live" check box
        Ended   = $false         # child ended on its own (no automatic restart)
        Resume  = $false         # restart after an action on EcWakeFix
        Last    = $null          # last parsed sample (PSCustomObject)
        Text    = $null          # TextBlock in the fan group (recreated by Build-Measures)
        Check   = $null          # CheckBox "Live"
        Orphans = New-Object System.Collections.Generic.List[object]   # runspaces that did not stop in time
    }
}

# Color palettes, applied as window resources; all styles use them via DynamicResource.
# Light keeps the status colors from the plan; dark uses brighter variants that read well on dark gray.
$global:App.Palettes = @{
    light = @{
        Bg = '#F3F3F3'; Panel = '#FFFFFF'; Fg = '#1A1A1A'; Sub = '#5C5C5C'; Border = '#D5D5D5'; Ctrl = '#FBFBFB'
        CtrlHover = '#E9E9E9'; InputBg = '#FFFFFF'; Thumb = '#B5B5B5'; Error = '#C42B1C'
        DotOn = '#2E9E44'; DotPending = '#E0A800'; DotOff = '#9A9A9A'; DotNone = '#D6D6D6'; AccentFallback = '#0067C0'
    }
    dark = @{
        Bg = '#1F1F1F'; Panel = '#2B2B2B'; Fg = '#EDEDED'; Sub = '#A6A6A6'; Border = '#3D3D3D'; Ctrl = '#373737'
        CtrlHover = '#404040'; InputBg = '#1B1B1B'; Thumb = '#5A5A5A'; Error = '#FF7B72'
        DotOn = '#3FB950'; DotPending = '#E3B341'; DotOff = '#7A7A7A'; DotNone = '#454545'; AccentFallback = '#4CC2FF'
    }
}

# Status script per fix, in the order the diagnostics are shown.
$global:App.StatusScripts = [ordered]@{
    ec        = 'nbook-hx-ec-fan-wake\status.ps1'
    refresh   = 'nbook-hx-refresh-rate-power\status.ps1'
    charge    = 'nbook-hx-charge-limit\status.ps1'
    power     = 'nbook-hx-power-settings\status.ps1'
    stability = 'nbook-hx-stability\status.ps1'
}
$global:App.FixTitles = @{ ec = 'Lüfter nach dem Aufwachen'; refresh = 'Bildwiederholrate'; charge = 'Akku-Ladegrenze'; power = 'Energie'; stability = 'Stabilität' }
$global:App.Groups = @(
    @{ Name = 'Lüfter nach dem Aufwachen'; Fix = 'ec' }
    @{ Name = 'Bildwiederholrate'; Fix = 'refresh' }
    @{ Name = 'Akku-Ladegrenze'; Fix = 'charge' }
    @{ Name = 'Energie'; Fix = 'power' }
    @{ Name = 'Stabilität'; Fix = 'stability' }
    @{ Name = 'Stabilität (optional)'; Fix = 'stability' }
)

# --- measure catalog: on/off = script relative to the repo root plus arguments ---
function New-Def([string]$group, [string]$id, [string]$name, [string]$on, [string]$onArgs, [string]$off, [string]$offArgs,
                 [bool]$reboot, [bool]$optional, [string]$tip, [object[]]$params = @(), [string]$confirmOn = '', [string]$confirmOff = '') {
    @{ Group = $group; Id = $id; Name = $name; On = $on; OnArgs = $onArgs; Off = $off; OffArgs = $offArgs; Reboot = $reboot
       Optional = $optional; Tip = $tip; Params = $params; ConfirmOn = $confirmOn; ConfirmOff = $confirmOff }
}
function New-Param([string]$key, [string]$label, [string]$kind, [string]$default) { @{ Key = $key; Label = $label; Kind = $kind; Default = $default } }
function New-StabilityDef([string]$group, [string]$id, [string]$name, [bool]$reboot, [bool]$optional, [string]$tip, [string]$confirmOn = '', [string]$confirmOff = '') {
    New-Def $group $id $name 'nbook-hx-stability\apply.ps1' "-Measures $id" 'nbook-hx-stability\uninstall.ps1' "-Measures $id" $reboot $optional $tip @() $confirmOn $confirmOff
}
$ec = 'nbook-hx-ec-fan-wake'; $rr = 'nbook-hx-refresh-rate-power'; $pw = 'nbook-hx-power-settings'; $cl = 'nbook-hx-charge-limit'
$global:App.Catalog = @(
    New-Def 'Lüfter nach dem Aufwachen' 'EcWakeFix' 'EC Wake Fix (Lüfterkurve nach Standby zurückholen)' "$ec\install.ps1" '' "$ec\uninstall.ps1" '' $false $false `
        'Aufgabe, die nach dem Aufwachen die Lüftersteuerung des Embedded Controllers zurückholt, wenn sie hängt.'
    New-Def 'Bildwiederholrate' 'RefreshRate' '60 Hz auf Akku / volle Rate am Netz' "$rr\install.ps1" '' "$rr\uninstall.ps1" '' $false $false `
        'Setzt das interne Display je nach Stromquelle auf die Soll-Bildwiederholrate (bei Anmeldung, Entsperren, Aufwachen und Wechsel der Stromquelle).' `
        @((New-Param 'AcHz' 'Netz Hz' 'achz' 'max'), (New-Param 'DcHz' 'Akku Hz' 'hz' '60'))
    New-Def 'Akku-Ladegrenze' 'ChargeLimit' 'Laden begrenzen (Steckdose über Node-RED)' "$cl\install.ps1" '' "$cl\uninstall.ps1" '' $false $false `
        'Meldet den Akkustand an Node-RED; das schaltet die Steckdose des Netzteils bei der oberen Grenze aus und bei der unteren wieder an. 100 = keine Grenze (z. B. vor einer Reise).' `
        @((New-Param 'MaxPercent' 'aus bei %' 'pctmax' '80'), (New-Param 'MinPercent' 'an bei %' 'pctmin' '75'))
    New-Def 'Energie' 'NoModernStandby' 'Modern Standby aus' "$pw\apply.ps1" '-Measures NoModernStandby' "$pw\uninstall.ps1" '-Measures NoModernStandby' $true $false `
        'Bildschirm aus schickt das System nicht mehr in den Modern Standby, lange Aufgaben laufen weiter.' @() `
        'Ohne Modern Standby bleibt auf diesem Gerät nur der Ruhezustand (kein S3). Wirkt nach Neustart. Fortfahren?'
    New-Def 'Energie' 'DisplayTimeout' 'Bildschirm ausschalten nach' "$pw\apply.ps1" '-Measures DisplayTimeout' "$pw\uninstall.ps1" '-Measures DisplayTimeout' $false $false `
        'Zeit bis zum Ausschalten des Bildschirms in Minuten (0 = nie).' `
        @((New-Param 'DisplayAcMinutes' 'Netz min' 'min' '3'), (New-Param 'DisplayDcMinutes' 'Akku min' 'min' '3'))
    New-Def 'Energie' 'HibernateIdle' 'Ruhezustand nach' "$pw\apply.ps1" '-Measures HibernateIdle' "$pw\uninstall.ps1" '-Measures HibernateIdle' $false $false `
        'Zeit bis zum Ruhezustand bei Leerlauf in Minuten (0 = nie).' `
        @((New-Param 'HibernateAcMinutes' 'Netz min' 'min' '0'), (New-Param 'HibernateDcMinutes' 'Akku min' 'min' '30'))
    New-Def 'Energie' 'EnergySaver' 'Energiesparmodus ab Akkustand' "$pw\apply.ps1" '-Measures EnergySaver' "$pw\uninstall.ps1" '-Measures EnergySaver' $false $false `
        'Akkustand, ab dem Windows den Energiesparmodus einschaltet (dunkleres Display, gedrosselt). Unter der unteren Ladegrenze halten, sonst greift er in jeder Ladepause (0 = nie, 100 = immer auf Akku).' `
        @((New-Param 'EnergySaverDcPercent' 'Akku %' 'pct' '73'))
    New-Def 'Energie' 'UsbWake' 'Aufwachen durch Geräte aus (nur Power-Taste)' "$pw\apply.ps1" '-Measures UsbWake' "$pw\uninstall.ps1" '-Measures UsbWake' $false $false `
        'USB-LAN-Adapter, Fingerabdruckleser, Touchpad, USB4-Router und WLAN wecken den Laptop nicht mehr aus dem Ruhezustand. Die Power-Taste weckt weiterhin.'
    New-StabilityDef 'Stabilität' 'CrashDump' 'Kernel-Speicherabbild' $true $false 'Kernel-Abbild statt Minidump, lesbar mit WinDbg.'
    New-StabilityDef 'Stabilität' 'AmdUpdateTasks' 'AMD-Update-Aufgaben aus' $false $false 'Verhindert, dass AMD-Update-Aufgaben neuere Chipsatz- oder GPU-Treiber nachinstallieren.'
    New-StabilityDef 'Stabilität' 'GpioDriver' 'AMD-GPIO-Treiber 2.2.0.136 behalten' $true $false `
        'Entfernt neuere amdgpio2-Versionen; mit 2.2.0.137 gab es den Bluescreen 0x133 beim Aufwachen.' '' `
        'Damit wird die neuere amdgpio2-Version wieder installiert. Mit ihr gab es den Bluescreen 0x133 beim Aufwachen (GPIO-Interrupt-Sturm). Wirklich fortfahren?'
    New-StabilityDef 'Stabilität' 'SlateIndicator' 'Slate-Indikator (INT33D3) aus' $true $false 'Deaktiviert den Slate-Indikator am GPIO-Controller; danach kein Wechsel in den Tablet-Modus.'
    New-StabilityDef 'Stabilität' 'Inpoutx64' 'inpoutx64 dauerhaft deaktiviert' $false $false `
        'Generischer Port-Treiber, bekannt angreifbar; wird nicht mehr gebraucht (EC-Zugriff läuft über PawnIO).' '' `
        'inpoutx64 ist ein bekannt angreifbarer Treiber und wird nicht mehr gebraucht. Starttyp trotzdem zurücksetzen?'
    New-StabilityDef 'Stabilität (optional)' 'NvmeApst' 'NVMe-Energiesparzustände aus (laut Analyse nicht nötig)' $false $true `
        'Hält die NVMe-SSD aus den tiefen Energiesparzuständen; die Storport-Meldungen waren laut Analyse Artefakte des Aufwachens.'
    New-StabilityDef 'Stabilität (optional)' 'RodeConnect' 'RODE Connect Virtual Audio aus' $false $true 'Deaktiviert das virtuelle Audiogerät von RODE Connect; das USB-Mikrofon funktioniert weiter.'
    New-StabilityDef 'Stabilität (optional)' 'TdrDelay' 'GPU-Timeout 60 s (hier nicht wirksam)' $true $true `
        'Setzt TdrDelay und TdrDdiDelay auf 60 s; die GPU-Hänger traten trotzdem auf.' `
        'Laut Analyse hilft das hier nicht gegen die GPU-Hänger. Trotzdem setzen?'
    New-StabilityDef 'Stabilität (optional)' 'NoIdleSleep' 'Kein Energiesparen nach Leerlauf' $false $true 'Kein automatisches Energiesparen nach Leerlauf (Netz und Akku: nie).'
)

# --- background work: child processes run in their own runspace, the UI thread only polls ---
# Runs one script in a child powershell.exe; stdout lines go to the queue, the result is "EXIT:<code>".
$global:App.RunChild = {
    param([string]$cmd, $queue)
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    $psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe', "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand $enc"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()          # read stderr in parallel to avoid a pipe deadlock
    while ($null -ne ($line = $p.StandardOutput.ReadLine())) { if ($queue) { $queue.Enqueue($line) } else { $line } }
    $p.WaitForExit()
    foreach ($l in ($errTask.Result -split "`r?`n")) { if ($l -and $l -notmatch '^#< CLIXML') { if ($queue) { $queue.Enqueue("FEHLER: $l") } } }
    "EXIT:$($p.ExitCode)"
}
# Runs all status scripts in parallel; result is a hashtable fix -> @{ Out; Err; Exit }.
$global:App.StatusJob = {
    param($cmds)
    $procs = @{}
    foreach ($fix in @($cmds.Keys)) {
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmds[$fix]))
        $psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe', "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand $enc"
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $procs[$fix] = @{ P = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    }
    $result = @{}
    foreach ($fix in @($procs.Keys)) {
        $x = $procs[$fix]; $x.P.WaitForExit()
        $result[$fix] = @{ Out = $x.Out.Result; Err = $x.Err.Result; Exit = $x.P.ExitCode }
    }
    $result
}
# Runs fan-monitor.ps1 in a child powershell.exe; every stdout line (JSON) goes to the queue, stderr lines are
# appended as {"Error":"..."} once the child has ended.
$global:App.FanJob = {
    param([string]$cmd, $queue)
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    $psi = New-Object System.Diagnostics.ProcessStartInfo 'powershell.exe', "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand $enc"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()          # read stderr in parallel to avoid a pipe deadlock
    while ($null -ne ($line = $p.StandardOutput.ReadLine())) { if ($line.Trim()) { $queue.Enqueue($line) } }
    # If the child hangs on exit, kill it (it holds no driver state; mutexes are released by the OS).
    if (-not $p.WaitForExit(3000)) { try { $p.Kill() } catch { } }
    if ($errTask.Wait(1000)) {
        foreach ($l in ($errTask.Result -split "`r?`n")) {
            if ($l.Trim() -and $l -notmatch '^#< CLIXML') { $queue.Enqueue((@{ Error = $l.Trim() } | ConvertTo-Json -Compress)) }
        }
    }
}

# Command text for a child process; paths in single quotes with embedded quotes doubled.
function global:Get-ChildCommand([string]$rel, [string]$argText) {
    $path = (Join-Path $global:App.RepoRoot $rel) -replace "'", "''"
    "[Console]::OutputEncoding = [Text.Encoding]::UTF8; `$ProgressPreference = 'SilentlyContinue'; & '$path' $argText"
}
function global:Get-StatusCommands {
    $cmds = @{}
    foreach ($fix in $global:App.StatusScripts.Keys) { $cmds[$fix] = Get-ChildCommand $global:App.StatusScripts[$fix] '-AsJson' }
    $cmds
}

function global:Write-AppLog([string]$text) {
    $box = $global:App.Ctl.TxtLog
    $box.AppendText($text + "`r`n"); $box.ScrollToEnd()
}
function global:Show-AppMessage([string]$text, [string]$button = 'OK', [string]$icon = 'Information') {
    [System.Windows.MessageBox]::Show($global:App.Win, $text, 'Nbook HX Control',
        [System.Windows.MessageBoxButton]$button, [System.Windows.MessageBoxImage]$icon)
}
function global:Show-AppError($err) {
    $msg = "Fehler: $($err.Exception.Message)"
    if ($global:App.Ctl.TxtLog) { Write-AppLog $msg }
    [void](Show-AppMessage $msg 'OK' 'Error')
}
function global:Set-Busy([bool]$busy, [string]$text) {
    $global:App.Ctl.PanelMeasures.IsEnabled = -not $busy
    $global:App.Ctl.BtnRefresh.IsEnabled = -not $busy
    $global:App.Ctl.TxtStatus.Text = $text
}
function global:Start-AppJob([scriptblock]$sb, [object[]]$arguments, [scriptblock]$onDone, [string]$statusText) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($sb.ToString())
    foreach ($a in $arguments) { [void]$ps.AddArgument($a) }
    $h = $ps.BeginInvoke()
    $global:App.Job = @{ PS = $ps; Handle = $h; OnDone = $onDone }
    Set-Busy $true $statusText
}
# Timer tick on the UI thread: move queued output to the log, finish a completed job.
function global:Invoke-Tick {
    $job = $global:App.Job
    $done = $job -and $job.Handle.IsCompleted     # check before draining, so no output is left behind
    $line = $null
    $sb = New-Object System.Text.StringBuilder
    while ($global:App.Queue.TryDequeue([ref]$line)) { [void]$sb.AppendLine($line) }
    if ($sb.Length -gt 0) { $global:App.Ctl.TxtLog.AppendText($sb.ToString()); $global:App.Ctl.TxtLog.ScrollToEnd() }
    $global:App.Ticks++
    if ($global:App.Ticks % 10 -eq 0) { Update-ThemeFromSystem }   # every 2 s: follow light/dark changes in Windows
    Update-FanFromQueue
    if (-not $done) { return }
    $global:App.Job = $null
    $res = $null; $err = $null
    try { $res = $job.PS.EndInvoke($job.Handle) } catch { $err = $_.Exception.Message }
    if (-not $err -and $job.PS.Streams.Error.Count -gt 0) { $err = ($job.PS.Streams.Error | ForEach-Object { $_.ToString() }) -join '; ' }
    $job.PS.Dispose()
    Set-Busy $false 'Bereit'
    & $job.OnDone $res $err
}

# --- live fan display ---
# Starts fan-monitor.ps1 (only if the display is switched on and no monitor is running).
function global:Start-FanMonitor {
    $f = $global:App.Fan
    if (-not $f.Enabled -or $f.PS) { return }
    # A fresh event name per run, so a monitor that is still shutting down cannot be revived by a reset.
    $f.Runs++
    $name = "NbookHxFanStop_${PID}_$($f.Runs)"
    $f.Event = New-Object System.Threading.EventWaitHandle($false, 'ManualReset', $name)
    $f.Last = $null; $f.Ended = $false
    $line = $null; while ($f.Queue.TryDequeue([ref]$line)) { }
    $cmd = Get-ChildCommand 'nbook-hx-ec-fan-wake\fan-monitor.ps1' "-ParentPid $PID -StopEvent '$name'"
    $ps = [powershell]::Create()
    [void]$ps.AddScript($global:App.FanJob.ToString()); [void]$ps.AddArgument($cmd); [void]$ps.AddArgument($f.Queue)
    $f.Handle = $ps.BeginInvoke()
    $f.PS = $ps
    Update-FanText
}
# Tells the monitor to stop and waits up to $waitMs; a runspace that is still busy is disposed later in Invoke-Tick.
function global:Stop-FanMonitor([int]$waitMs = 3000) {
    $f = $global:App.Fan
    if ($f.PS) {
        if ($f.Event) { [void]$f.Event.Set() }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $f.Handle.IsCompleted -and $sw.ElapsedMilliseconds -lt $waitMs) { Start-Sleep -Milliseconds 50 }
        if ($f.Handle.IsCompleted) { $f.PS.Dispose() } else { $f.Orphans.Add($f.PS) }
    }
    if ($f.Event) { $f.Event.Dispose() }
    $f.PS = $null; $f.Handle = $null; $f.Event = $null; $f.Last = $null
    Update-FanText
}
# Called on every timer tick: reads the queued samples, cleans up finished runspaces, refreshes the text.
function global:Update-FanFromQueue {
    $f = $global:App.Fan
    $ended = $f.PS -and $f.Handle.IsCompleted       # check before draining, so no sample is left behind
    $changed = $false
    $line = $null
    while ($f.Queue.TryDequeue([ref]$line)) {
        $o = $null
        try { $o = $line | ConvertFrom-Json } catch { continue }
        if (-not $o -or $o.Busy) { continue }        # wake fix holds the EC: keep the last value
        $o | Add-Member -NotePropertyName Received -NotePropertyValue ([datetime]::Now) -Force
        $f.Last = $o; $changed = $true
    }
    for ($i = $f.Orphans.Count - 1; $i -ge 0; $i--) {
        $o = $f.Orphans[$i]
        if ($o.InvocationStateInfo.State -ne 'Running') { $o.Dispose(); $f.Orphans.RemoveAt($i) }
    }
    if ($ended) {
        # The monitor ended on its own (error, driver missing ...): no automatic restart; the check box restarts it.
        try { $f.PS.Dispose() } catch { }
        if ($f.Event) { $f.Event.Dispose() }
        $f.PS = $null; $f.Handle = $null; $f.Event = $null; $f.Ended = $true
        $changed = $true
    }
    if ($changed -or $global:App.Ticks % 5 -eq 0) { Update-FanText }
}
function global:Add-FanRun($tb, [string]$text, [string]$brushKey = '') {
    $r = New-Object System.Windows.Documents.Run $text
    if ($brushKey) { $r.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, $brushKey) }
    $tb.Inlines.Add($r)
}
# Sets the text of the fan row from the last sample; never rebuilds the panel.
function global:Update-FanText {
    $f = $global:App.Fan
    $tb = $f.Text
    if (-not $tb) { return }
    $tb.Inlines.Clear()
    $last = $f.Last
    if (-not $f.Enabled) { Add-FanRun $tb 'Live-Anzeige aus' 'Sub'; return }
    if ($last -and $last.Error) {
        $t = "Lüfterdrehzahl nicht lesbar: $($last.Error)"
        if ($f.Ended) { $t += ' (Live-Anzeige beendet)' }
        Add-FanRun $tb $t 'Error'; return
    }
    if ($f.Ended -and -not $last) { Add-FanRun $tb 'Live-Anzeige beendet' 'Sub'; return }
    if (-not $last) { Add-FanRun $tb 'Lüfterdrehzahl wird gelesen …' 'Sub'; return }
    $v = { param($x) if ($null -eq $x) { '?' } else { [string]$x } }
    Add-FanRun $tb ('Lüfter 1: {0} U/min · Lüfter 2: {1} U/min · EC-Temperatur {2} °C · EC-Regelung: ' -f (& $v $last.Rpm1), (& $v $last.Rpm2), (& $v $last.TempC))
    if ($null -eq $last.Reg40) { Add-FanRun $tb '?' }
    elseif ([int]$last.Reg40 -eq 0) { Add-FanRun $tb 'hängt (0x40 = 0x00)' 'Error' }
    else { Add-FanRun $tb 'normal' }
    $tail = " (Stand $($last.Time))"
    if (([datetime]::Now - $last.Received).TotalSeconds -gt 10) { $tail += ' – veraltet' }
    if ($f.Ended) { $tail += ' – Live-Anzeige beendet' }
    Add-FanRun $tb $tail 'Sub'
}

# --- parameters ---
function global:Test-ParamValue([string]$kind, [string]$v) {
    switch ($kind) {
        'min'  { return $v -match '^\d+$' }
        'achz' { return $v -eq 'max' -or $v -match '^\d+$' }
        'hz'   { return $v -match '^\d+$' -and [int]$v -gt 0 }
        'pct'    { return $v -match '^\d+$' -and [int]$v -le 100 }
        'pctmax' { return $v -match '^\d+$' -and [int]$v -ge 50 -and [int]$v -le 100 }
        'pctmin' { return $v -match '^\d+$' -and [int]$v -ge 20 -and [int]$v -le 99 }
    }
    $false
}

# --- actions ---
function global:Invoke-Measure($def, [string]$mode, $paramBoxes) {
    try {
        if ($global:App.Job) { return }
        $confirm = if ($mode -eq 'on') { $def.ConfirmOn } else { $def.ConfirmOff }
        if ($confirm -and (Show-AppMessage $confirm 'YesNo' 'Warning') -ne [System.Windows.MessageBoxResult]::Yes) { return }
        if ($mode -eq 'on') { $script = $def.On; $argText = $def.OnArgs } else { $script = $def.Off; $argText = $def.OffArgs }
        if ($mode -eq 'on') {
            foreach ($p in $def.Params) {
                $v = ([string]$paramBoxes[$p.Key].Text).Trim()
                if (-not (Test-ParamValue $p.Kind $v)) {
                    [void](Show-AppMessage "Ungültiger Wert für $($def.Name) / $($p.Label): '$v'" 'OK' 'Warning'); return
                }
                $argText = ("$argText -$($p.Key) $v").Trim()
            }
        }
        Write-AppLog ('[{0:HH:mm:ss}] > {1} {2}' -f (Get-Date), $script, $argText)
        $onDone = {
            param($res, $err)
            $exit = $null
            foreach ($o in @($res)) { if ("$o" -match '^EXIT:(-?\d+)$') { $exit = [int]$Matches[1] } }
            if ($err) { Write-AppLog "FEHLER: $err" }
            if ($exit -eq 0) { Write-AppLog ('[{0:HH:mm:ss}] fertig' -f (Get-Date)) }
            elseif ($null -eq $exit) { Write-AppLog ('[{0:HH:mm:ss}] Fehlgeschlagen (kein Exit-Code)' -f (Get-Date)) }
            else { Write-AppLog ('[{0:HH:mm:ss}] Fehlgeschlagen (Exit {1})' -f (Get-Date), $exit) }
            if ($global:App.Fan.Resume) { $global:App.Fan.Resume = $false; Start-FanMonitor }
            Update-Status
        }
        # install/uninstall of the wake fix must not race the running fan monitor
        if ($def.Id -eq 'EcWakeFix') {
            $global:App.Fan.Resume = [bool]$global:App.Fan.PS
            Stop-FanMonitor
        }
        Start-AppJob $global:App.RunChild @((Get-ChildCommand $script $argText), $global:App.Queue) $onDone ("Läuft: $(Split-Path -Leaf $script) $argText")
    } catch { Show-AppError $_ }
}

function global:Update-Status {
    if ($global:App.Job) { return }
    Start-AppJob $global:App.StatusJob @(, (Get-StatusCommands)) { param($res, $err) Complete-Status $res $err } 'Lese Status …'
}

# Parses the status JSON of all fixes and rebuilds the panel and the text tabs.
function global:Complete-Status($res, $err) {
    $h = $null
    foreach ($o in @($res)) { $b = $o.PSObject.BaseObject; if ($b -is [hashtable]) { $h = $b } }
    foreach ($fix in $global:App.StatusScripts.Keys) {
        $entry = if ($h) { $h[$fix] } else { $null }
        if (-not $entry) { $global:App.Status[$fix] = @{ Error = "Kein Ergebnis von status.ps1. $err" }; continue }
        try {
            if ([string]::IsNullOrWhiteSpace($entry.Out)) { throw 'keine Ausgabe' }
            $data = $entry.Out | ConvertFrom-Json
            if ($null -eq $data.Measures) { throw 'kein Feld Measures' }
            $global:App.Status[$fix] = @{ Data = $data }
        } catch {
            $detail = (([string]$entry.Err) -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^#< CLIXML' } | Select-Object -First 3) -join ' '
            $global:App.Status[$fix] = @{ Error = "Status nicht lesbar ($($global:App.StatusScripts[$fix])): $($_.Exception.Message) $detail".Trim() }
        }
    }
    Build-Measures
    Update-TextTabs
    $global:App.Ctl.TxtStatus.Text = 'Bereit (Stand {0:HH:mm:ss})' -f (Get-Date)
}

function global:Update-TextTabs {
    $diag = New-Object System.Text.StringBuilder
    foreach ($fix in $global:App.StatusScripts.Keys) {
        [void]$diag.AppendLine("== $($global:App.FixTitles[$fix]) ==")
        $st = $global:App.Status[$fix]
        if ($st.Error) { [void]$diag.AppendLine($st.Error) }
        else { foreach ($l in @($st.Data.Diagnostics)) { [void]$diag.AppendLine([string]$l) } }
        [void]$diag.AppendLine('')
    }
    $global:App.Ctl.TxtDiag.Text = $diag.ToString()

    $logs = New-Object System.Text.StringBuilder
    foreach ($x in @(@('ec', 'EC Wake Fix (C:\ProgramData\EcWakeFix\ec-wake-fix.log)'),
                     @('refresh', 'Bildwiederholrate (%LOCALAPPDATA%\NbookHxRefreshRate\refresh-rate.log)'),
                     @('charge', 'Akku-Ladegrenze (C:\ProgramData\NbookHxChargeLimit\charge-limit.log)'))) {
        [void]$logs.AppendLine("== $($x[1]) ==")
        $st = $global:App.Status[$x[0]]
        $lines = if ($st.Data) { @($st.Data.Log) } else { @() }
        if ($lines.Count -eq 0) { [void]$logs.AppendLine('(keine Einträge)') }
        foreach ($l in $lines) { [void]$logs.AppendLine([string]$l) }
        [void]$logs.AppendLine('')
    }
    $global:App.Ctl.TxtFixLogs.Text = $logs.ToString()
}

# --- theme ---
# Windows app mode: AppsUseLightTheme = 0 means dark. The app runs elevated as the same user, so HKCU is the user's.
function global:Test-SystemDark {
    try { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0 }
    catch { $false }
}
# Windows accent color (DWM AccentColor is 0xAABBGGRR); $null if not set.
function global:Get-AccentColor {
    try {
        $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\DWM' -Name AccentColor -ErrorAction Stop).AccentColor
        $b = [BitConverter]::GetBytes([int]$v)
        '#{0:X2}{1:X2}{2:X2}' -f $b[0], $b[1], $b[2]
    } catch { $null }
}
function global:Set-TitleBar {
    $win = $global:App.Win
    if (-not $win -or -not ('NbookHxNative' -as [type])) { return }
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
    if ($h -eq [IntPtr]::Zero) { return }
    $v = [int][bool]$global:App.Dark
    # DWMWA_USE_IMMERSIVE_DARK_MODE: 20 since Windows 10 20H1, 19 before
    if ([NbookHxNative]::DwmSetWindowAttribute($h, 20, [ref]$v, 4) -ne 0) { [void][NbookHxNative]::DwmSetWindowAttribute($h, 19, [ref]$v, 4) }
}
function global:Set-Theme([bool]$dark) {
    $pal = if ($dark) { $global:App.Palettes.dark } else { $global:App.Palettes.light }
    $res = $global:App.Win.Resources
    foreach ($k in $pal.Keys) { $res[$k] = New-Brush $pal[$k] }
    $accent = Get-AccentColor
    $res['Accent'] = New-Brush $(if ($accent) { $accent } else { $pal.AccentFallback })
    $global:App.Dark = $dark
    Set-TitleBar
}
function global:Update-ThemeFromSystem {
    if ($global:App.Theme -ne 'auto') { return }
    $dark = Test-SystemDark
    if ($dark -ne $global:App.Dark) { Set-Theme $dark }
}

# --- UI building blocks ---
function global:New-Brush([string]$color) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($color) }
# $brushKey names a palette resource (Sub, Error ...), so the text follows theme switches.
function global:New-Text([string]$text, [double]$size = 12, [string]$brushKey = '') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text; $t.FontSize = $size; $t.TextWrapping = [System.Windows.TextWrapping]::Wrap
    if ($brushKey) { $t.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $brushKey) }
    $t
}
function global:New-Button([string]$text) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $text; $b.MinWidth = 90; $b.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
    $b.Margin = New-Object System.Windows.Thickness(4, 0, 0, 0); $b.VerticalAlignment = 'Center'
    $b
}

# One row per measure: status dot, name with details, parameters, buttons.
function global:New-MeasureRow($def, $m) {
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Margin = New-Object System.Windows.Thickness(4, 3, 4, 3)
    foreach ($w in @((New-Object System.Windows.GridLength(20)), (New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)),
                     [System.Windows.GridLength]::Auto, [System.Windows.GridLength]::Auto)) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; [void]$grid.ColumnDefinitions.Add($cd)
    }

    # column 0: status dot
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 12; $dot.Height = 12; $dot.VerticalAlignment = 'Top'; $dot.Margin = New-Object System.Windows.Thickness(0, 3, 0, 0)
    if ($m.RebootPending) { $c = 'DotPending'; $tip = 'Wirkt nach Neustart' }
    elseif ($m.Active) { $c = 'DotOn'; $tip = 'Aktiv' }
    elseif ($m.Present) { $c = 'DotOff'; $tip = 'Nicht aktiv' }
    else { $c = 'DotNone'; $tip = 'Nicht vorhanden' }
    $dot.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, $c); $dot.ToolTip = $tip
    [System.Windows.Controls.Grid]::SetColumn($dot, 0); [void]$grid.Children.Add($dot)

    # column 1: name and details
    $sp = New-Object System.Windows.Controls.StackPanel
    $title = $def.Name; if ($def.Optional) { $title += ' (optional)' }
    $name = New-Text $title 13; $name.FontWeight = [System.Windows.FontWeights]::Bold; $name.ToolTip = $def.Tip
    [void]$sp.Children.Add($name)
    $parts = @(@($m.Details) | Where-Object { $_ } | ForEach-Object { '{0}: {1} (Soll: {2})' -f $_.Name, $_.Current, $_.Target })
    if ($m.Note) { $parts += [string]$m.Note }
    if ($def.Reboot) { $parts += 'wirkt erst nach Neustart' }
    [void]$sp.Children.Add((New-Text ($parts -join '; ') 11 'Sub'))
    [System.Windows.Controls.Grid]::SetColumn($sp, 1); [void]$grid.Children.Add($sp)

    # column 2: parameters
    $boxes = @{}
    if ($def.Params.Count -gt 0) {
        $pp = New-Object System.Windows.Controls.StackPanel
        $pp.Orientation = 'Horizontal'; $pp.VerticalAlignment = 'Center'; $pp.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
        foreach ($p in $def.Params) {
            $lbl = New-Text $p.Label 11; $lbl.VerticalAlignment = 'Center'; $lbl.Margin = New-Object System.Windows.Thickness(6, 0, 3, 0)
            $tb = New-Object System.Windows.Controls.TextBox
            $tb.Width = 50; $tb.VerticalAlignment = 'Center'
            $v = $null; if ($m.Params) { $v = $m.Params.($p.Key) }
            $tb.Text = if ($null -ne $v -and "$v" -ne '') { [string]$v } else { $p.Default }
            [void]$pp.Children.Add($lbl); [void]$pp.Children.Add($tb)
            $boxes[$p.Key] = $tb
        }
        [System.Windows.Controls.Grid]::SetColumn($pp, 2); [void]$grid.Children.Add($pp)
    }

    # column 3: buttons (closures bind $d and $pb; Invoke-Measure is global)
    $bp = New-Object System.Windows.Controls.StackPanel
    $bp.Orientation = 'Horizontal'; $bp.VerticalAlignment = 'Center'; $bp.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $d = $def; $pb = $boxes
    $labels = @()
    if ($m.Present) {
        if (-not $m.Active) {
            $on = New-Button 'Einschalten'; $on.Add_Click({ Invoke-Measure $d 'on' $pb }.GetNewClosure())
            [void]$bp.Children.Add($on); $labels += 'Einschalten'
        } else {
            if ($def.Params.Count -gt 0) {
                $apply = New-Button 'Übernehmen'; $apply.Add_Click({ Invoke-Measure $d 'on' $pb }.GetNewClosure())
                [void]$bp.Children.Add($apply); $labels += 'Übernehmen'
            }
            $off = New-Button 'Ausschalten'; $off.Add_Click({ Invoke-Measure $d 'off' $pb }.GetNewClosure())
            if (-not $m.CanRevert) {
                $off.IsEnabled = $false
                [System.Windows.Controls.ToolTipService]::SetShowOnDisabled($off, $true)
                $labels += 'Ausschalten(gesperrt)'
            } else { $labels += 'Ausschalten' }
            if ($m.Note) { $off.ToolTip = [string]$m.Note }
            [void]$bp.Children.Add($off)
        }
    }
    [System.Windows.Controls.Grid]::SetColumn($bp, 3); [void]$grid.Children.Add($bp)
    $global:App.Built.Add(('{0,-16} {1,-8} {2}' -f $def.Id, $c, ($labels -join ',')))
    $grid
}

# Live fan row in the group of the EC wake fix: text (filled by Update-FanText) and the "Live" check box.
function global:New-FanRow {
    $f = $global:App.Fan
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Margin = New-Object System.Windows.Thickness(24, 4, 4, 0)
    foreach ($w in @((New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)), [System.Windows.GridLength]::Auto)) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $w; [void]$grid.ColumnDefinitions.Add($cd)
    }
    $t = New-Text '' 12; $t.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($t, 0); [void]$grid.Children.Add($t)
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = 'Live'; $cb.VerticalAlignment = 'Center'; $cb.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $cb.ToolTip = 'Drehzahlen alle 2 s aus dem Embedded Controller lesen (über PawnIO, nur Lesen).'
    $cb.SetResourceReference([System.Windows.Controls.Control]::ForegroundProperty, 'Fg')
    $cb.IsChecked = $f.Enabled            # set before the handlers, so building the row does not toggle anything
    $cb.Add_Checked({ try { $global:App.Fan.Enabled = $true; Start-FanMonitor } catch { Show-AppError $_ } })
    $cb.Add_Unchecked({ try { $global:App.Fan.Enabled = $false; Stop-FanMonitor } catch { Show-AppError $_ } })
    [System.Windows.Controls.Grid]::SetColumn($cb, 1); [void]$grid.Children.Add($cb)
    $f.Text = $t; $f.Check = $cb
    Update-FanText
    $global:App.Built.Add(('FanRow           live={0}' -f $(if ($f.Enabled) { 'an' } else { 'aus' })))
    $grid
}

# Option counter above the button bar.
function global:Update-Summary($counts) {
    $main = $global:App.Ctl.TxtSummary
    $main.Text = '{0} von {1} Optionen eingeschaltet' -f $counts.On, $counts.Possible
    $parts = @()
    if ($counts.OptPossible -gt 0) { $parts += 'davon optional: {0} von {1}' -f $counts.OptOn, $counts.OptPossible }
    if ($counts.NotAvailable -gt 0) { $parts += '{0} nicht verfügbar' -f $counts.NotAvailable }
    if ($counts.Pending -eq 1) { $parts += '1 wirkt erst nach Neustart' }
    elseif ($counts.Pending -gt 1) { $parts += '{0} wirken erst nach Neustart' -f $counts.Pending }
    if ($counts.Unknown -gt 0) { $parts += '{0} unbekannt (Status nicht lesbar)' -f $counts.Unknown }
    $global:App.Ctl.TxtSummaryDetail.Text = $parts -join ' · '
    # accent color when every available required (non-optional) option is on
    $allOn = $counts.Unknown -eq 0 -and $counts.ReqOn -eq $counts.ReqPossible
    $main.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $(if ($allOn) { 'Accent' } else { 'Fg' }))
}

# Rebuilds all group boxes from the last status.
function global:Build-Measures {
    $panel = $global:App.Ctl.PanelMeasures
    $panel.Children.Clear()
    $global:App.Built.Clear()
    $global:App.Fan.Text = $null; $global:App.Fan.Check = $null
    $infoShown = @{}
    $anyPending = $false
    $counts = @{ On = 0; Possible = 0; NotAvailable = 0; Unknown = 0; Pending = 0; OptOn = 0; OptPossible = 0; ReqOn = 0; ReqPossible = 0 }
    foreach ($g in $global:App.Groups) {
        $box = New-Object System.Windows.Controls.GroupBox
        $box.Header = $g.Name; $box.Margin = New-Object System.Windows.Thickness(6)
        $sp = New-Object System.Windows.Controls.StackPanel
        $box.Content = $sp
        [void]$panel.Children.Add($box)
        $defs = @($global:App.Catalog | Where-Object { $_.Group -eq $g.Name })
        $st = $global:App.Status[$g.Fix]
        if (-not $st -or $st.Error) {
            $msg = if ($st) { $st.Error } else { 'Kein Status gelesen.' }
            [void]$sp.Children.Add((New-Text $msg 12 'Error'))
            $global:App.Built.Add("$($g.Name): FEHLER $msg")
            $counts.Unknown += $defs.Count       # only this group's own catalog entries
            continue
        }
        $data = $st.Data
        foreach ($def in $defs) {
            $m = @($data.Measures) | Where-Object { $_.Id -eq $def.Id } | Select-Object -First 1
            if (-not $m) {
                [void]$sp.Children.Add((New-Text "Maßnahme $($def.Id) fehlt im Status." 12 'Error'))
                $counts.Unknown++
                continue
            }
            if ($m.RebootPending) { $anyPending = $true; $counts.Pending++ }
            if ($m.Present) {
                $counts.Possible++
                $on = [bool]$m.Active
                if ($on) { $counts.On++ }
                if ($def.Optional) { $counts.OptPossible++; if ($on) { $counts.OptOn++ } }
                else { $counts.ReqPossible++; if ($on) { $counts.ReqOn++ } }
            } else { $counts.NotAvailable++ }
            [void]$sp.Children.Add((New-MeasureRow $def $m))
        }
        if ($g.Fix -eq 'ec') { [void]$sp.Children.Add((New-FanRow)) }
        if (-not $infoShown[$g.Fix]) {
            $infoShown[$g.Fix] = $true
            foreach ($i in @($data.Info)) {
                if (-not $i) { continue }
                $t = New-Text ('{0} {1}: {2} (Soll: {3})' -f $(if ($i.Ok) { 'OK' } else { '--' }), $i.Name, $i.Current, $i.Target) 11 'Sub'
                $t.Margin = New-Object System.Windows.Thickness(24, 2, 4, 0)
                [void]$sp.Children.Add($t)
            }
        }
    }
    $global:App.Ctl.BtnReboot.Visibility = if ($anyPending) { 'Visible' } else { 'Collapsed' }
    $global:App.Counts = $counts
    Update-Summary $counts
}

# --- window ---
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Nbook HX Control" Width="900" Height="760" MinWidth="700" WindowStartupLocation="CenterScreen"
        Background="{DynamicResource Bg}" Foreground="{DynamicResource Fg}" FontFamily="Segoe UI" FontSize="12">
  <Window.Resources>
    <!-- All colors are DynamicResource keys set by Set-Theme (light/dark palette). -->
    <Style TargetType="Button">
      <Setter Property="Background" Value="{DynamicResource Ctrl}"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="10,3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4"/>
              <!-- hover/pressed: a translucent overlay, so colored buttons (reboot) keep their color -->
              <Border x:Name="Hl" Background="{DynamicResource Fg}" CornerRadius="4" Opacity="0"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Hl" Property="Opacity" Value="0.08"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Hl" Property="Opacity" Value="0.16"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{DynamicResource InputBg}"/>
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="CaretBrush" Value="{DynamicResource Fg}"/>
      <Setter Property="Padding" Value="2,1"/>
    </Style>
    <Style TargetType="GroupBox">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="GroupBox">
            <Border Background="{DynamicResource Panel}" BorderBrush="{DynamicResource Border}" BorderThickness="1"
                    CornerRadius="6" Padding="10,6,10,8">
              <DockPanel>
                <ContentPresenter DockPanel.Dock="Top" ContentSource="Header" Margin="0,0,0,4"
                                  TextBlock.FontWeight="SemiBold" TextBlock.FontSize="14"/>
                <ContentPresenter/>
              </DockPanel>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TabControl">
      <Setter Property="Background" Value="{DynamicResource Panel}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource Border}"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="{DynamicResource Fg}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="Bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="0,0,0,2"
                    Padding="12,5" Margin="0,0,2,0">
              <ContentPresenter ContentSource="Header" HorizontalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource CtrlHover}"/></Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{DynamicResource Panel}"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Slim scroll bars (the system ones stay light in dark mode). Wheel and dragging work; no arrow buttons. -->
    <ControlTemplate x:Key="ScrollThumb" TargetType="Thumb">
      <Border Background="{DynamicResource Thumb}" CornerRadius="3" Margin="2"/>
    </ControlTemplate>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True">
                <Track.Thumb><Thumb Template="{StaticResource ScrollThumb}"/></Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Grid Background="Transparent">
                  <Track x:Name="PART_Track" Orientation="Horizontal">
                    <Track.Thumb><Thumb Template="{StaticResource ScrollThumb}"/></Track.Thumb>
                  </Track>
                </Grid>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="LogBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="4"/>
      <Setter Property="FontFamily" Value="Consolas"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="VerticalScrollBarVisibility" Value="Auto"/>
      <Setter Property="HorizontalScrollBarVisibility" Value="Auto"/>
      <Setter Property="TextWrapping" Value="NoWrap"/>
    </Style>
  </Window.Resources>
  <DockPanel Background="{DynamicResource Bg}">
    <TextBlock x:Name="TxtSummary" DockPanel.Dock="Top" Margin="10,10,10,0" FontSize="18" FontWeight="SemiBold" Text="Lese Status …"/>
    <TextBlock x:Name="TxtSummaryDetail" DockPanel.Dock="Top" Margin="10,0,10,0" FontSize="12" Foreground="{DynamicResource Sub}" TextWrapping="Wrap"/>
    <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="8,8,8,4">
      <Button x:Name="BtnRefresh" Content="Aktualisieren" Padding="12,4" Margin="0,0,8,0"/>
      <Button x:Name="BtnReboot" Content="Jetzt neu starten" Padding="12,4" Margin="0,0,8,0" Visibility="Collapsed"
              Background="#E07B00" BorderBrush="#E07B00" Foreground="White" FontWeight="Bold" ToolTip="Mindestens eine Änderung wirkt erst nach einem Neustart."/>
      <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" Text="Lese Status …"/>
    </StackPanel>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="220"/>
      </Grid.RowDefinitions>
      <ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto">
        <StackPanel x:Name="PanelMeasures"/>
      </ScrollViewer>
      <GridSplitter Grid.Row="1" Height="5" HorizontalAlignment="Stretch" ResizeDirection="Rows" Background="{DynamicResource Bg}"/>
      <TabControl Grid.Row="2" Margin="6,0,6,6">
        <TabItem Header="Protokoll"><TextBox x:Name="TxtLog" Style="{StaticResource LogBox}"/></TabItem>
        <TabItem Header="Diagnose"><TextBox x:Name="TxtDiag" Style="{StaticResource LogBox}"/></TabItem>
        <TabItem Header="Logs der Fixes"><TextBox x:Name="TxtFixLogs" Style="{StaticResource LogBox}"/></TabItem>
      </TabControl>
    </Grid>
  </DockPanel>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$global:App.Win = $win
$names = 'TxtSummary', 'TxtSummaryDetail', 'BtnRefresh', 'BtnReboot', 'TxtStatus', 'PanelMeasures', 'TxtLog', 'TxtDiag', 'TxtFixLogs'
foreach ($n in $names) { $global:App.Ctl[$n] = $win.FindName($n) }
$missing = @($names | Where-Object { $null -eq $global:App.Ctl[$_] })
if ($missing) { throw "XAML-Elemente fehlen: $($missing -join ', ')" }

# Window icon (also used by the Alt+Tab switcher); the taskbar takes it from the shortcut, see install-shortcut.ps1.
$iconFile = Join-Path $PSScriptRoot 'NbookHxControl.ico'
if (Test-Path $iconFile) { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$iconFile) }

# Theme: explicit choice or the Windows app mode. Dark title bar via DWM (ignored on systems without it).
Set-Theme $(if ($Theme -eq 'auto') { Test-SystemDark } else { $Theme -eq 'dark' })
$win.Add_SourceInitialized({ Set-TitleBar })

# --- self-test: read the status synchronously and build the panel once, without showing the window ---
if ($NoShow) {
    'XAML geladen, alle Elemente gefunden: ' + ($names -join ', ')
    $ps = [powershell]::Create()
    [void]$ps.AddScript($global:App.StatusJob.ToString()); [void]$ps.AddArgument((Get-StatusCommands))
    $res = $ps.Invoke(); $ps.Dispose()
    Complete-Status $res $null
    foreach ($fix in $global:App.StatusScripts.Keys) {
        $st = $global:App.Status[$fix]
        if ($st.Error) { "Status ${fix}: FEHLER $($st.Error)" } else { "Status ${fix}: $(@($st.Data.Measures).Count) Massnahmen" }
    }
    'Zeilen:'; $global:App.Built | ForEach-Object { "  $_" }
    "Lüfterzeile: $(if (@($global:App.Built | Where-Object { $_ -like 'FanRow *' }).Count -gt 0) { 'vorhanden' } else { 'fehlt' })"
    "Zusammenfassung: $($global:App.Ctl.TxtSummary.Text) | $($global:App.Ctl.TxtSummaryDetail.Text)"
    $c = $global:App.Counts
    $sum = $c.Possible + $c.NotAvailable + $c.Unknown
    "Zählprüfung: möglich $($c.Possible) + nicht verfügbar $($c.NotAvailable) + unbekannt $($c.Unknown) = $sum (Katalog $($global:App.Catalog.Count)): $(if ($sum -eq $global:App.Catalog.Count) { 'OK' } else { 'FEHLER' })"
    "Neustart-Knopf: $($global:App.Ctl.BtnReboot.Visibility)"
    "Diagnose: $(($global:App.Ctl.TxtDiag.Text -split "`n").Count) Zeilen, Logs der Fixes: $(($global:App.Ctl.TxtFixLogs.Text -split "`n").Count) Zeilen"
    "Theme: $(if ($global:App.Dark) { 'dunkel' } else { 'hell' })"
    if ($Screenshot) {
        # Lay out and render the window content without showing the window.
        $root = $win.Content; $w = 900; $h = 1250
        $root.Measure((New-Object System.Windows.Size($w, $h)))
        $root.Arrange((New-Object System.Windows.Rect(0, 0, $w, $h)))
        $root.UpdateLayout()
        $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($root)
        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $fs = [IO.File]::Create($Screenshot); try { $enc.Save($fs) } finally { $fs.Dispose() }
        "Bild: $Screenshot"
    }
    return
}

# --- events ---
$global:App.Ctl.BtnRefresh.Add_Click({ try { Update-Status } catch { Show-AppError $_ } })
$global:App.Ctl.BtnReboot.Add_Click({
    try {
        if ((Show-AppMessage 'Jetzt neu starten? Nicht gespeicherte Arbeit geht verloren.' 'YesNo' 'Question') -eq [System.Windows.MessageBoxResult]::Yes) {
            & shutdown.exe /r /t 0
        }
    } catch { Show-AppError $_ }
})
$win.Add_ContentRendered({
    try { Update-Status } catch { Show-AppError $_ }
    try { Start-FanMonitor } catch { Show-AppError $_ }
})
$win.Add_Closing({
    param($sender, $e)
    if ($global:App.Job) {
        $e.Cancel = $true
        [void](Show-AppMessage 'Es läuft noch eine Aktion. Bitte warten, bis sie fertig ist.' 'OK' 'Information')
        return
    }
    # the window really closes: stop the fan monitor (it stops the driver)
    try { Stop-FanMonitor } catch { }
})

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({ try { Invoke-Tick } catch { try { Write-AppLog "FEHLER: $($_.Exception.Message)" } catch { } } })
$timer.Start()
$win.Add_Closed({ $timer.Stop() }.GetNewClosure())

[void]$win.ShowDialog()
