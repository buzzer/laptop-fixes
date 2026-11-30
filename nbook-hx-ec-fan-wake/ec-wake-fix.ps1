# EC wake fix for Nbook HX (board EM_APX938_V2.0, BIOS ARB938_V00.26NE2)
#
# Problem: After Modern Standby or hibernation the embedded controller (EC) freezes its fan curve at the lowest
# active step. The firmware's ACPI method H_EC._REG, which sets EC[0x40] = 0x11 (SSD1/SSD2) and sends the EC
# command 0x86, only runs at a cold boot, not on resume.
# Fix: Repeat exactly these two _REG steps after waking, but only if EC[0x40] reads 0x00 (the stuck state).
#
# Runs as SYSTEM from a scheduled task (events Kernel-Power 507 and Power-Troubleshooter 1).
# Uses inpoutx64.sys only while the script runs and sets it back to "disabled" afterwards.
# Possible EC writes: 0x11 -> EC[0x40] (command 0x81) and the command 0x86. Everything else is read-only.
param([int]$FirstDelaySec = 5, [int]$SecondCheckSec = 40)
$ErrorActionPreference = 'Stop'
$base = Split-Path -Parent $MyInvocation.MyCommand.Path
$logFile = Join-Path $base 'ec-wake-fix.log'
function Write-Log([string]$m) {
    $line = "{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $m
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class EcFix {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004;
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008;
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80, WR_EC = 0x81, CMD_86 = 0x86;
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    public static string Open() { h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero); return h.IsInvalid ? ("CreateFile Fehler " + Marshal.GetLastWin32Error()) : null; }
    public static void Close() { if (h != null) { h.Dispose(); h = null; } }
    static byte In(ushort port) { byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); int r; if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN"); return b[0]; }
    static void Out(ushort port, byte val) {
        bool ok = (port == SC && (val == RD_EC || val == WR_EC || val == CMD_86)) || port == DATA;
        if (!ok) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); b[2] = val; int r;
        if (!DeviceIoControl(h, IOCTL_WRITE_PORT_UCHAR, b, 3, null, 0, out r, IntPtr.Zero)) throw new Exception("OUT");
    }
    static bool Wait(byte mask, byte want, int ms) { var sw = Stopwatch.StartNew(); while (sw.ElapsedMilliseconds < ms) { if ((In(SC) & mask) == want) return true; } return false; }
    static bool Idle() { for (int a = 0; a < 20; a++) { if (Wait((byte)(IBF | OBF), 0, 20)) return true; System.Threading.Thread.Sleep(2); } return false; }
    public static int Read(byte addr) {
        for (int a = 0; a < 5; a++) {
            if (!Idle()) continue;
            Out(SC, RD_EC);
            if (!Wait(IBF, 0, 50)) continue;
            Out(DATA, addr);
            if (!Wait(OBF, OBF, 50)) continue;
            return In(DATA);
        }
        return -1;
    }
    // _REG step 1: SSD1 = 1, SSD2 = 1  ->  EC[0x40] = 0x11
    public static string SetOsReady() {
        if (!Idle()) return "EC nicht frei";
        Out(SC, WR_EC);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Befehl";
        Out(DATA, 0x40);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Adresse";
        Out(DATA, 0x11);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Wert";
        return null;
    }
    // _REG step 2: ECCP = 0x86
    public static string Send86() {
        if (!Idle()) return "EC nicht frei";
        Out(SC, CMD_86);
        if (!Wait(IBF, 0, 200)) return "IBF nicht frei nach 200 ms";
        if (Wait(OBF, OBF, 100)) { In(DATA); return "Antwortbyte abgeholt"; }
        return null;
    }
}
'@

