# Charge limit for Nbook HX via a smart plug switched by Node-RED.
#
# Problem: Neither the BIOS nor the EC firmware of this laptop offers a charge limit; the battery sits at 100 % on mains.
# Fix: This agent reads the battery level every PollSeconds and tells Node-RED whether the plug of the power adapter
# should be on or off. Node-RED switches the plug (see node-red-flow.json):
#   on mains and level >= MaxPercent  -> plug off (laptop runs on battery, "pause")
#   on battery and level <= MinPercent -> plug on  (charges up to MaxPercent again)
#   in between                          -> keep the current state (hysteresis, derived from the power source)
# MaxPercent >= 100 means: no limit, the plug always stays on. Raising MaxPercent during a pause ends the pause.
#
# Away from home: the agent only sends when the Node-RED host resolves to an address in HomeNetwork (default
# 192.168.66.0/24). Elsewhere it sends nothing and checks only once a minute. Failed sends at home are retried after
# 1, 2 and then every 5 minutes; a change of the wanted plug state is sent at once.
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
$AgentVersion = '1.3'
$dir = Split-Path -Parent $ConfigPath
$logFile = Join-Path $dir 'charge-limit.log'
$stateFile = Join-Path $dir 'state.json'
New-Item -ItemType Directory -Force $dir | Out-Null

function Write-Log([string]$m) {
    if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 512KB) { Move-Item $logFile "$logFile.old" -Force }
    $line = "{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $m
    # a reader may hold the file for a moment: losing a log line must not end the agent
    try { Add-Content -Path $logFile -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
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
        # '' = no check, always send
        HomeNetwork = $(if ($null -ne $c.PSObject.Properties['HomeNetwork']) { [string]$c.HomeNetwork } else { '192.168.66.0/24' })
    }
}

