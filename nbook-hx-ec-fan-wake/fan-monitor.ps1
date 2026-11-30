# Fan monitor for Nbook HX: prints the live fan speeds from the embedded controller (EC) as one JSON line per sample.
#
# READ-ONLY EC access (command 0x80 only): the C# class below blocks every other write to the EC ports.
# Registers: fan 1 = EC[0x76]*256 + EC[0x77], fan 2 = EC[0x79]*256 + EC[0x7A] (rpm, big endian),
#            EC[0x70] = temperature the EC regulates on (deg C), EC[0x40] = 0x00 means the stuck state the wake fix repairs.
#
# Driver: PawnIO with the module LpcACPIEC (ports 0x62/0x66 only), see ec-pawnio.ps1. PawnIO stays installed and
# running; nothing is started or stopped here. Every sample holds the EC lock (Global\NbookHxEcAccess +
# Global\Access_EC). ec-wake-fix.ps1 holds it for its whole check and always wins: a sample waits at most 100 ms,
# else it is skipped.
#
# Run as administrator. Examples:
#   powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -Once          # one sample (self-test)
#   powershell -ExecutionPolicy Bypass -File .\fan-monitor.ps1 -IntervalMs 1000
# Output, one line per sample:
#   {"Time":"14:38:45","Rpm1":2010,"Rpm2":2207,"TempC":54,"Reg40":17}
#   {"Time":"14:38:47","Error":"..."}     or     {"Busy":true}   (wake fix or another EC user holds the EC)
param(
    [int]$IntervalMs = 2000,
    [int]$ParentPid = 0,      # exit when this process is gone
    [string]$StopEvent = '',  # name of an EventWaitHandle; exit when it is set
    [switch]$Once             # one sample, then exit (self-test)
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'ec-pawnio.ps1')

Add-EcTypes 'EcRead' @'
public static class EcRead {
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80;
    static byte In(ushort port) { return PawnIoEc.In(port); }
    // Read-only: only the read command 0x80 to the command port and addresses to the data port are allowed.
    static void Out(ushort port, byte val) {
        if (!((port == SC && val == RD_EC) || port == DATA)) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        PawnIoEc.Out(port, val);
    }
    static bool Wait(byte mask, byte want, int ms) { var sw = Stopwatch.StartNew(); while (sw.ElapsedMilliseconds < ms) { if ((In(SC) & mask) == want) return true; } return false; }
    static bool Idle() { for (int a = 0; a < 20; a++) { if (Wait((byte)(IBF | OBF), 0, 20)) return true; System.Threading.Thread.Sleep(2); } return false; }
    // Returns 0..255, or -1 if the EC did not answer.
    public static int Read(byte addr) {
        if (!PawnIoEc.IsOpen) return -1;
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

function Write-Line($obj) {
    [Console]::Out.WriteLine(($obj | ConvertTo-Json -Compress))
    [Console]::Out.Flush()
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
    $got = Enter-EcLock 100
    if (-not (Test-EcLockComplete $got)) { Exit-EcLock $got; Write-Line ([ordered]@{ Busy = $true }); return }
    try {
        $e = Open-Ec
        if ($e) { Write-Line ([ordered]@{ Time = $time; Error = $e }); return }
        try {
            $s = [ordered]@{
                Time  = $time
                Rpm1  = Read-Word 0x76 0x77
                Rpm2  = Read-Word 0x79 0x7A
                TempC = Get-ByteOrNull 0x70
                Reg40 = Get-ByteOrNull 0x40
            }
        } finally { Close-Ec }
        Write-Line $s
    } catch {
        Write-Line ([ordered]@{ Time = $time; Error = $_.Exception.Message })
    } finally {
        Exit-EcLock $got
    }
}

$missing = Test-PawnIo
if ($missing) {
    Write-Line ([ordered]@{ Error = $missing })
    exit 0
}
if ($script:EcMutexes.Count -ne 2) { Write-Line ([ordered]@{ Error = 'EC-Mutex nicht verfuegbar' }); exit 0 }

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
    Close-Ec
    foreach ($m in $script:EcMutexes) { $m.Dispose() }
    if ($evt) { $evt.Dispose() }
}
