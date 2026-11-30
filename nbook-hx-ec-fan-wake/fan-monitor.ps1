# Fan monitor for Nbook HX: prints the live fan speeds from the embedded controller (EC) as one JSON line per sample.
#
# READ-ONLY EC access (command 0x80 only): the C# class below blocks every other write to the EC ports.
# Registers: fan 1 = EC[0x76]*256 + EC[0x77], fan 2 = EC[0x79]*256 + EC[0x7A] (rpm, big endian),
#            EC[0x70] = temperature the EC regulates on (deg C), EC[0x40] = 0x00 means the stuck state the wake fix repairs.
#
# Driver: uses inpoutx64.sys. The script starts the driver only while it runs and sets the start type back to
# "disabled" immediately after starting it, so the driver is gone after a reboot at the latest. On exit it stops the driver.
# The device handle is opened per sample only, and every sample holds the mutex Global\NbookHxEcAccess, which
# ec-wake-fix.ps1 holds for its whole check. The wake fix always wins: a sample waits at most 100 ms, else it is skipped.
#
# Run as administrator. Examples:
#   powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -Once          # one sample (self-test)
#   powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -IntervalMs 1000
# Output, one line per sample:
#   {"Time":"14:38:45","Rpm1":2010,"Rpm2":2207,"TempC":54,"Reg40":17}
#   {"Time":"14:38:47","Error":"..."}     or     {"Busy":true}   (wake fix holds the EC)
param(
    [int]$IntervalMs = 2000,
    [int]$ParentPid = 0,      # exit when this process is gone
    [string]$StopEvent = '',  # name of an EventWaitHandle; exit when it is set
    [switch]$Once             # one sample, then exit (self-test)
)
$ErrorActionPreference = 'Stop'
$MutexName = 'Global\NbookHxEcAccess'

if (-not ('EcRead' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class EcRead {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004;
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008;
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80;
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    // Returns null on success, else an error text.
    public static string Open() {
        Close();
        h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (h.IsInvalid) { int e = Marshal.GetLastWin32Error(); h.Dispose(); h = null; return "CreateFile Fehler " + e; }
        return null;
    }
    public static void Close() { if (h != null) { h.Dispose(); h = null; } }
    static byte In(ushort port) { byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); int r; if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN"); return b[0]; }
    // Read-only: only the read command 0x80 to the command port and addresses to the data port are allowed.
    static void Out(ushort port, byte val) {
        if (!((port == SC && val == RD_EC) || port == DATA)) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); b[2] = val; int r;
        if (!DeviceIoControl(h, IOCTL_WRITE_PORT_UCHAR, b, 3, null, 0, out r, IntPtr.Zero)) throw new Exception("OUT");
    }
    static bool Wait(byte mask, byte want, int ms) { var sw = Stopwatch.StartNew(); while (sw.ElapsedMilliseconds < ms) { if ((In(SC) & mask) == want) return true; } return false; }
    static bool Idle() { for (int a = 0; a < 20; a++) { if (Wait((byte)(IBF | OBF), 0, 20)) return true; System.Threading.Thread.Sleep(2); } return false; }
    // Returns 0..255, or -1 if the EC did not answer.
    public static int Read(byte addr) {
        if (h == null) return -1;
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
}
'@
}

# Mutex shared with ec-wake-fix.ps1. The fix runs as SYSTEM, the app as administrator: grant both full access,
# otherwise the default DACL of whichever process creates it first may lock the other one out.
function New-EcMutex {
    $sec = New-Object System.Security.AccessControl.MutexSecurity
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
        $id = New-Object System.Security.Principal.SecurityIdentifier $sid
        $sec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule($id, 'FullControl', 'Allow')))
    }
    $created = $false
    New-Object System.Threading.Mutex($false, $MutexName, [ref]$created, $sec)
}
# Returns $true if the mutex was obtained (an abandoned mutex counts as obtained).
function Enter-EcMutex($mutex, [int]$ms) {
    if (-not $mutex) { return $false }
    try { return $mutex.WaitOne($ms) }
    catch [System.Threading.AbandonedMutexException] { return $true }
}