function Invoke-Check([string]$tag) {
    $v = @(1..3 | ForEach-Object { [EcFix]::Read(0x40) })
    $valid = @($v | Where-Object { $_ -ge 0 })
    $fmt = ($v | ForEach-Object { if ($_ -lt 0) { '??' } else { '0x{0:X2}' -f $_ } }) -join ' '
    if ($valid.Count -lt 2) { Write-Log "$tag 0x40 nicht lesbar ($fmt), nichts getan"; return }
    if (@($valid | Where-Object { $_ -ne 0x00 }).Count -gt 0) {
        $fan = '{0}/{1}' -f [EcFix]::Read(0x4B), [EcFix]::Read(0x4D)
        Write-Log "$tag 0x40=$fmt -> kein Haenger, nichts getan (Luefter $fan)"
        return
    }
    $r1 = [EcFix]::SetOsReady()
    Start-Sleep -Milliseconds 100
    $r2 = [EcFix]::Send86()
    Start-Sleep -Milliseconds 800
    $after = [EcFix]::Read(0x40)
    $msg = "$tag 0x40=$fmt -> Haenger erkannt; 0x11->0x40: " + $(if ($r1) { $r1 } else { 'ok' }) + '; 0x86: ' + $(if ($r2) { $r2 } else { 'ok' })
    $msg += (' ; danach 0x40=0x{0:X2}, Luefter {1}/{2}, TSRC {3} C' -f $after, [EcFix]::Read(0x4B), [EcFix]::Read(0x4D), [EcFix]::Read(0x70))
    Write-Log $msg
}

function Start-Driver { & sc.exe config inpoutx64 start= demand | Out-Null; & sc.exe start inpoutx64 | Out-Null; Start-Sleep -Milliseconds 800; $e = [EcFix]::Open(); if ($e) { throw $e } }
function Stop-Driver { [EcFix]::Close(); & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 300; & sc.exe config inpoutx64 start= disabled | Out-Null }

# Mutex shared with fan-monitor.ps1 (live fan display of the app): serializes all EC accesses.
# SYSTEM and Administrators get full access, so the app (administrator) can open it even if this script created it.
$ecMutex = $null
try {
    $sec = New-Object System.Security.AccessControl.MutexSecurity
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule((New-Object System.Security.Principal.SecurityIdentifier $sid), 'FullControl', 'Allow')))
    }
    $created = $false
    $ecMutex = New-Object System.Threading.Mutex($false, 'Global\NbookHxEcAccess', [ref]$created, $sec)
} catch { Write-Log "Mutex nicht verfuegbar: $($_.Exception.Message)" }
# The fix has priority: if the mutex is not obtained within 10 s, check anyway.
function Enter-EcMutex {
    if (-not $ecMutex) { return $false }
    $got = $false
    try { $got = $ecMutex.WaitOne(10000) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    if (-not $got) { Write-Log 'Mutex nicht erhalten, pruefe trotzdem' }
    $got
}
function Exit-EcMutex([bool]$got) { if ($got) { try { $ecMutex.ReleaseMutex() } catch { } } }

try {
    Start-Sleep -Seconds $FirstDelaySec
    $got = Enter-EcMutex
    try { Start-Driver; Invoke-Check 'Pruefung 1:' } finally { Stop-Driver; Exit-EcMutex $got }
    if ($SecondCheckSec -gt 0) {
        Start-Sleep -Seconds $SecondCheckSec
        $got = Enter-EcMutex
        try { Start-Driver; Invoke-Check 'Pruefung 2:' } finally { Stop-Driver; Exit-EcMutex $got }
    }
}
catch { Write-Log "FEHLER: $($_.Exception.Message)" }
finally {
    $svc = Get-Service inpoutx64 -ErrorAction SilentlyContinue
    if ($svc -and $svc.StartType -ne 'Disabled') { & sc.exe config inpoutx64 start= disabled | Out-Null; Write-Log 'Treiber nachtraeglich deaktiviert' }
    # keep the log short
    $all = @(Get-Content $logFile -ErrorAction SilentlyContinue)
    if ($all.Count -gt 300) { $all | Select-Object -Last 200 | Set-Content $logFile -Encoding UTF8 }
}
