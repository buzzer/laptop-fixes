# Read-only: asks the NVMe SSD directly (Get Features via IOCTL_STORAGE_QUERY_PROPERTY) whether
# Autonomous Power State Transition (APST, feature 0x0C) is enabled and which power state (feature 0x02) is active.
# Run as administrator in Windows PowerShell 5.1:
#   powershell -ExecutionPolicy Bypass -File .\nvme-power-state.ps1 -Samples 20 -IntervalMs 500
param([int]$Disk = 0, [int]$Samples = 10, [int]$IntervalMs = 500)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class NvmeFeat {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle h, uint code, byte[] inb, int inl, byte[] outb, int outl, out int ret, IntPtr ov);
    // Returns completion dword 0 of NVMe Get Features, or throws.
    public static uint GetFeature(int disk, uint fid) {
        using (var h = CreateFile(@"\\.\PhysicalDrive" + disk, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
            if (h.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            const int dataLen = 4096, specLen = 40;
            byte[] buf = new byte[8 + specLen + dataLen];
            BitConverter.GetBytes(50).CopyTo(buf, 0);      // StorageDeviceProtocolSpecificProperty
            BitConverter.GetBytes(0).CopyTo(buf, 4);       // PropertyStandardQuery
            BitConverter.GetBytes(3).CopyTo(buf, 8);       // ProtocolTypeNvme
            BitConverter.GetBytes(3).CopyTo(buf, 12);      // NVMeDataTypeFeature
            BitConverter.GetBytes(fid).CopyTo(buf, 16);    // feature id
            BitConverter.GetBytes(0).CopyTo(buf, 20);      // sub value (cdw11)
            BitConverter.GetBytes(specLen).CopyTo(buf, 24);// ProtocolDataOffset
            BitConverter.GetBytes(dataLen).CopyTo(buf, 28);// ProtocolDataLength
            int ret;
            if (!DeviceIoControl(h, 0x2D1400, buf, buf.Length, buf, buf.Length, out ret, IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            return BitConverter.ToUInt32(buf, 8 + 24);     // descriptor: Version, Size, then FixedProtocolReturnData at +24
        }
    }
}
'@
try {
    $apst = [NvmeFeat]::GetFeature($Disk, 0x0C)
    'APST (Feature 0x0C): DW0=0x{0:X8} -> {1}' -f $apst, $(if ($apst -band 1) { 'AKTIV' } else { 'aus' })
} catch { "APST nicht abfragbar: $($_.Exception.Message)" }
"Aktueller Energiezustand (Feature 0x02), $Samples Proben im Abstand von $IntervalMs ms:"
$seen = @{}
for ($i = 0; $i -lt $Samples; $i++) {
    try { $ps = [NvmeFeat]::GetFeature($Disk, 0x02) -band 0x1F; $seen["PS$ps"]++ ; '{0:HH:mm:ss.fff}  PS{1}' -f (Get-Date), $ps }
    catch { "Fehler: $($_.Exception.Message)" }
    Start-Sleep -Milliseconds $IntervalMs
}
'Haeufigkeit: ' + (($seen.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', ')
'Hinweis: Jede Abfrage weckt die SSD kurz, tiefe Zustaende werden daher selten erfasst. Massgeblich ist das APST-Bit.'
