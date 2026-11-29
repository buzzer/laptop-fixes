# Analyzes a crash dump (MEMORY.DMP, minidump or LiveKernelReports\WATCHDOG\*.dmp) with WinDbg's kd.exe.
# Copy dumps from C:\Windows first (needs administrator), then run without elevation:
#   powershell -ExecutionPolicy Bypass -File .\analyze-dump.ps1 -Path .\WATCHDOG-20261126-1652.dmp
# WinDbg: winget install Microsoft.WinDbg. Note: for Windows 11 26H2 (26300.x) the public ntoskrnl symbols did not
# match, so nt!... names are unreliable. Driver names in the stack and the module of Arg2 (0x141) are reliable.
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$SymbolCache = (Join-Path $env:LOCALAPPDATA 'NbookHxSymbols')
)
$kd = Join-Path (Get-AppxPackage Microsoft.WinDbg).InstallLocation 'amd64\kd.exe'
if (-not (Test-Path $kd)) { throw 'kd.exe nicht gefunden (winget install Microsoft.WinDbg).' }
$sym = "srv*$SymbolCache*https://msdl.microsoft.com/download/symbols"
$out = & $kd -z $Path -y $sym -c '!analyze -v; .echo ===STACK; kv 40; q' 2>&1
$out | Select-String '^(BUGCHECK_CODE|BUGCHECK_P[1-4]|DPC_TIMEOUT_TYPE|IMAGE_NAME|MODULE_NAME|FAILURE_BUCKET_ID|Arg[1-4]):' | ForEach-Object { $_.Line }
'', '== Treiber im Stack (ohne nt) =='
$out | Select-String ' : ([A-Za-z0-9_]+)\+0x' | ForEach-Object { $_.Matches[0].Groups[1].Value } | Where-Object { $_ -ne 'nt' } | Select-Object -Unique

# VIDEO_ENGINE_TIMEOUT_DETECTED (0x141) / VIDEO_TDR_FAILURE (0x116/0x117): Arg2 points into the responsible driver.
$code = (& $kd -z $Path -y $sym -c '.bugcheck; q' 2>&1 | Select-String 'Bugcheck code ([0-9a-fA-F]+)').Matches.Groups[1].Value
if ($code -match '^0*(141|116|117)$') {
    $arg2 = ($out | Select-String '^Arg2:\s+([0-9a-fA-F`]+)').Matches.Groups[1].Value
    '', "== Verantwortliches Modul (Arg2 = $arg2) =="
    & $kd -z $Path -y $sym -c "lmv a $arg2; q" 2>&1 | Select-String 'Image name|Timestamp:' | ForEach-Object { $_.Line.Trim() }
}
"", "Bugcheck laut .bugcheck: 0x$code"
