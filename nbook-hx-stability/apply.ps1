# Applies the Nbook HX stability measures (see README.md). Idempotent; remembers the original values
# in C:\ProgramData\NbookHxStability\state.json so that uninstall.ps1 can restore them.
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1                 # default measures
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -WhatIf         # show what would change
#   powershell -ExecutionPolicy Bypass -File .\apply.ps1 -Measures CrashDump,NvmeApst
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('CrashDump', 'AmdUpdateTasks', 'GpioDriver', 'SlateIndicator', 'NvmeApst', 'Inpoutx64',
                 'RodeConnect', 'TdrDelay', 'NoIdleSleep')]
    [string[]]$Measures = @('CrashDump', 'AmdUpdateTasks', 'GpioDriver', 'SlateIndicator', 'Inpoutx64')
)
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Bitte als Administrator ausfuehren.' }

$stateDir = 'C:\ProgramData\NbookHxStability'
$stateFile = Join-Path $stateDir 'state.json'
New-Item -ItemType Directory -Force $stateDir | Out-Null

# --- state (original values, only stored the first time) ---
$state = @{}
if (Test-Path $stateFile) {
    (Get-Content $stateFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $state[$_.Name] = $_.Value }
}
function Save-Original([string]$key, $value) { if (-not $state.ContainsKey($key)) { $state[$key] = $value } }
function Write-State { if (-not $WhatIfPreference) { $state | ConvertTo-Json -Depth 6 | Set-Content -Path $stateFile -Encoding UTF8 } }
function Say([string]$m) { Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) }
# Loaded JSON gives PSCustomObject, values set in this run are hashtables; normalize to a hashtable.
function ConvertTo-Map($o) {
    if ($o -is [System.Collections.IDictionary]) { return $o }
    $m = @{}; if ($o) { $o.PSObject.Properties | ForEach-Object { $m[$_.Name] = $_.Value } }; return $m
}
function Set-StateMap([string]$group, [string]$key, $value) { $m = ConvertTo-Map $state[$group]; $m[$key] = $value; $state[$group] = $m }
$bootId = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('yyyyMMddHHmmss')

# powercfg /qh prints AC first, then DC as "...: 0x00000000" (language independent parse)
function Get-PowerValue([string]$sub, [string]$setting) {
    $lines = & powercfg /qh SCHEME_CURRENT $sub $setting 2>$null
    $vals = @($lines | ForEach-Object { if ($_ -match ':\s*0x([0-9a-fA-F]{8})\s*$') { [Convert]::ToInt64($Matches[1], 16) } })
    if ($vals.Count -ge 2) { return @{ ac = $vals[-2]; dc = $vals[-1] } }
    return $null
}
function Set-PowerValue([string]$sub, [string]$setting, [long]$ac, [long]$dc) {
    & powercfg /setacvalueindex SCHEME_CURRENT $sub $setting $ac
    & powercfg /setdcvalueindex SCHEME_CURRENT $sub $setting $dc
    & powercfg /setactive SCHEME_CURRENT
}

$SUB_DISK = '0012ee47-9041-4b5d-9b77-535fba8b1442'
$NvmeSettings = [ordered]@{
    'Primary NVMe Idle Timeout'                    = 'd639518a-e56d-4345-8af2-b9f32fb26109'
    'Secondary NVMe Idle Timeout'                  = 'd3d55efd-c1ff-424e-9dc3-441be7833010'
    'Primary NVMe Power State Transition Latency'   = 'fc95af4d-40e7-4b6d-835a-56d131dbc80e'
    'Secondary NVMe Power State Transition Latency' = 'dbc9e238-6de9-49e3-92cd-8c2b4946b472'
}

