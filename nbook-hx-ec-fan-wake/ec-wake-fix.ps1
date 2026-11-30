# EC wake fix for Nbook HX (board EM_APX938_V2.0, BIOS ARB938_V00.26NE2)
#
# Problem: After Modern Standby or hibernation the embedded controller (EC) freezes its fan curve at the lowest
# active step. The firmware's ACPI method H_EC._REG, which sets EC[0x40] = 0x11 (SSD1/SSD2) and sends the EC
# command 0x86, only runs at a cold boot, not on resume.
# Fix: Repeat these two _REG steps 5 s and 45 s after every wake: 0x11 -> EC[0x40] if it reads 0x00, the command
# 0x86 always. There is no readable sign of the stuck state (after hibernation EC[0x40] stays 0x11 while hanging).
#
# Runs as SYSTEM from a scheduled task (events Kernel-Power 507 and Power-Troubleshooter 1).
# EC access via PawnIO and its module LpcACPIEC (ports 0x62/0x66 only), see ec-pawnio.ps1.
# Possible EC writes: 0x11 -> EC[0x40] (command 0x81) and the command 0x86. Everything else is read-only.
param([int]$FirstDelaySec = 5, [int]$SecondCheckSec = 40)
$ErrorActionPreference = 'Stop'
$base = Split-Path -Parent $MyInvocation.MyCommand.Path
$logFile = Join-Path $base 'ec-wake-fix.log'
function Write-Log([string]$m) {
    $line = "{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $m
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

. (Join-Path $base 'ec-pawnio.ps1')

Add-EcTypes 'EcFix' @'
public static class EcFix {
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80, WR_EC = 0x81, CMD_86 = 0x86;
    static byte In(ushort port) { return PawnIoEc.In(port); }
    // Only the commands 0x80, 0x81 and 0x86 may go to the command port.
    static void Out(ushort port, byte val) {
        bool ok = (port == SC && (val == RD_EC || val == WR_EC || val == CMD_86)) || port == DATA;
        if (!ok) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        PawnIoEc.Out(port, val);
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

# Repeats both _REG steps: 0x11 -> EC[0x40] only if it reads 0x00, the command 0x86 always.
# 0x40 is no reliable sign of the stuck state: after hibernation it stays 0x11 while the fan curve is frozen.
# Writes nothing if the EC does not answer reads (protocol disturbed).
function Invoke-Check([string]$tag) {
    $v = @(1..3 | ForEach-Object { [EcFix]::Read(0x40) })
    $valid = @($v | Where-Object { $_ -ge 0 })
    $fmt = ($v | ForEach-Object { if ($_ -lt 0) { '??' } else { '0x{0:X2}' -f $_ } }) -join ' '
    if ($valid.Count -lt 2) { Write-Log "$tag 0x40 nicht lesbar ($fmt), nichts getan"; return }
    $before = '{0}/{1}' -f [EcFix]::Read(0x4B), [EcFix]::Read(0x4D)
    $r1 = 'nicht noetig'
    if (@($valid | Where-Object { $_ -ne 0x00 }).Count -eq 0) {
        $r1 = [EcFix]::SetOsReady(); if (-not $r1) { $r1 = 'ok' }
        Start-Sleep -Milliseconds 100
    }
    $r2 = [EcFix]::Send86(); if (-not $r2) { $r2 = 'ok' }
    Start-Sleep -Milliseconds 800
    $after = [EcFix]::Read(0x40)
    $msg = "$tag 0x40=$fmt, Luefter $before; 0x11->0x40: $r1; 0x86: $r2"
    $msg += (' ; danach 0x40=0x{0:X2}, Luefter {1}/{2}, TSRC {3} C' -f $after, [EcFix]::Read(0x4B), [EcFix]::Read(0x4D), [EcFix]::Read(0x70))
    Write-Log $msg
}

# One check under the EC lock (Global\NbookHxEcAccess + Global\Access_EC, see ec-pawnio.ps1).
# The fix has priority: if the lock is not complete within 10 s, check anyway.
function Invoke-LockedCheck([string]$tag) {
    $got = Enter-EcLock 10000
    if (-not (Test-EcLockComplete $got)) { Write-Log "$tag EC-Sperre nicht vollstaendig erhalten, pruefe trotzdem" }
    try {
        $e = Open-Ec
        if ($e) { Write-Log "$tag $e, nichts getan"; return }
        Invoke-Check $tag
    } finally { Close-Ec; Exit-EcLock $got }
}

try {
    $missing = Test-PawnIo
    if ($missing) { Write-Log "$missing, nichts getan"; return }
    # 0x86 is sent at both checks: the EC may still be initializing at the first one.
    Start-Sleep -Seconds $FirstDelaySec
    Invoke-LockedCheck 'Pruefung 1:'
    if ($SecondCheckSec -gt 0) {
        Start-Sleep -Seconds $SecondCheckSec
        Invoke-LockedCheck 'Pruefung 2:'
    }
}
catch { Write-Log "FEHLER: $($_.Exception.Message)" }
finally {
    # keep the log short
    $all = @(Get-Content $logFile -ErrorAction SilentlyContinue)
    if ($all.Count -gt 300) { $all | Select-Object -Last 200 | Set-Content $logFile -Encoding UTF8 }
}
