# Refresh rate by power source for Nbook HX (Ryzen 9 6900HX / Radeon 680M, internal 2560x1440 panel)
#
# Problem: Windows has only one refresh rate per display, not one per power source. After boot, wake from
# Modern Standby/hibernation or a change of the power source the internal panel ends up at the highest rate again.
# Fix: Check the internal panel and set it to the target rate for the current power source:
#   battery -> DcHz (default 60), mains -> AcHz (default 'max' = highest rate offered at the current resolution).
# Only changes the rate if it differs from the target. Resolution and color depth stay unchanged.
#
# Runs in the context of the logged-on user (display modes belong to the user's session; a SYSTEM task in
# session 0 cannot change them). Started by scheduled tasks: logon, unlock, Kernel-Power 105 (power source),
# Kernel-Power 507 (end of Modern Standby), Power-Troubleshooter 1 (wake from sleep/hibernation).
# No drivers, no hardware access: only user32 (QueryDisplayConfig, EnumDisplaySettings, ChangeDisplaySettingsEx).
param(
    [string]$Trigger = 'manuell',
    [string]$AcHz = 'max',
    [int]$DcHz = 60,
    [int[]]$CheckAtSec = @(0, 5, 20),   # checks relative to the start (drivers may reset the mode shortly after wake)
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$logDir = Join-Path $env:LOCALAPPDATA 'NbookHxRefreshRate'
$logFile = Join-Path $logDir 'refresh-rate.log'
New-Item -ItemType Directory -Force $logDir | Out-Null
if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 512KB) { Move-Item $logFile "$logFile.old" -Force }
function Write-Log([string]$m) {
    $line = "{0:yyyy-MM-dd HH:mm:ss}  {1,-12} {2}" -f (Get-Date), $Trigger, $m
    Add-Content -Path $logFile -Value $line -Encoding UTF8
    $line
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class RefreshFix {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra;
        public int dmFields; public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation; public int dmDisplayFixedOutput;
        public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels; public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight;
        public int dmDisplayFlags; public int dmDisplayFrequency; public int dmICMMethod; public int dmICMIntent;
        public int dmMediaType; public int dmDitherType; public int dmReserved1; public int dmReserved2;
        public int dmPanningWidth; public int dmPanningHeight;
    }
    [StructLayout(LayoutKind.Sequential)] struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] struct RATIONAL { public uint Num; public uint Den; }
    [StructLayout(LayoutKind.Sequential)] struct PATH_SOURCE { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint statusFlags; }
    [StructLayout(LayoutKind.Sequential)] struct PATH_TARGET {
        public LUID adapterId; public uint id; public uint modeInfoIdx; public uint outputTechnology; public uint rotation;
        public uint scaling; public RATIONAL refreshRate; public uint scanLineOrdering; public int targetAvailable; public uint statusFlags;
    }
    [StructLayout(LayoutKind.Sequential)] struct PATH_INFO { public PATH_SOURCE sourceInfo; public PATH_TARGET targetInfo; public uint flags; }
    [StructLayout(LayoutKind.Sequential)] struct MODE_INFO {
        public uint infoType; public uint id; public LUID adapterId;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 48)] public byte[] data;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SOURCE_NAME {
        public uint type; public uint size; public LUID adapterId; public uint id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string viewGdiDeviceName;
    }
    [StructLayout(LayoutKind.Sequential)] struct SYSTEM_POWER_STATUS {
        public byte ACLineStatus; public byte BatteryFlag; public byte BatteryLifePercent; public byte SystemStatusFlag;
        public int BatteryLifeTime; public int BatteryFullLifeTime;
    }

    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint nPath, out uint nMode);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint nPath, [Out] PATH_INFO[] paths, ref uint nMode, [Out] MODE_INFO[] modes, IntPtr topology);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SOURCE_NAME req);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "EnumDisplaySettingsW")] static extern bool EnumDS(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsExW")] static extern int ChangeDS(string dev, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr param);
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS s);

    const uint QDC_ONLY_ACTIVE_PATHS = 2;
    const uint OUT_LVDS = 6, OUT_DP_EMBEDDED = 11, OUT_UDI_EMBEDDED = 13, OUT_INTERNAL = 0x80000000;
    const int DM_BITSPERPEL = 0x40000, DM_PELSWIDTH = 0x80000, DM_PELSHEIGHT = 0x100000, DM_DISPLAYFREQUENCY = 0x400000;
    const uint CDS_UPDATEREGISTRY = 1;

    // GDI name (\\.\DISPLAYn) of the internal panel, or null.
    public static string InternalDisplay() {
        uint nPath, nMode;
        if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, out nPath, out nMode) != 0) return null;
        var paths = new PATH_INFO[nPath]; var modes = new MODE_INFO[nMode];
        if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, ref nPath, paths, ref nMode, modes, IntPtr.Zero) != 0) return null;
        for (int i = 0; i < nPath; i++) {
            uint t = paths[i].targetInfo.outputTechnology;
            if (t != OUT_INTERNAL && t != OUT_DP_EMBEDDED && t != OUT_LVDS && t != OUT_UDI_EMBEDDED) continue;
            var req = new SOURCE_NAME();
            req.type = 1; // DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
            req.size = (uint)Marshal.SizeOf(typeof(SOURCE_NAME));
            req.adapterId = paths[i].sourceInfo.adapterId; req.id = paths[i].sourceInfo.id;
            if (DisplayConfigGetDeviceInfo(ref req) == 0) return req.viewGdiDeviceName;
        }
        return null;
    }

    static DEVMODE NewMode() { var d = new DEVMODE(); d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return d; }

    public static DEVMODE Current(string dev) { var d = NewMode(); if (!EnumDS(dev, -1, ref d)) throw new Exception("EnumDisplaySettings fehlgeschlagen"); return d; }

    // Refresh rates offered at the current resolution and color depth.
    public static int[] Rates(string dev) {
        var cur = Current(dev); var set = new SortedSet<int>();
        for (int m = 0; ; m++) {
            var e = NewMode(); if (!EnumDS(dev, m, ref e)) break;
            if (e.dmPelsWidth == cur.dmPelsWidth && e.dmPelsHeight == cur.dmPelsHeight && e.dmBitsPerPel == cur.dmBitsPerPel) set.Add(e.dmDisplayFrequency);
        }
        var r = new int[set.Count]; set.CopyTo(r); return r;
    }

    // Only the refresh rate changes; stored in the registry so the next boot starts with it.
    public static int SetRate(string dev, int hz) {
        var d = Current(dev);
        d.dmDisplayFrequency = hz;
        d.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_BITSPERPEL | DM_DISPLAYFREQUENCY;
        return ChangeDS(dev, ref d, IntPtr.Zero, CDS_UPDATEREGISTRY, IntPtr.Zero);
    }

    // 0 = battery, 1 = mains, 255 = unknown
    public static int AcLine() { SYSTEM_POWER_STATUS s; return GetSystemPowerStatus(out s) ? s.ACLineStatus : 255; }
}
'@

