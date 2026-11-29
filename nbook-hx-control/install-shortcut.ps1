# Creates the Start menu shortcut "Nbook HX Control" for the current user: app icon, "run as administrator",
# and the AppUserModelID that NbookHxControl.ps1 sets for its window, so the running window groups under the
# pinned taskbar icon. Pinning itself is done by the user (Windows has no supported API for it):
#   Start menu -> "Nbook HX Control" -> right click -> "An Taskleiste anheften".
# No administrator rights needed. Run it from the folder the app should start from (a local clone):
#   powershell -ExecutionPolicy Bypass -File .\install-shortcut.ps1
#   powershell -ExecutionPolicy Bypass -File .\install-shortcut.ps1 -Remove
param(
    [switch]$Remove,
    [string]$Path = (Join-Path ([Environment]::GetFolderPath('Programs')) 'Nbook HX Control.lnk')
)
$ErrorActionPreference = 'Stop'
$AppId = 'NbookHx.Control'   # must match $AppId in NbookHxControl.ps1

if ($Remove) {
    if (Test-Path $Path) { Remove-Item $Path -Force; "Verknuepfung entfernt: $Path" } else { "Keine Verknuepfung vorhanden: $Path" }
    'Ein angeheftetes Taskleisten-Symbol bitte per Rechtsklick -> "Von Taskleiste loesen" entfernen.'
    return
}

$app = Join-Path $PSScriptRoot 'NbookHxControl.ps1'
$icon = Join-Path $PSScriptRoot 'NbookHxControl.ico'
if (-not (Test-Path $app)) { throw "App nicht gefunden: $app" }
if ($PSScriptRoot -like '\\*') { Write-Warning 'Das Repo liegt auf einer Netzwerkfreigabe. Der erhoehte Prozess kann sie eventuell nicht lesen; besser ein lokaler Klon.' }

# Sets System.AppUserModel.ID on a shortcut via the shell property store.
if (-not ('NbookHxShortcut' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NbookHxShortcut {
    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PropertyKey { public Guid fmtid; public uint pid; }
    [StructLayout(LayoutKind.Explicit)] struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; [FieldOffset(16)] public IntPtr p2; }
    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PropertyKey key);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
        [PreserveSig] int Commit();
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bindCtx, int flags, ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IPropertyStore store);
    [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant value);

    static PropertyKey AppIdKey() { PropertyKey k; k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); k.pid = 5; return k; }
    static IPropertyStore Open(string path, int flags) {
        Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore store;
        Marshal.ThrowExceptionForHR(SHGetPropertyStoreFromParsingName(path, IntPtr.Zero, flags, ref iid, out store));
        return store;
    }
    public static void SetAppId(string path, string appId) {
        IPropertyStore store = Open(path, 2);   // GPS_READWRITE
        try {
            PropertyKey key = AppIdKey();
            PropVariant v = new PropVariant(); v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(appId);   // VT_LPWSTR
            try {
                Marshal.ThrowExceptionForHR(store.SetValue(ref key, ref v));
                Marshal.ThrowExceptionForHR(store.Commit());
            } finally { Marshal.FreeCoTaskMem(v.p); }
        } finally { Marshal.ReleaseComObject(store); }
    }
    public static string GetAppId(string path) {
        IPropertyStore store = Open(path, 0);   // GPS_DEFAULT
        try {
            PropertyKey key = AppIdKey();
            PropVariant v;
            if (store.GetValue(ref key, out v) != 0) return null;
            try { return v.vt == 31 ? Marshal.PtrToStringUni(v.p) : null; } finally { PropVariantClear(ref v); }
        } finally { Marshal.ReleaseComObject(store); }
    }
}
'@
}

# conhost --headless (Windows 11) starts PowerShell without a console window flashing up.
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
$psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$app`""
New-Item -ItemType Directory -Force (Split-Path -Parent $Path) | Out-Null
$sh = New-Object -ComObject WScript.Shell
$lnk = $sh.CreateShortcut($Path)
if ([Environment]::OSVersion.Version.Build -ge 22000 -and (Test-Path $conhost)) { $lnk.TargetPath = $conhost; $lnk.Arguments = "--headless `"$ps`" $psArgs" }
else { $lnk.TargetPath = $ps; $lnk.Arguments = $psArgs }
$lnk.WorkingDirectory = $PSScriptRoot
$lnk.Description = 'Nbook HX Fixes anzeigen und schalten'
if (Test-Path $icon) { $lnk.IconLocation = "$icon,0" }
$lnk.Save()
[void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh)

[NbookHxShortcut]::SetAppId($Path, $AppId)

# "Run as administrator": LinkFlags bit SLDF_RUNAS_USER (0x2000) = byte 0x15, bit 0x20.
$bytes = [IO.File]::ReadAllBytes($Path)
$bytes[0x15] = $bytes[0x15] -bor 0x20
[IO.File]::WriteAllBytes($Path, $bytes)

"Verknuepfung angelegt: $Path"
"  Ziel:   $($lnk.TargetPath) $($lnk.Arguments)"
"  Symbol: $icon"
"  AppUserModelID: $([NbookHxShortcut]::GetAppId($Path)), als Administrator: $([bool]([IO.File]::ReadAllBytes($Path)[0x15] -band 0x20))"
'Anheften: Start -> "Nbook HX Control" -> Rechtsklick -> "An Taskleiste anheften".'
