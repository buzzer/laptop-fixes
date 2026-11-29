# EC monitor for the standby test. EC access is READ-ONLY; the only state change is the optional
# -SwitchPlan, which calls the firmware's own WMI method SetOemPowerSwitch.
# Samples a few EC registers (ACPI EC protocol, command 0x80 only) plus CPU Tctl via LibreHardwareMonitorLib
# every few seconds into a CSV. Detects resume from standby (gap in sampling) and then runs a CPU load phase.
# inpoutx64 stays running only while this script runs and is set back to disabled at the end.
# Stop early: create the file STOP next to the CSV, or close the window (then run: sc.exe config inpoutx64 start= disabled).
param(
    [string]$Csv,
    [string]$LhmDir,
    [int]$IntervalSec = 3,
    [int]$MaxMinutes = 25,
    [int]$LoadSeconds = 90,
    # Optional mode-switch test via the firmware's own WMI method SetOemPowerSwitch (root\wmi).
    # Format: "secondsAfterLoadStart:u8Input,..." e.g. "60:0,120:2". Only values 0,1,2 are accepted.
    [string]$SwitchPlan = '',
    # >= 0: start the load phase this many seconds after the monitor starts, without waiting for a resume
    [int]$LoadAfterStartSec = -1
)
$ErrorActionPreference = 'Stop'
$switches = New-Object System.Collections.Generic.List[object]
if ($SwitchPlan) {
    foreach ($t in ($SwitchPlan -split ',')) {
        $p = $t.Trim() -split ':'; $v = [int]$p[1]
        if ($v -notin 0, 1, 2) { throw "Ungueltiger Moduswert $v" }
        $switches.Add([pscustomobject]@{ At = [int]$p[0]; Value = [byte]$v; Done = $false })
    }
}
function Invoke-OemSwitch([byte]$v) {
    $inst = Get-CimInstance -Namespace root\wmi -ClassName SetOemPowerSwitch | Select-Object -First 1
    Invoke-CimMethod -InputObject $inst -MethodName SetOemPowerSwitch -Arguments @{ u8Input = $v } | Out-Null
}
$action = ''

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class EcPort {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004;
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008;
    const ushort EC_SC = 0x66, EC_DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80;
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    public static string Open() { h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero); return h.IsInvalid ? ("CreateFile Fehler " + Marshal.GetLastWin32Error()) : null; }
    public static void Close() { if (h != null) h.Dispose(); }
    public static byte In(ushort port) { byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); int r; if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN"); return b[0]; }
    static void Out(ushort port, byte val) {
        if (!((port == EC_SC && val == RD_EC) || port == EC_DATA)) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); b[2] = val; int r;
        if (!DeviceIoControl(h, IOCTL_WRITE_PORT_UCHAR, b, 3, null, 0, out r, IntPtr.Zero)) throw new Exception("OUT");
    }
    static bool WaitStatus(byte mask, byte want, int ms) { var sw = Stopwatch.StartNew(); while (sw.ElapsedMilliseconds < ms) { if ((In(EC_SC) & mask) == want) return true; } return false; }
    public static int Read(byte addr) {
        for (int a = 0; a < 20; a++) {
            if (!WaitStatus((byte)(IBF | OBF), 0, 20)) { System.Threading.Thread.Sleep(2); continue; }
            Out(EC_SC, RD_EC);
            if (!WaitStatus(IBF, 0, 50)) return -1;
            Out(EC_DATA, addr);
            if (!WaitStatus(OBF, OBF, 50)) return -1;
            return In(EC_DATA);
        }
        return -2;
    }
}
'@

$regs = [ordered]@{ PWMD = 0x7C; ECWR = 0x80; TSRC = 0x70; T62 = 0x62; T6F = 0x6F; T72 = 0x72; TSHT = 0x64; TSLT = 0x65; TSSR = 0x66; FNS1 = 0x4B; R4D = 0x4D; FNS2 = 0x4F; RPM1H = 0x76; RPM1L = 0x77; RPM2H = 0x79; RPM2L = 0x7A; SSD = 0x40 }
$stopFile = Join-Path (Split-Path $Csv) 'STOP'
Remove-Item $stopFile -ErrorAction SilentlyContinue

# CPU temperature (Tctl) from LibreHardwareMonitorLib, for comparison with the EC's TSRC
$cpu = $null; $tctl = $null
try {
    Add-Type -Path (Join-Path $LhmDir 'LibreHardwareMonitorLib.dll')
    $comp = New-Object LibreHardwareMonitor.Hardware.Computer; $comp.IsCpuEnabled = $true; $comp.Open()
    $cpu = $comp.Hardware | Where-Object { $_.HardwareType -eq 'Cpu' } | Select-Object -First 1
    $cpu.Update(); $tctl = $cpu.Sensors | Where-Object { $_.SensorType -eq 'Temperature' -and $_.Name -match 'Tctl' } | Select-Object -First 1
    $pkg = $cpu.Sensors | Where-Object { $_.SensorType -eq 'Power' -and $_.Name -eq 'Package' } | Select-Object -First 1
} catch { Write-Host "Hinweis: CPU-Temperatur nicht verfuegbar: $($_.Exception.Message)" }

