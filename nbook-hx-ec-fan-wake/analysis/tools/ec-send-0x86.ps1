# Sends the vendor EC command 0x86 once to port 0x66, exactly like the firmware's H_EC._REG (ECCP = 0x86).
# No data byte follows (as in _REG). If the EC unexpectedly places a reply in its output buffer, the reply is read
# from 0x62 and logged so no stale byte is left for the OS. Everything else is read-only (command 0x80).
# inpoutx64 runs only during this script and is disabled afterwards.
param([string]$Log)
$ErrorActionPreference = 'Stop'
$out = New-Object System.Collections.Generic.List[string]
$out.Add("# ec-send-0x86 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class Ec86 {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004;
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008;
    const ushort SC = 0x66, DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02, RD_EC = 0x80, CMD_86 = 0x86;
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    public static string Open() { h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero); return h.IsInvalid ? ("CreateFile Fehler " + Marshal.GetLastWin32Error()) : null; }
    public static void Close() { if (h != null) h.Dispose(); }
    public static byte Status() { return In(SC); }
    static byte In(ushort port) { byte[] b = new byte[3]; b[0] = (byte)port; b[1] = (byte)(port >> 8); int r; if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN"); return b[0]; }
    static void Out(ushort port, byte val) {
        // Only RD_EC/CMD_86 to the command port and address bytes (reads) to the data port.
        if (!((port == SC && (val == RD_EC || val == CMD_86)) || port == DATA)) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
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
    // Returns a description of what happened.
    public static string Send86() {
        if (!Idle()) return "EC nicht frei, nichts gesendet";
        Out(SC, CMD_86);
        bool accepted = Wait(IBF, 0, 200);
        string s = "gesendet; IBF " + (accepted ? "frei" : "NICHT frei nach 200 ms");
        // Did the EC place a reply? Watch OBF for 100 ms.
        if (Wait(OBF, OBF, 100)) { byte reply = In(DATA); s += string.Format("; Antwortbyte 0x{0:X2} abgeholt", reply); }
        else s += "; keine Antwort (OBF blieb 0)";
        s += string.Format("; Status danach 0x{0:X2}", In(SC));
        return s;
    }
}
'@

$opened = $false
& sc.exe config inpoutx64 start= demand | Out-Null
& sc.exe start inpoutx64 | Out-Null; Start-Sleep -Milliseconds 800
try {
    $err = [Ec86]::Open(); if ($err) { throw $err }; $opened = $true
    $out.Add(('Status vorher: 0x{0:X2}' -f [Ec86]::Status()))
    $fmt = { param($v) if ($v -lt 0) { '??' } else { '0x{0:X2}' -f $v } }
    $out.Add('vorher: 0x40=' + (& $fmt ([Ec86]::Read(0x40))) + ' 0x4B=' + (& $fmt ([Ec86]::Read(0x4B))) + ' 0x4D=' + (& $fmt ([Ec86]::Read(0x4D))) + ' 0x66=' + (& $fmt ([Ec86]::Read(0x66))))
    $out.Add("0x86 um $(Get-Date -Format 'HH:mm:ss.fff'): " + [Ec86]::Send86())
    Start-Sleep -Milliseconds 500
    for ($i = 1; $i -le 3; $i++) {
        $out.Add("nachher $i : 0x40=" + (& $fmt ([Ec86]::Read(0x40))) + ' 0x4B=' + (& $fmt ([Ec86]::Read(0x4B))) + ' 0x4D=' + (& $fmt ([Ec86]::Read(0x4D))) + ' 0x66=' + (& $fmt ([Ec86]::Read(0x66))) + ' TSRC=' + (& $fmt ([Ec86]::Read(0x70))))
        Start-Sleep -Seconds 2
    }
}
catch { $out.Add("FEHLER: $($_.Exception.Message)") }
finally {
    if ($opened) { [Ec86]::Close() }
    & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 500
    & sc.exe config inpoutx64 start= disabled | Out-Null
    $svc = Get-Service inpoutx64
    $out.Add("Treiber danach: $($svc.Status), $($svc.StartType)")
    $out | Set-Content $Log -Encoding UTF8
}
