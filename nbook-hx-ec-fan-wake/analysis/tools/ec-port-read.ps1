# READ-ONLY dump of EC RAM via the ACPI EC protocol on ports 0x66 (cmd/status) and 0x62 (data).
# Only command 0x80 (RD_EC) is ever sent. No 0x81 (write), no 0x84 (query), no burst mode.
# Uses inpoutx64.sys IOCTL 0x801 (read port byte) and 0x802 (write port byte), starts the driver
# temporarily and always restores it to disabled afterwards.
param([string]$Out, [string]$Label = 'snapshot', [int]$Passes = 2, [int]$From = 0, [int]$To = 0xFF)
$ErrorActionPreference = 'Stop'
$log = New-Object System.Collections.Generic.List[string]
$log.Add("# EC-Port-Dump '$Label'  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class EcPort {
    const uint IOCTL_READ_PORT_UCHAR  = 0x9C402004; // CTL_CODE(40000, 0x801, METHOD_BUFFERED, FILE_ANY_ACCESS)
    const uint IOCTL_WRITE_PORT_UCHAR = 0x9C402008; // CTL_CODE(40000, 0x802, ...)
    const ushort EC_SC = 0x66, EC_DATA = 0x62;
    const byte OBF = 0x01, IBF = 0x02;
    const byte RD_EC = 0x80;   // the ONLY command this tool sends
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint acc, uint share, IntPtr sa, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inBuf, int inSize, byte[] outBuf, int outSize, out int ret, IntPtr ov);
    static SafeFileHandle h;
    public static string Open() {
        h = CreateFile("\\\\.\\inpoutx64", 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
        return h.IsInvalid ? ("CreateFile Fehler " + Marshal.GetLastWin32Error()) : null;
    }
    public static void Close() { if (h != null) h.Dispose(); }
    public static byte In(ushort port) {
        byte[] b = new byte[3]; b[0] = (byte)(port & 0xFF); b[1] = (byte)(port >> 8); int r;
        if (!DeviceIoControl(h, IOCTL_READ_PORT_UCHAR, b, 2, b, 1, out r, IntPtr.Zero)) throw new Exception("IN fehlgeschlagen " + Marshal.GetLastWin32Error());
        return b[0];
    }
    static void Out(ushort port, byte val) {
        // Guard: this tool may only ever write RD_EC to 0x66 and an address byte to 0x62.
        if (!((port == EC_SC && val == RD_EC) || port == EC_DATA)) throw new Exception("Unzulaessiger Schreibzugriff blockiert");
        byte[] b = new byte[3]; b[0] = (byte)(port & 0xFF); b[1] = (byte)(port >> 8); b[2] = val; int r;
        if (!DeviceIoControl(h, IOCTL_WRITE_PORT_UCHAR, b, 3, null, 0, out r, IntPtr.Zero)) throw new Exception("OUT fehlgeschlagen " + Marshal.GetLastWin32Error());
    }
    static bool WaitStatus(byte mask, byte want, int timeoutMs) {
        var sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < timeoutMs) { if ((In(EC_SC) & mask) == want) return true; }
        return false;
    }
    // Returns -1 on timeout / busy. Never consumes data the OS is waiting for:
    // starts only when both IBF and OBF are clear.
    public static int Read(byte addr) {
        for (int attempt = 0; attempt < 20; attempt++) {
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

function Set-DriverStart([string]$m) { & sc.exe config inpoutx64 start= $m | Out-Null }
$opened = $false
try {
    Set-DriverStart 'demand'
    $scOut = & sc.exe start inpoutx64 2>&1; Start-Sleep -Milliseconds 800
    $log.Add('# sc start: ' + (($scOut | Where-Object { $_ -match 'FEHLER|ERROR|STATE|ZUSTAND' }) -join ' | '))
    $err = [EcPort]::Open(); if ($err) { throw $err }; $opened = $true

    $st = 1..5 | ForEach-Object { '{0:X2}' -f [EcPort]::In(0x66); Start-Sleep -Milliseconds 20 }
    $log.Add("# Status 0x66 (5x): $($st -join ' ')")
    if ($st -contains 'FF') { throw 'Status 0xFF: kein EC an 0x62/0x66 erreichbar, Abbruch' }

    [Threading.Thread]::CurrentThread.Priority = 'Highest'
    for ($pass = 1; $pass -le $Passes; $pass++) {
        $log.Add(''); $log.Add("## Durchlauf $pass")
        $log.Add('      ' + ((0..15 | ForEach-Object { '{0:X2}' -f $_ }) -join ' '))
        $fails = 0
        for ($row = ($From -band 0xF0); $row -le $To; $row += 16) {
            $cells = for ($k = 0; $k -lt 16; $k++) {
                $a = $row + $k
                if ($a -lt $From -or $a -gt $To) { '  '; continue }
                $v = [EcPort]::Read([byte]$a)
                if ($v -lt 0) { $fails++; '??' } else { '{0:X2}' -f $v }
                if ($fails -ge 8) { throw "Zu viele Zeitueberschreitungen ($fails), Abbruch zum Schutz des EC" }
            }
            $log.Add(('{0:X2}:   ' -f $row) + ($cells -join ' '))
            Start-Sleep -Milliseconds 5
        }
        $log.Add("# Zeitueberschreitungen: $fails")
        Start-Sleep -Milliseconds 300
    }
}
catch { $log.Add("FEHLER: $($_.Exception.Message)") }
finally {
    [Threading.Thread]::CurrentThread.Priority = 'Normal'
    if ($opened) { [EcPort]::Close() }
    & sc.exe stop inpoutx64 | Out-Null; Start-Sleep -Milliseconds 500
    Set-DriverStart 'disabled'
    $svc = Get-Service inpoutx64
    $log.Add("# Treiber danach: $($svc.Status), StartType=$($svc.StartType)")
    $log | Set-Content -Path $Out -Encoding UTF8
}
