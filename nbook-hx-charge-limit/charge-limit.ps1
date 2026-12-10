# Charge limit for Nbook HX via a smart plug switched by Node-RED.
#
# Problem: Neither the BIOS nor the EC firmware of this laptop offers a charge limit; the battery sits at 100 % on mains.
# Fix: This agent reads the battery level every PollSeconds and tells Node-RED whether the plug of the power adapter
# should be on or off. Node-RED switches the plug (see node-red-flow.json):
#   on mains and level >= MaxPercent  -> plug off (laptop runs on battery, "pause")
#   on battery and level <= MinPercent -> plug on  (charges up to MaxPercent again)
#   in between                          -> keep the current state (hysteresis, derived from the power source)
# MaxPercent >= 100 means: no limit, the plug always stays on.
#
# The agent also sends a heartbeat every HeartbeatSeconds; Node-RED uses it as a watchdog (no heartbeat for some
# minutes = laptop off, asleep or away -> plug off by default, configurable in the flow).
#
# Runs as SYSTEM from the scheduled task "\NbookHxChargeLimit\Agent" (start at boot, runs until shutdown).
# Configuration: C:\ProgramData\NbookHxChargeLimit\config.json (written by install.ps1, re-read on every round).
# State for status.ps1 and the refresh rate fix: state.json in the same folder. Log: charge-limit.log.
# No drivers, no hardware access: only GetSystemPowerStatus (via System.Windows.Forms) and HTTP to Node-RED.
param(
    [string]$ConfigPath = 'C:\ProgramData\NbookHxChargeLimit\config.json',
    [switch]$Once,      # one round, then exit (test)
    [switch]$DryRun     # decide and log, but send nothing
)
$ErrorActionPreference = 'Stop'
$AgentVersion = '1.1'
$dir = Split-Path -Parent $ConfigPath
$logFile = Join-Path $dir 'charge-limit.log'
$stateFile = Join-Path $dir 'state.json'
New-Item -ItemType Directory -Force $dir | Out-Null

function Write-Log([string]$m) {
    if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 512KB) { Move-Item $logFile "$logFile.old" -Force }
    $line = "{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $m
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    $line
}

function Read-Config {
    $c = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $max = [int]$c.MaxPercent; $min = [int]$c.MinPercent
    if ($max -lt 50 -or $max -gt 100) { throw "MaxPercent $max ausserhalb 50..100" }
    if ($min -lt 20 -or $min -ge $max) { throw "MinPercent $min muss zwischen 20 und MaxPercent-1 liegen" }
    [pscustomobject]@{
        NodeRedUrl = [string]$c.NodeRedUrl; Token = [string]$c.Token; MaxPercent = $max; MinPercent = $min
        PollSeconds = $(if ($c.PollSeconds) { [int]$c.PollSeconds } else { 20 })
        HeartbeatSeconds = $(if ($c.HeartbeatSeconds) { [int]$c.HeartbeatSeconds } else { 60 })
    }
}

Add-Type -AssemblyName System.Windows.Forms
# Battery level 0..100, power source and charging flag; $null without a battery.
function Get-Battery {
    $s = [System.Windows.Forms.SystemInformation]::PowerStatus
    $flags = [int]$s.BatteryChargeStatus
    if ($flags -eq 255 -or ($flags -band 128)) { return $null }   # Unknown / NoSystemBattery
    [pscustomobject]@{
        Percent  = [int][math]::Round($s.BatteryLifePercent * 100)
        Ac       = [string]$s.PowerLineStatus -eq 'Online'
        Charging = [bool]($flags -band 8)
    }
}

