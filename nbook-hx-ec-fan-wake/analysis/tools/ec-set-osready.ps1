# Restores EC register 0x40 (ACPI fields SSD1/SSD2) to 0x11, exactly what the firmware's H_EC._REG sets at boot.
# The ONLY write this script can perform is 0x11 -> EC[0x40] via the ACPI EC write command 0x81.
# It writes only if 0x40 currently reads 0x00 (stuck state). Everything else is read-only.
# inpoutx64 runs only during this script and is disabled afterwards.
param([string]$Log)
$ErrorActionPreference = 'Stop'
$out = New-Object System.Collections.Generic.List[string]
$out.Add("# ec-set-osready $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class Ec {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004;
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008;
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80, WR_EC = 0x81;
    const byte ALLOWED_ADDR = 0x40, ALLOWED_VAL = 0x11;
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    public static string Open() { h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero); return h.IsInvalid ? ("CreateFile Fehler " + Marshal.GetLastWin32Error()) : null; }
    public static void Close() { if (h != null) h.Dispose(); }
    static byte In(ushort port) { byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); int r; if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN"); return b[0]; }
    static void Out(ushort port, byte val) {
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
    // ACPI EC write transaction: 0x81 -> SC, addr -> DATA, value -> DATA. Hard-limited to 0x11 -> 0x40.
    public static string WriteOsReady() {
        if (!Idle()) return "EC nicht frei";
        Out(SC, WR_EC);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Befehl";
        Out(DATA, ALLOWED_ADDR);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Adresse";
        Out(DATA, ALLOWED_VAL);
        if (!Wait(IBF, 0, 50)) return "Zeitueberschreitung nach Wert";
        return null;
    }
}
'@

$opened = $false
& sc.exe config inpoutx64 start= demand | Out-Null
& sc.exe start inpoutx64 | Out-Null; Start-Sleep -Milliseconds 800
try {
    $err = [Ec]::Open(); if ($err) { throw $err }; $opened = $true
    $before = 1..3 | ForEach-Object { [Ec]::Read(0x40) }
    $out.Add("vorher 0x40: " + (($before | ForEach-Object { if ($_ -lt 0) { '??' } else { '0x{0:X2}' -f $_ } }) -join ' '))
    $valid = @($before | Where-Object { $_ -ge 0 })
    if ($valid.Count -lt 2 -or ($valid | Where-Object { $_ -ne 0 })) {
        $out.Add('KEIN Schreibzugriff: 0x40 ist nicht eindeutig 0x00 (kein Haengerzustand oder Lesefehler).')
    } else {
        $r = [Ec]::WriteOsReady()
        if ($r) { $out.Add("Schreiben fehlgeschlagen: $r") } else { $out.Add("geschrieben: 0x11 -> EC[0x40] um $(Get-Date -Format 'HH:mm:ss')") }
        Start-Sleep -Milliseconds 300
        $after = 1..3 | ForEach-Object { Start-Sleep -Milliseconds 200; [Ec]::Read(0x40) }
        $out.Add("nachher 0x40: " + (($after | ForEach-Object { if ($_ -lt 0) { '??' } else { '0x{0:X2}' -f $_ } }) -join ' '))
    }
}
catch { $out.Add("FEHLER: $($_.Exception.Message)") }
finally {
    if ($opened) { [Ec]::Close() }
    & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 500
    & sc.exe config inpoutx64 start= disabled | Out-Null
    $svc = Get-Service inpoutx64
    $out.Add("Treiber danach: $($svc.Status), $($svc.StartType)")
    $out | Set-Content $Log -Encoding UTF8
}
