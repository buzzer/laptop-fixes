# READ-ONLY: full EC RAM snapshots (0x00..0xBF) in three phases: idle, under load, cooling down.
# ACPI EC protocol, command 0x80 only. inpoutx64 runs only during this script and is disabled afterwards.
# Output: one CSV row per snapshot pass: Label;Phase;Pass;Zeit;Tctl;B00..BBF  (empty = timeout)
param([string]$Csv, [string]$Label, [string]$LhmDir, [int]$IdleSec = 20, [int]$LoadSec = 150, [int]$CoolSec = 60, [int]$To = 0xBF)
$ErrorActionPreference = 'Stop'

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

$cpu = $null; $tctl = $null
try {
    Add-Type -Path (Join-Path $LhmDir 'LibreHardwareMonitorLib.dll')
    $comp = New-Object LibreHardwareMonitor.Hardware.Computer; $comp.IsCpuEnabled = $true; $comp.Open()
    $cpu = $comp.Hardware | Where-Object { $_.HardwareType -eq 'Cpu' } | Select-Object -First 1
    $cpu.Update(); $tctl = $cpu.Sensors | Where-Object { $_.SensorType -eq 'Temperature' -and $_.Name -match 'Tctl' } | Select-Object -First 1
} catch { }

function Get-Tctl { if ($cpu) { $cpu.Update(); [Math]::Round($tctl.Value, 1) } else { '' } }
function Save-Snapshot([string]$phase) {
    for ($pass = 1; $pass -le 2; $pass++) {
        $t = Get-Tctl; $vals = New-Object string[] ($To + 1); $fails = 0
        for ($a = 0; $a -le $To; $a++) {
            $v = [EcPort]::Read([byte]$a)
            if ($v -lt 0) { $fails++; $vals[$a] = '' } else { $vals[$a] = [string]$v }
            if ($fails -ge 30) { throw "Zu viele Zeitueberschreitungen ($fails) in Phase $phase, Abbruch" }
            if ($a % 16 -eq 15) { Start-Sleep -Milliseconds 5 }
        }
        Add-Content $Csv ("{0};{1};{2};{3:HH:mm:ss};{4};" -f $Label, $phase, $pass, (Get-Date), $t) -NoNewline -Encoding UTF8
        Add-Content $Csv ($vals -join ';') -Encoding UTF8
        Write-Host ("{0:HH:mm:ss}  {1} Durchlauf {2}: Tctl={3}  Zeitueberschreitungen={4}" -f (Get-Date), $phase, $pass, $t, $fails)
        Start-Sleep -Milliseconds 500
    }
}

$jobs = @()
& sc.exe config inpoutx64 start= demand | Out-Null
& sc.exe start inpoutx64 | Out-Null; Start-Sleep -Milliseconds 800
try {
    $err = [EcPort]::Open(); if ($err) { throw $err }
    if (-not (Test-Path $Csv)) { 'Label;Phase;Pass;Zeit;Tctl;' + ((0..$To | ForEach-Object { 'B{0:X2}' -f $_ }) -join ';') | Set-Content $Csv -Encoding UTF8 }
    Start-Sleep -Seconds $IdleSec
    Save-Snapshot 'leerlauf'
    $n = [Environment]::ProcessorCount
    $jobs = 1..$n | ForEach-Object { Start-Job -ArgumentList $LoadSec { param($s) $e = (Get-Date).AddSeconds($s); $x = 0; while ((Get-Date) -lt $e) { $x = [Math]::Sqrt($x + 1.5) } } }
    Write-Host "Last auf $n Threads fuer $LoadSec s" -ForegroundColor Yellow
    Start-Sleep -Seconds ($LoadSec - 25)
    Save-Snapshot 'last'
    $jobs | Remove-Job -Force -ErrorAction SilentlyContinue; $jobs = @()
    Start-Sleep -Seconds $CoolSec
    Save-Snapshot 'abkuehlen'
}
catch { Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red; Add-Content $Csv "# FEHLER ($Label): $($_.Exception.Message)" }
finally {
    $jobs | Remove-Job -Force -ErrorAction SilentlyContinue
    [EcPort]::Close()
    & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 500
    & sc.exe config inpoutx64 start= disabled | Out-Null
    $svc = Get-Service inpoutx64
    Add-Content $Csv "# Ende $Label $(Get-Date -Format 'HH:mm:ss'); Treiber: $($svc.Status), $($svc.StartType)"
    Write-Host "Treiber: $($svc.Status), $($svc.StartType). Fenster schliesst in 15 s." -ForegroundColor Cyan
    Start-Sleep -Seconds 15
}