function Write-Line($obj) {
    [Console]::Out.WriteLine(($obj | ConvertTo-Json -Compress))
    [Console]::Out.Flush()
}

# Starts the driver if it is not running and sets the start type back to "disabled" right away.
function Ensure-Driver {
    $svc = Get-Service inpoutx64 -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') { return }
    & sc.exe config inpoutx64 start= demand | Out-Null
    & sc.exe start inpoutx64 | Out-Null
    & sc.exe config inpoutx64 start= disabled | Out-Null
    Start-Sleep -Milliseconds 800
}

# Reads a big endian 16-bit value; re-reads the high byte to catch a carry between the two reads.
function Read-Word([byte]$hiAddr, [byte]$loAddr) {
    for ($a = 0; $a -lt 2; $a++) {
        $hi = [EcRead]::Read($hiAddr); $lo = [EcRead]::Read($loAddr); $hi2 = [EcRead]::Read($hiAddr)
        if ($hi -lt 0 -or $lo -lt 0 -or $hi2 -lt 0) { continue }
        if ($hi -eq $hi2) { return $hi * 256 + $lo }
    }
    $null
}
function Get-ByteOrNull([byte]$addr) { $v = [EcRead]::Read($addr); if ($v -lt 0) { $null } else { $v } }

function Get-Sample {
    $time = (Get-Date).ToString('HH:mm:ss')
    if (-not (Enter-EcMutex $script:mutex 100)) { Write-Line ([ordered]@{ Busy = $true }); return }
    try {
        Ensure-Driver
        $e = [EcRead]::Open()
        if ($e) { Write-Line ([ordered]@{ Time = $time; Error = $e }); return }
        try {
            $s = [ordered]@{
                Time  = $time
                Rpm1  = Read-Word 0x76 0x77
                Rpm2  = Read-Word 0x79 0x7A
                TempC = Get-ByteOrNull 0x70
                Reg40 = Get-ByteOrNull 0x40
            }
        } finally { [EcRead]::Close() }
        Write-Line $s
    } catch {
        Write-Line ([ordered]@{ Time = $time; Error = $_.Exception.Message })
    } finally {
        $script:mutex.ReleaseMutex()
    }
}

if (-not (Get-Service inpoutx64 -ErrorAction SilentlyContinue)) {
    Write-Line ([ordered]@{ Error = 'inpoutx64 nicht installiert' })
    exit 0
}

$script:mutex = $null
try { $script:mutex = New-EcMutex } catch { Write-Line ([ordered]@{ Error = "Mutex nicht verfuegbar: $($_.Exception.Message)" }) }
$evt = $null
if ($StopEvent) { try { $evt = [System.Threading.EventWaitHandle]::OpenExisting($StopEvent) } catch { $evt = $null } }

try {
    do {
        try { Get-Sample } catch { break }   # writing to stdout failed: the parent is gone or closed the pipe
        if ($Once) { break }
        if ($ParentPid -and -not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
        # sleep, but wake up immediately when the app sets the stop event
        if ($evt) { if ($evt.WaitOne($IntervalMs)) { break } } else { Start-Sleep -Milliseconds $IntervalMs }
    } while ($true)
}
finally {
    [EcRead]::Close()
    # Stop the driver; hold the mutex (max. 5 s) so a running wake fix check is not cut off.
    $got = $false
    try { $got = Enter-EcMutex $script:mutex 5000 } catch { }
    try {
        & sc.exe stop inpoutx64 | Out-Null
        & sc.exe config inpoutx64 start= disabled | Out-Null
    } finally {
        if ($got) { try { $script:mutex.ReleaseMutex() } catch { } }
        if ($script:mutex) { $script:mutex.Dispose() }
        if ($evt) { $evt.Dispose() }
    }
}