foreach ($m in $Measures) {
    Say "== $m =="
    switch ($m) {

        'CrashDump' {
            # Kernel memory dump instead of minidump/complete dump (fits the pagefile, readable with WinDbg)
            $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl'
            $cur = (Get-ItemProperty $k).CrashDumpEnabled
            Save-Original 'CrashDumpEnabled' $cur
            if ($cur -eq 2) { Say 'Kernel-Speicherabbild ist bereits aktiv.' }
            elseif ($PSCmdlet.ShouldProcess($k, "CrashDumpEnabled $cur -> 2")) {
                Set-ItemProperty $k -Name CrashDumpEnabled -Value 2 -Type DWord; Say "CrashDumpEnabled $cur -> 2 (wirksam nach Neustart)"; Set-StateMap 'PendingReboot' 'CrashDump' $bootId
            }
        }

        'AmdUpdateTasks' {
            # AMD Software re-creates AMDInstallLauncher after wake/logon; it has no trigger and is harmless,
            # disabling is cosmetic. "Check For Updates" can reinstall newer chipset/GPU drivers.
            $orig = @{}
            foreach ($n in 'AMD Install Manager - Check For Updates', 'AMDInstallLauncher') {
                $t = Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue
                if (-not $t) { Say "Aufgabe '$n' nicht vorhanden."; continue }
                $orig[$n] = [string]$t.State
                if ($t.State -eq 'Disabled') { Say "Aufgabe '$n' ist bereits deaktiviert." }
                elseif ($PSCmdlet.ShouldProcess($n, 'Disable-ScheduledTask')) { $t | Disable-ScheduledTask | Out-Null; Say "Aufgabe '$n' deaktiviert." }
            }
            Save-Original 'AmdUpdateTasks' $orig
        }

        'GpioDriver' {
            # Keep AMD GPIO driver 2.2.0.136 (chipset 8.08.12.551). 2.2.0.137 showed a GPIO interrupt storm
            # (DPC_WATCHDOG_VIOLATION 0x133 on wake, stack amdgpio2 -> msgpioclx). Newer packages are exported, then removed.
            $drv = @(Get-WindowsDriver -Online | Where-Object { $_.OriginalFileName -match '\\amdgpio2\.inf$' })
            $keep = $drv | Where-Object { $_.Version -eq '2.2.0.136' }
            $newer = @($drv | Where-Object { [version]$_.Version -gt [version]'2.2.0.136' })
            Say ('Im Treiberspeicher: ' + (($drv | ForEach-Object { "$($_.Driver)=$($_.Version)" }) -join ', '))
            if (-not $keep) {
                Write-Warning 'amdgpio2 2.2.0.136 fehlt im Treiberspeicher. Zuerst AMD Chipset Software 8.08.12.551 installieren (siehe README), dann erneut ausfuehren.'
                break
            }
            $removed = @(); if ($state.ContainsKey('GpioRemoved')) { $removed = @($state['GpioRemoved']) }
            foreach ($d in $newer) {
                $bk = Join-Path $stateDir ("driver-backup\amdgpio2-" + $d.Version)
                if ($PSCmdlet.ShouldProcess("$($d.Driver) ($($d.Version))", 'exportieren und aus dem Treiberspeicher entfernen')) {
                    New-Item -ItemType Directory -Force $bk | Out-Null
                    & pnputil /export-driver $d.Driver $bk | Out-Null
                    & pnputil /delete-driver $d.Driver /uninstall | Out-Null
                    $removed += [pscustomobject]@{ Version = $d.Version; Inf = (Join-Path $bk 'amdgpio2.inf') }
                    Say "amdgpio2 $($d.Version) gesichert nach $bk und entfernt (Neustart noetig)."
                    Set-StateMap 'PendingReboot' 'GpioDriver' $bootId
                }
            }
            if (-not $newer) { Say 'Keine neuere amdgpio2-Version im Treiberspeicher, nichts zu tun.' }
            $state['GpioRemoved'] = $removed
            & pnputil /scan-devices | Out-Null
            $act = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -eq 'AMD GPIO Controller' }
            Say "AMD GPIO Controller aktiv: $($act.DriverVersion)"
        }

        'SlateIndicator' {
            # "GPIO-Laptop/Slate-Indikatortreiber" (ACPI\INT33D3) is attached to the GPIO controller.
            # Windows marks it as required system device, so it needs /force. No tablet mode switching afterwards.
            $dev = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'ACPI\INT33D3*' } | Select-Object -First 1
            if (-not $dev) { Say 'Slate-Indikator (ACPI\INT33D3) nicht vorhanden.'; break }
            Save-Original 'SlateIndicator' @{ InstanceId = $dev.InstanceId; WasDisabled = ([string]$dev.Problem -eq 'CM_PROB_DISABLED') }
            if ([string]$dev.Problem -eq 'CM_PROB_DISABLED') { Say 'Slate-Indikator ist bereits deaktiviert.' }
            elseif ($PSCmdlet.ShouldProcess($dev.InstanceId, 'pnputil /disable-device /force')) {
                & pnputil /disable-device $dev.InstanceId /force | Out-Null; Say 'Slate-Indikator deaktiviert (wirksam nach Neustart).'; Set-StateMap 'PendingReboot' 'SlateIndicator' $bootId
            }
        }

        'NvmeApst' {
            # Optional: stop the NVMe SSD (MAXIO controller) from entering deep idle states PS3/PS4 on its own.
            # Background: Storport 557 "IO took more than 30000 ms" -> system freezes, registry flush errors, NTFS 55.
            # NOT needed here: the Storport 557 events turned out to be resume artifacts (analysis/SSD-Haenger.md).
            $orig = @{}
            foreach ($name in $NvmeSettings.Keys) {
                $g = $NvmeSettings[$name]; $v = Get-PowerValue $SUB_DISK $g
                if ($v) { $orig[$g] = $v }
                if ($v -and $v.ac -eq 0 -and $v.dc -eq 0) { Say "$name ist bereits 0."; continue }
                if ($PSCmdlet.ShouldProcess($name, 'Netz und Akku -> 0')) { Set-PowerValue $SUB_DISK $g 0 0; Say "$name -> 0 (vorher Netz=$($v.ac) Akku=$($v.dc))" }
            }
            Save-Original 'NvmeApst' $orig
        }

        'Inpoutx64' {
            # Generic port I/O driver, known as vulnerable. The fix nbook-hx-ec-fan-wake starts it only for a few seconds.
            $svc = 'HKLM:\SYSTEM\CurrentControlSet\Services\inpoutx64'
            if (-not (Test-Path $svc)) { Say 'Dienst inpoutx64 nicht installiert.'; break }
            $start = (Get-ItemProperty $svc).Start
            Save-Original 'Inpoutx64Start' $start
            if ($start -eq 4) { Say 'inpoutx64 ist bereits deaktiviert.' }
            elseif ($PSCmdlet.ShouldProcess('inpoutx64', "Start $start -> 4 (deaktiviert)")) {
                & sc.exe config inpoutx64 start= disabled | Out-Null; & sc.exe stop inpoutx64 2>$null | Out-Null; Say 'inpoutx64 deaktiviert.'
            }
        }

        'RodeConnect' {
            # Optional: virtual audio device of RODE Connect (kernel driver rodeconnectvad.sys). The USB microphone keeps working.
            $dev = Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.Service -eq 'RODEConnect_VirtualAudio' } | Select-Object -First 1
            if (-not $dev) { Say 'RODE Connect Virtual Audio nicht vorhanden.'; break }
            Save-Original 'RodeConnect' @{ InstanceId = $dev.InstanceId; WasDisabled = ([string]$dev.Problem -eq 'CM_PROB_DISABLED') }
            if ([string]$dev.Problem -eq 'CM_PROB_DISABLED') { Say 'RODE Connect ist bereits deaktiviert.' }
            elseif ($PSCmdlet.ShouldProcess($dev.InstanceId, 'Disable-PnpDevice')) { Disable-PnpDevice -InstanceId $dev.InstanceId -Confirm:$false; Say 'RODE Connect deaktiviert.' }
        }

        'TdrDelay' {
            # Optional and NOT effective here (GPU hang 0x141 still occurred with 60 s). Kept for completeness.
            $k = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
            $p = Get-ItemProperty $k
            Save-Original 'TdrDelay' @{ TdrDelay = $p.TdrDelay; TdrDdiDelay = $p.TdrDdiDelay }
            if ($PSCmdlet.ShouldProcess($k, 'TdrDelay=60, TdrDdiDelay=60')) {
                New-ItemProperty -Path $k -Name TdrDelay -PropertyType DWord -Value 60 -Force | Out-Null
                New-ItemProperty -Path $k -Name TdrDdiDelay -PropertyType DWord -Value 60 -Force | Out-Null
                Say 'TdrDelay/TdrDdiDelay = 60 (wirksam nach Neustart).'
                Set-StateMap 'PendingReboot' 'TdrDelay' $bootId
            }
        }

        'NoIdleSleep' {
            # Optional: no automatic sleep after idle (display-off still enters Modern Standby on this device).
            $v = Get-PowerValue 'SUB_SLEEP' 'STANDBYIDLE'
            Save-Original 'StandbyIdle' $v
            if ($v -and $v.ac -eq 0 -and $v.dc -eq 0) { Say 'Energie sparen nach Leerlauf ist bereits "Nie".' }
            elseif ($PSCmdlet.ShouldProcess('STANDBYIDLE', 'Netz und Akku -> 0 (Nie)')) { Set-PowerValue 'SUB_SLEEP' 'STANDBYIDLE' 0 0; Say 'Energie sparen nach Leerlauf -> Nie.' }
        }
    }
}
Write-State
Say "Ausgangswerte: $stateFile"
Say 'Fertig. Einige Aenderungen (Abbild, GPIO, Slate, TDR) wirken erst nach einem Neustart. Pruefen mit status.ps1.'