# Decision with hysteresis. The power source tells which state the plug is in, $prev covers the case
# "on battery between the limits" (paused, or unplugged by hand).
function Get-Want([int]$pct, [bool]$ac, [int]$max, [int]$min, [string]$prev) {
    if ($max -ge 100) { return 'on' }
    if ($ac) { if ($pct -ge $max) { return 'off' } else { return 'on' } }
    if ($pct -le $min) { return 'on' }
    # Only a pause the agent started itself stays a pause. Otherwise (plug should be on, or unknown after a restart) there
    # is no mains for another reason, e.g. unplugged by hand: ask for "on", which at worst charges up to MaxPercent.
    if ($prev -eq 'off') { return 'off' }
    'on'
}

function Read-State {
    try { Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
}
function Write-State($s) {
    # write to a temp file first: status.ps1 and the refresh rate fix read it at any time
    $tmp = "$stateFile.tmp"
    $s | ConvertTo-Json -Compress | Set-Content -Path $tmp -Encoding UTF8
    Move-Item $tmp $stateFile -Force
}

# The refresh rate fix treats "paused by the charge limit" like mains. When the pause flag changes without a change of
# the power source (e.g. unplugged by hand during a pause), its own triggers do not fire: start its check once.
function Invoke-RefreshRateCheck {
    try {
        $t = Get-ScheduledTask -TaskPath '\NbookHxRefreshRate\' -TaskName 'Stromquelle-KP105' -ErrorAction Stop
        Start-ScheduledTask -InputObject $t
    } catch { }
}

$mutex = New-Object System.Threading.Mutex($false, 'Global\NbookHxChargeLimit')
$gotIt = $false
try { $gotIt = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $gotIt = $true }
if (-not $gotIt) { Write-Log 'Agent laeuft bereits, beende diese Instanz'; return }

try {
    $old = Read-State
    # A state from before a shutdown says nothing about the plug now (the Node-RED watchdog may have switched it).
    $fresh = $false; try { $fresh = ((Get-Date) - [datetime]$old.Time).TotalMinutes -lt 10 } catch { }
    $prevWant = if ($fresh -and $old.Want) { [string]$old.Want } else { '' }
    $lastSend = [datetime]::MinValue
    $sentWant = ''
    $sendOk = $null          # $true/$false after the first attempt; changes are logged once
    $lastError = ''
    $plugReported = ''
    $lastCfgError = ''
    $resumeSince = $null     # end of a pause requested, mains not back yet
    Write-Log "Agent $AgentVersion gestartet (PID $PID$(if ($DryRun) { ', DryRun' }))"

    while ($true) {
        $roundStart = Get-Date
        try {
            $cfg = Read-Config
            if ($lastCfgError) { Write-Log 'Konfiguration wieder lesbar'; $lastCfgError = '' }
        } catch {
            if ($lastCfgError -ne $_.Exception.Message) { $lastCfgError = $_.Exception.Message; Write-Log "Konfiguration fehlerhaft: $lastCfgError" }
            if ($Once) { break }
            Start-Sleep -Seconds 60; continue
        }

        $b = Get-Battery
        if (-not $b) {
            Write-Log 'Kein Akku erkannt, nichts zu tun'
            if ($Once) { break }
            Start-Sleep -Seconds 300; continue
        }

        $want = Get-Want $b.Percent $b.Ac $cfg.MaxPercent $cfg.MinPercent $prevWant
        $src = if ($b.Ac) { 'Netz' } else { 'Akku' }
        if ($want -ne $prevWant) {
            Write-Log ("{0} %, {1}{2}: Steckdose {3} -> {4} (Grenzen {5}/{6} %)" -f $b.Percent, $src, $(if ($b.Charging) { ', laedt' } else { '' }),
                $(if ($prevWant) { $prevWant } else { '?' }), $want, $cfg.MinPercent, $cfg.MaxPercent)
        }
        # Pause flag for the refresh rate fix. At the end of a pause it stays set until mains is back (the plug needs a few
        # seconds via Node-RED/HomeKit), at most ResumeGraceSeconds. Otherwise the display would drop to 60 Hz for those
        # seconds and switch back to 165 Hz right after.
        $pause = $want -eq 'off'
        if ($want -eq 'on' -and -not $b.Ac -and $old -and [bool]$old.Pause) {
            if (-not $resumeSince) { $resumeSince = Get-Date }
            if (((Get-Date) - $resumeSince).TotalSeconds -lt 120) { $pause = $true }
            else { Write-Log 'Kein Netzstrom 2 min nach Ende der Ladepause (abgesteckt oder Steckdose nicht geschaltet)' }
        }
        if ($b.Ac -or $want -eq 'off') { $resumeSince = $null }
        $pauseChanged = $old -and ([bool]$old.Pause -ne $pause)

        # Write the pause flag before the plug switches: the refresh rate fix reads it on the power source event.
        $state = [ordered]@{
            Time = (Get-Date).ToString('o'); Percent = $b.Percent; Ac = $b.Ac; Charging = $b.Charging
            Want = $want; Pause = $pause; MaxPercent = $cfg.MaxPercent; MinPercent = $cfg.MinPercent
            NodeRedUrl = $cfg.NodeRedUrl; LastSend = $(if ($lastSend -gt [datetime]::MinValue) { $lastSend.ToString('o') } else { '' })
            LastSendOk = $sendOk; LastError = $lastError; PlugReported = $plugReported; Agent = $AgentVersion; Pid = $PID
        }
        Write-State $state

        $due = ($want -ne $sentWant) -or (((Get-Date) - $lastSend).TotalSeconds -ge $cfg.HeartbeatSeconds)
        if ($due -and -not $DryRun) {
            $body = [ordered]@{
                host = $env:COMPUTERNAME; percent = $b.Percent; ac = $b.Ac; charging = $b.Charging
                want = $want; max = $cfg.MaxPercent; min = $cfg.MinPercent; agent = $AgentVersion
            } | ConvertTo-Json -Compress
            $headers = @{}
            if ($cfg.Token) { $headers['X-Nbook-Token'] = $cfg.Token }
            $lastSend = Get-Date
            try {
                $r = Invoke-RestMethod -Uri $cfg.NodeRedUrl -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($body)) `
                    -ContentType 'application/json; charset=utf-8' -Headers $headers -TimeoutSec 5 -UseBasicParsing
                $plugReported = if ($r -and $r.plug) { [string]$r.plug } else { '' }
                $sentWant = $want
                if ($sendOk -ne $true) { Write-Log "Node-RED erreichbar ($($cfg.NodeRedUrl)), Steckdose laut Node-RED: $(if ($plugReported) { $plugReported } else { 'unbekannt' })" }
                $sendOk = $true; $lastError = ''
            } catch {
                $msg = $_.Exception.Message
                if ($sendOk -ne $false -or $lastError -ne $msg) { Write-Log "Node-RED nicht erreichbar: $msg" }
                $sendOk = $false; $lastError = $msg; $sentWant = ''    # retry at the next round
            }
            $state.LastSend = $lastSend.ToString('o'); $state.LastSendOk = $sendOk; $state.LastError = $lastError; $state.PlugReported = $plugReported
            Write-State $state
        } elseif ($DryRun -and $want -ne $sentWant) {
            Write-Log "DryRun: wuerde '$want' an $($cfg.NodeRedUrl) senden"; $sentWant = $want
        }

        # On mains the power source event (Kernel-Power 105) starts the check anyway and at the right moment.
        if ($pauseChanged -and -not $b.Ac) { Invoke-RefreshRateCheck }
        $prevWant = $want
        $old = [pscustomobject]$state
        if ($Once) { break }
        $sleep = $cfg.PollSeconds - ((Get-Date) - $roundStart).TotalSeconds
        if ($sleep -gt 0) { Start-Sleep -Milliseconds ([int]($sleep * 1000)) }
    }
}
catch { Write-Log "Fehler: $($_.Exception.Message)"; throw }
finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