$jobs = @(); $phase = 'start'; $loadUntil = $null; $resumeAt = $null
& sc.exe config inpoutx64 start= demand | Out-Null
& sc.exe start inpoutx64 | Out-Null; Start-Sleep -Milliseconds 800
try {
    $err = [EcPort]::Open(); if ($err) { throw $err }
    'Zeit;Phase;Luecke_s;Tctl;CpuW;' + (($regs.Keys) -join ';') + ';RPM1;RPM2;Timeouts;Aktion' | Set-Content $Csv -Encoding UTF8
    $end = (Get-Date).AddMinutes($MaxMinutes); $last = Get-Date
    if ($LoadAfterStartSec -ge 0) { $resumeAt = (Get-Date).AddSeconds($LoadAfterStartSec - 20) }   # load without standby
    Write-Host "Monitor laeuft bis $($end.ToString('HH:mm:ss')). Jetzt Standby ausloesen (Deckel zu oder Start > Energie > Energie sparen)." -ForegroundColor Cyan
    while ((Get-Date) -lt $end -and -not (Test-Path $stopFile)) {
        $now = Get-Date; $gap = ($now - $last).TotalSeconds; $last = $now
        if ($gap -gt [Math]::Max(20, 4 * $IntervalSec)) {
            $end = $end.AddSeconds($gap)   # time spent asleep does not count
            $phase = 'aufgewacht'; $resumeAt = $now
            Write-Host ("{0:HH:mm:ss}  Aufwachen erkannt (Luecke {1:N0} s). Last startet in 20 s." -f $now, $gap) -ForegroundColor Yellow
        }
        if ($resumeAt -and -not $loadUntil -and ($now - $resumeAt).TotalSeconds -ge 20) {
            $n = [Environment]::ProcessorCount
            $jobs = 1..$n | ForEach-Object { Start-Job -ArgumentList $LoadSeconds { param($s) $e = (Get-Date).AddSeconds($s); $x = 0; while ((Get-Date) -lt $e) { $x = [Math]::Sqrt($x + 1.5) } } }
            $loadUntil = $now.AddSeconds($LoadSeconds); $phase = 'last'
            Write-Host ("{0:HH:mm:ss}  Last auf {1} Threads fuer {2} s" -f $now, $n, $LoadSeconds) -ForegroundColor Yellow
        }
        $action = ''
        if ($loadUntil) {
            $sinceLoad = ($now - $loadUntil.AddSeconds(-$LoadSeconds)).TotalSeconds
            foreach ($sw in $switches) {
                if (-not $sw.Done -and $sinceLoad -ge $sw.At) {
                    $sw.Done = $true
                    try { Invoke-OemSwitch $sw.Value; $action = "SetOemPowerSwitch($($sw.Value))" }
                    catch { $action = "SetOemPowerSwitch($($sw.Value)) FEHLER: $($_.Exception.Message)" }
                    Write-Host ("{0:HH:mm:ss}  {1}" -f $now, $action) -ForegroundColor Magenta
                }
            }
        }
        if ($loadUntil -and $now -gt $loadUntil -and $phase -eq 'last') { $phase = 'nach-last'; $jobs | Remove-Job -Force -ErrorAction SilentlyContinue; $jobs = @() }

        $vals = @(); $to = 0
        foreach ($a in $regs.Values) { $v = [EcPort]::Read([byte]$a); if ($v -lt 0) { $to++; $vals += , $null } else { $vals += , $v } }
        $rpm1 = if ($null -ne $vals[12] -and $null -ne $vals[13]) { $vals[12] * 256 + $vals[13] } else { '' }
        $rpm2 = if ($null -ne $vals[14] -and $null -ne $vals[15]) { $vals[14] * 256 + $vals[15] } else { '' }
        $t = ''; $w = ''
        if ($cpu) { $cpu.Update(); if ($tctl) { $t = [Math]::Round($tctl.Value, 1) }; if ($pkg) { $w = [Math]::Round($pkg.Value, 1) } }
        $line = ('{0:HH:mm:ss};{1};{2:N0};{3};{4};' -f $now, $phase, $gap, $t, $w) + ($vals -join ';') + ";$rpm1;$rpm2;$to;$action"
        Add-Content $Csv $line -Encoding UTF8
        Write-Host ("{0:HH:mm:ss} {1,-10} Tctl={2,5} CPU={3,5}W  TSRC={4,3}  FNS1={5,3} 0x4D={6,3}  RPM1={7,5} RPM2={8,5}  PWMD={9} ECWR={10}" -f $now, $phase, $t, $w, $vals[2], $vals[9], $vals[10], $rpm1, $rpm2, $vals[0], $vals[1])
        Start-Sleep -Seconds $IntervalSec
    }
}
catch { Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red; Add-Content $Csv "# FEHLER: $($_.Exception.Message)" }
finally {
    $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
    [EcPort]::Close()
    & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 500
    & sc.exe config inpoutx64 start= disabled | Out-Null
    $svc = Get-Service inpoutx64
    Add-Content $Csv "# Ende $(Get-Date -Format 'HH:mm:ss'); Treiber: $($svc.Status), $($svc.StartType)"
    Write-Host "Treiber: $($svc.Status), $($svc.StartType). Fenster schliesst in 30 s." -ForegroundColor Cyan
    Start-Sleep -Seconds 30
}