# The charge limit (..\nbook-hx-charge-limit) switches the adapter off at the upper limit. That pause counts as mains,
# otherwise the panel would change between 165 and 60 Hz on every charge cycle. Only a fresh state counts (agent running).
function Test-ChargePause {
    try {
        $s = Get-Content 'C:\ProgramData\NbookHxChargeLimit\state.json' -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        return [bool]$s.Pause -and (((Get-Date) - [datetime]$s.Time).TotalSeconds -lt 120)
    } catch { return $false }
}

$dispResult = @{ 0 = 'OK'; 1 = 'NEUSTART_NOETIG'; -1 = 'FEHLGESCHLAGEN'; -2 = 'MODUS_UNGUELTIG'; -3 = 'REGISTRY_NICHT_GESCHRIEBEN'; -4 = 'FLAGS_UNGUELTIG'; -5 = 'PARAMETER_UNGUELTIG'; -6 = 'NICHT_ERLAUBT' }

# Serialize: on wake several tasks fire at once (507, Power-Troubleshooter 1, often 105 and unlock).
$mutex = New-Object System.Threading.Mutex($false, 'Local\NbookHxRefreshRate')
$gotIt = $false
try { $gotIt = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $gotIt = $true }
if (-not $gotIt) {
    # Another run is already checking; wait for it and then check once more (the power source may have changed meanwhile).
    try { $gotIt = $mutex.WaitOne(90000) } catch [System.Threading.AbandonedMutexException] { $gotIt = $true }
    $CheckAtSec = @(0)
}

try {
    $start = Get-Date
    foreach ($at in $CheckAtSec) {
        $wait = $at - ((Get-Date) - $start).TotalSeconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]($wait * 1000)) }

        $dev = [RefreshFix]::InternalDisplay()
        if (-not $dev) { Write-Log "internes Display nicht gefunden (Deckel zu oder nur externer Monitor), nichts getan"; continue }
        $ac = [RefreshFix]::AcLine()
        if ($ac -eq 255) { Write-Log "Stromquelle unbekannt, nichts getan"; continue }
        $rates = [RefreshFix]::Rates($dev)
        $cur = [RefreshFix]::Current($dev)
        if ($ac -eq 0 -and (Test-ChargePause)) { $ac = 1; $src = 'Netz (Ladepause)' }
        else { $src = if ($ac -eq 1) { 'Netz' } else { 'Akku' } }
        $want = if ($ac -eq 1) { $AcHz } else { "$DcHz" }
        if ($want -eq 'max') { $target = ($rates | Measure-Object -Maximum).Maximum } else { $target = [int]$want }
        $info = "t+{0,2}s {1}: {2}x{3} Ist {4} Hz, Soll {5} Hz" -f $at, $src, $cur.dmPelsWidth, $cur.dmPelsHeight, $cur.dmDisplayFrequency, $target

        if ($rates -notcontains $target) { Write-Log "$info -> Soll nicht verfuegbar (angeboten: $($rates -join ', ')), nichts getan"; continue }
        if ($cur.dmDisplayFrequency -eq $target) { Write-Log "$info -> ok"; continue }
        if ($DryRun) { Write-Log "$info -> wuerde aendern (DryRun)"; continue }

        $r = [RefreshFix]::SetRate($dev, $target)
        $after = ([RefreshFix]::Current($dev)).dmDisplayFrequency
        $name = if ($dispResult.ContainsKey($r)) { $dispResult[$r] } else { "$r" }
        Write-Log "$info -> GESETZT ($name), jetzt $after Hz"
    }
}
catch { Write-Log "Fehler: $($_.Exception.Message)" }
finally { if ($gotIt) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
