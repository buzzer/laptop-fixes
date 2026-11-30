# Shared EC transport for ec-wake-fix.ps1 and fan-monitor.ps1 (dot-sourced, defines types and functions only).
#
# Port access goes through PawnIO (Microsoft-signed, HVCI-compatible driver, https://pawnio.eu) and its module
# LpcACPIEC, which only allows byte I/O on the ACPI EC ports 0x62 and 0x66. This replaces inpoutx64.sys, which
# exposed every port and physical memory to any administrator process.
#
# Files: PawnIOLib.dll from the PawnIO installation (%ProgramFiles%\PawnIO), the signed module LpcACPIEC.bin
# next to this script (from https://github.com/namazso/PawnIO.Modules/releases).
#
# Locking: every EC transaction must hold two mutexes:
#   Global\NbookHxEcAccess  - our own; ec-wake-fix.ps1 holds it for a whole check and has priority over the fan monitor
#   Global\Access_EC        - the convention of PawnIO users (LibreHardwareMonitor etc.) for the ACPI EC
# Enter-EcLock / Exit-EcLock take and release both.
#
# Add-Type puts every call into its own assembly, so a class that uses PawnIoEc must be compiled together with it:
#   Add-EcTypes 'EcFix' $myCSharpSource      (adds PawnIoEc + the caller's class in one assembly, once per process)

$script:PawnIoEcSource = @'
public static class PawnIoEc {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr LoadLibrary(string path);
    [DllImport("PawnIOLib.dll")] static extern int pawnio_open(out IntPtr handle);
    [DllImport("PawnIOLib.dll")] static extern int pawnio_load(IntPtr handle, byte[] blob, UIntPtr size);
    [DllImport("PawnIOLib.dll")] static extern int pawnio_execute(IntPtr handle, [MarshalAs(UnmanagedType.LPStr)] string name,
        ulong[] input, UIntPtr inSize, ulong[] output, UIntPtr outSize, out UIntPtr returnSize);
    [DllImport("PawnIOLib.dll")] static extern int pawnio_close(IntPtr handle);

    static IntPtr h = IntPtr.Zero;
    static bool libLoaded;

    // Opens PawnIO and loads the EC module. Returns null on success, else an error text.
    public static string Open(string libPath, string modulePath) {
        Close();
        if (!libLoaded) {
            if (LoadLibrary(libPath) == IntPtr.Zero) return "PawnIOLib.dll nicht ladbar (Fehler " + Marshal.GetLastWin32Error() + ")";
            libLoaded = true;
        }
        byte[] blob;
        try { blob = System.IO.File.ReadAllBytes(modulePath); } catch (Exception e) { return "Modul nicht lesbar: " + e.Message; }
        IntPtr nh;
        int hr = pawnio_open(out nh);
        if (hr < 0) return "pawnio_open Fehler 0x" + hr.ToString("X8");
        hr = pawnio_load(nh, blob, (UIntPtr)blob.Length);
        if (hr < 0) { pawnio_close(nh); return "pawnio_load Fehler 0x" + hr.ToString("X8"); }
        h = nh;
        return null;
    }
    public static void Close() { if (h != IntPtr.Zero) { pawnio_close(h); h = IntPtr.Zero; } }
    public static bool IsOpen { get { return h != IntPtr.Zero; } }

    public static byte In(ushort port) {
        ulong[] o = new ulong[1]; UIntPtr r;
        int hr = pawnio_execute(h, "ioctl_pio_read", new ulong[] { port }, (UIntPtr)1, o, (UIntPtr)1, out r);
        if (hr < 0) throw new Exception("IN 0x" + port.ToString("X2") + " Fehler 0x" + hr.ToString("X8"));
        return (byte)o[0];
    }
    public static void Out(ushort port, byte val) {
        UIntPtr r;
        int hr = pawnio_execute(h, "ioctl_pio_write", new ulong[] { port, val }, (UIntPtr)2, new ulong[0], UIntPtr.Zero, out r);
        if (hr < 0) throw new Exception("OUT 0x" + port.ToString("X2") + " Fehler 0x" + hr.ToString("X8"));
    }
}
'@

# Compiles PawnIoEc together with the caller's class (C# without using directives; System, System.Diagnostics and
# System.Runtime.InteropServices are imported). Does nothing if $typeName already exists in this process.
function Add-EcTypes([string]$typeName, [string]$source) {
    if ($typeName -as [type]) { return }
    $usings = "using System;`r`nusing System.Diagnostics;`r`nusing System.Runtime.InteropServices;`r`n"
    Add-Type -TypeDefinition ($usings + $script:PawnIoEcSource + "`r`n" + $source)
}

$script:PawnIoLib = Join-Path $env:ProgramFiles 'PawnIO\PawnIOLib.dll'
$script:EcModule = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'LpcACPIEC.bin'

# Returns $null if PawnIO and the module are available, else a short German reason.
function Test-PawnIo {
    if (-not (Get-Service PawnIO -ErrorAction SilentlyContinue)) { return 'PawnIO nicht installiert' }
    if (-not (Test-Path $script:PawnIoLib)) { return 'PawnIOLib.dll fehlt' }
    if (-not (Test-Path $script:EcModule)) { return 'Modul LpcACPIEC.bin fehlt' }
    $null
}
function Open-Ec { [PawnIoEc]::Open($script:PawnIoLib, $script:EcModule) }
function Close-Ec { [PawnIoEc]::Close() }

# Named mutex that SYSTEM (wake fix) and Administrators (app, LibreHardwareMonitor) can both open.
function New-SharedMutex([string]$name) {
    $sec = New-Object System.Security.AccessControl.MutexSecurity
    foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
        $id = New-Object System.Security.Principal.SecurityIdentifier $sid
        $sec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule($id, 'FullControl', 'Allow')))
    }
    $created = $false
    try { New-Object System.Threading.Mutex($false, $name, [ref]$created, $sec) }
    catch { [System.Threading.Mutex]::OpenExisting($name) }   # exists already with a DACL we may not rewrite
}
$script:EcMutexes = @()
foreach ($n in 'Global\NbookHxEcAccess', 'Global\Access_EC') {
    try { $script:EcMutexes += New-SharedMutex $n } catch { }
}

# Takes both mutexes in a fixed order (each waits at most $ms). Returns the list of mutexes obtained;
# stops at the first one not obtained. An abandoned mutex counts as obtained.
function Enter-EcLock([int]$ms) {
    $got = @()
    foreach ($m in $script:EcMutexes) {
        $ok = $false
        try { $ok = $m.WaitOne($ms) } catch [System.Threading.AbandonedMutexException] { $ok = $true }
        if ($ok) { $got += $m } else { break }
    }
    , $got
}
function Exit-EcLock($got) {
    if (-not $got) { return }
    for ($i = $got.Count - 1; $i -ge 0; $i--) { try { $got[$i].ReleaseMutex() } catch { } }
}
# True if both mutexes were obtained.
function Test-EcLockComplete($got) { ($null -ne $got) -and $got.Count -eq 2 }