# True if the IPv4 address $ip lies in $cidr (a.b.c.d/n).
function Test-InNetwork([System.Net.IPAddress]$ip, [string]$cidr) {
    if ($ip.AddressFamily -ne 'InterNetwork' -or $cidr -notmatch '^(\d+\.\d+\.\d+\.\d+)/(\d+)$') { return $false }
    $net = [System.Net.IPAddress]::Parse($Matches[1]).GetAddressBytes(); $bits = [int]$Matches[2]
    $a = $ip.GetAddressBytes()
    for ($i = 0; $i -lt 4; $i++) {
        $m = if ($bits -ge 8) { 255 } elseif ($bits -le 0) { 0 } else { (0xFF -shl (8 - $bits)) -band 0xFF }
        if (($a[$i] -band $m) -ne ($net[$i] -band $m)) { return $false }
        $bits -= 8
    }
    $true
}
# Home = the Node-RED host resolves to an address in the home network. Uses the DNS cache, no connection.
function Test-Home([string]$url, [string]$cidr) {
    if (-not $cidr) { return [pscustomobject]@{ Home = $true; Addr = '' } }
    try {
        $addrs = [System.Net.Dns]::GetHostAddresses(([uri]$url).Host)
        $hit = $addrs | Where-Object { Test-InNetwork $_ $cidr } | Select-Object -First 1
        [pscustomobject]@{ Home = [bool]$hit; Addr = (($addrs | ForEach-Object { $_.IPAddressToString }) -join ', ') }
    } catch { [pscustomobject]@{ Home = $false; Addr = 'nicht aufloesbar' } }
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
    $json = $s | ConvertTo-Json -Compress
    # Move-Item fails while a reader holds the file: try again, and give up for this round instead of ending the agent
    for ($try = 1; $try -le 5; $try++) {
        try {
            Set-Content -Path $tmp -Value $json -Encoding UTF8 -ErrorAction Stop
            Move-Item $tmp $stateFile -Force -ErrorAction Stop
            $script:stateError = ''
            return
        } catch {
            $err = $_.Exception.Message
            Start-Sleep -Milliseconds 200
        }
    }
    # logged once until a write succeeds again
    if ($script:stateError -ne $err) { $script:stateError = $err; Write-Log "state.json nicht geschrieben: $err" }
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
    $away = $null            # $true = Node-RED host not in the home network (logged on change)
    $fails = 0               # failed sends in a row (backoff)
    $nextTry = [datetime]::MinValue
    $lastTriedWant = ''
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

        # Upper limit raised during a pause (e.g. before a trip): end the pause and charge up to the new limit.
        if ($prevWant -eq 'off' -and $old -and $old.MaxPercent -and $cfg.MaxPercent -gt [int]$old.MaxPercent -and $b.Percent -lt $cfg.MaxPercent) {
            Write-Log "Obere Grenze von $($old.MaxPercent) auf $($cfg.MaxPercent) % angehoben, Ladepause endet"
            $prevWant = ''
        }

        $want = Get-Want $b.Percent $b.Ac $cfg.MaxPercent $cfg.MinPercent $prevWant
        $src = if ($b.Ac) { 'Netz' } else { 'Akku' }
        if ($want -ne $prevWant) {
            Write-Log ("{0} %, {1}{2}: Steckdose {3} -> {4} (Grenzen {5}/{6} %)" -f $b.Percent, $src, $(if ($b.Charging) { ', laedt' } else { '' }),
                $(if ($prevWant) { $prevWant } else { '?' }), $want, $cfg.MinPercent, $cfg.MaxPercent)
        }
        # Pause flag for the refresh rate fix. At the end of a pause it stays set until mains is back (the plug needs a few
        # seconds via Node-RED), at most ResumeGraceSeconds. Otherwise the display would drop to 60 Hz for those
        # seconds and switch back to 165 Hz right after.
        $pause = $want -eq 'off'
        if ($want -eq 'on' -and -not $b.Ac -and $old -and [bool]$old.Pause) {
            if (-not $resumeSince) { $resumeSince = Get-Date }
            if (((Get-Date) - $resumeSince).TotalSeconds -lt 120) { $pause = $true }
            else { Write-Log 'Kein Netzstrom 2 min nach Ende der Ladepause (abgesteckt oder Steckdose nicht geschaltet)' }
        }
        if ($b.Ac -or $want -eq 'off') { $resumeSince = $null }
        $pauseChanged = $old -and ([bool]$old.Pause -ne $pause)

        # Home network? Away: send nothing (no connection attempts to a public address), check once a minute.
        $h = Test-Home $cfg.NodeRedUrl $cfg.HomeNetwork
        if ($away -ne (-not $h.Home)) {
            if (-not $h.Home) { Write-Log "Unterwegs: $(([uri]$cfg.NodeRedUrl).Host) -> $($h.Addr), nicht in $($cfg.HomeNetwork); sende nichts" }
            elseif ($null -ne $away) { Write-Log "Wieder im Heimnetz ($($h.Addr))" }
            $away = -not $h.Home
            $fails = 0; $nextTry = [datetime]::MinValue; $lastTriedWant = ''
        }

        # Write the pause flag before the plug switches: the refresh rate fix reads it on the power source event.
        $state = [ordered]@{
            Time = (Get-Date).ToString('o'); Percent = $b.Percent; Ac = $b.Ac; Charging = $b.Charging
            Want = $want; Pause = $pause; MaxPercent = $cfg.MaxPercent; MinPercent = $cfg.MinPercent
            NodeRedUrl = $cfg.NodeRedUrl; LastSend = $(if ($lastSend -gt [datetime]::MinValue) { $lastSend.ToString('o') } else { '' })
            LastSendOk = $sendOk; LastError = $lastError; PlugReported = $plugReported; Agent = $AgentVersion; Pid = $PID
            Away = $away; HomeNetwork = $cfg.HomeNetwork; NextTry = $(if ($nextTry -gt (Get-Date)) { $nextTry.ToString('o') } else { '' })
        }
        Write-State $state

        # Send: a new wanted state at once; a retry or the heartbeat only after the backoff time.
        $now = Get-Date
        $changed = $want -ne $sentWant -and $want -ne $lastTriedWant
        $retry = $want -ne $sentWant -and $now -ge $nextTry
        $heartbeat = ($now - $lastSend).TotalSeconds -ge $cfg.HeartbeatSeconds -and $now -ge $nextTry
        $due = -not $away -and ($changed -or $retry -or $heartbeat)
        if ($due -and -not $DryRun) {
            $lastTriedWant = $want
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
                $sendOk = $true; $lastError = ''; $fails = 0; $nextTry = [datetime]::MinValue
            } catch {
                $msg = $_.Exception.Message
                $fails++
                $delay = @(60, 120, 300)[[math]::Min($fails, 3) - 1]
                $nextTry = (Get-Date).AddSeconds($delay)
                if ($sendOk -ne $false -or $lastError -ne $msg) { Write-Log "Node-RED nicht erreichbar: $msg (naechster Versuch in $delay s)" }
                $sendOk = $false; $lastError = $msg; $sentWant = ''
            }
            $state.LastSend = $lastSend.ToString('o'); $state.LastSendOk = $sendOk; $state.LastError = $lastError; $state.PlugReported = $plugReported
            $state.NextTry = $(if ($nextTry -gt (Get-Date)) { $nextTry.ToString('o') } else { '' })
            Write-State $state
        } elseif ($DryRun -and $want -ne $sentWant) {
            Write-Log "DryRun: wuerde '$want' an $($cfg.NodeRedUrl) senden"; $sentWant = $want
        }

        # On mains the power source event (Kernel-Power 105) starts the check anyway and at the right moment.
        if ($pauseChanged -and -not $b.Ac) { Invoke-RefreshRateCheck }
        $prevWant = $want
        $old = [pscustomobject]$state
        if ($Once) { break }
        $poll = if ($away) { [math]::Max(60, $cfg.PollSeconds) } else { $cfg.PollSeconds }
        $sleep = $poll - ((Get-Date) - $roundStart).TotalSeconds
        if ($sleep -gt 0) { Start-Sleep -Milliseconds ([int]($sleep * 1000)) }
    }
}
catch { Write-Log "Fehler: $($_.Exception.Message)"; throw }
finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
