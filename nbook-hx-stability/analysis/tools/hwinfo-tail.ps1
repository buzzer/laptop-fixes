# Shows the last measurements of a HWiNFO CSV log (German sensor names) and the maxima.
# HWiNFO repeats some column names, so the CSV is parsed by column index instead of Import-Csv.
#   powershell -ExecutionPolicy Bypass -File .\hwinfo-tail.ps1 -Path "$env:USERPROFILE\Downloads\xxx_hwinfo_log.CSV" -Last 40
param(
    [string]$Path = (Get-ChildItem "$env:USERPROFILE\Downloads" -Filter '*hwinfo*.CSV' | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName,
    [int]$Last = 40
)
if (-not $Path -or -not (Test-Path $Path)) { throw 'Keine HWiNFO-CSV gefunden (-Path angeben).' }
$lines = Get-Content $Path -Encoding Default
$hdr = ($lines[0] -split ',(?=(?:[^"]*"[^"]*")*[^"]*$)') | ForEach-Object { $_.Trim('"') }
$data = @($lines[1..($lines.Count - 1)] | Where-Object { $_ -match '^\d{2}\.\d{2}\.\d{4},' } | ForEach-Object { , ($_ -split ',') })
$degC = [string][char]0x00B0 + 'C'   # keep this file ASCII-only for Windows PowerShell 5.1
$cols = [ordered]@{
    RAM = 'Auslastung des physikalischen Speichers [%]'; CPUt = "CPU (Tctl/Tdie) [$degC]"; CPUw = 'CPU-Gesamt-Leistungsaufnahme [W]'
    GPUt = "GPU-Temperatur [$degC]"; GPUw = 'GPU ASIC Leistung [W]'; GPUu = 'GPU-Auslastung [%]'; TL = 'Thermal Limit [%]'
    Akku = 'Ladezustand [%]'; LadeW = 'Laderate [W]'; BatV = 'Batterie-Spannung [V]'
    PL = 'Drosselungsgrund - Leistung [Yes/No]'; Strom = 'Drosselungsgrund - Strom [Yes/No]'; Therm = 'Drosselungsgrund - Thermisch [Yes/No]'
}
$idx = @{}; foreach ($k in $cols.Keys) { $idx[$k] = [array]::IndexOf($hdr, $cols[$k]) }
"Datei: $Path"
"Zeitraum: $($data[0][1]) - $($data[-1][1]), Messpunkte: $($data.Count)"
''
('{0,-13}' -f 'Zeit') + (($cols.Keys | ForEach-Object { '{0,7}' -f $_ }) -join '')
$data | Select-Object -Last $Last | ForEach-Object { $r = $_; ('{0,-13}' -f $r[1]) + (($cols.Keys | ForEach-Object { '{0,7}' -f $(if ($idx[$_] -ge 0) { $r[$idx[$_]] } else { '-' }) }) -join '') }
''
'== Maxima =='
foreach ($k in 'RAM', 'CPUt', 'CPUw', 'GPUt', 'GPUw', 'TL') {
    if ($idx[$k] -lt 0) { continue }
    $v = $data | ForEach-Object { $x = $_[$idx[$k]]; if ($x -match '^-?[0-9.]+$') { [double]::Parse($x, [cultureinfo]::InvariantCulture) } }
    '{0,-5} max {1}' -f $k, ($v | Measure-Object -Maximum).Maximum
}
foreach ($k in 'PL', 'Strom', 'Therm') { if ($idx[$k] -ge 0) { '{0,-5} Ja: {1}x' -f $k, @($data | Where-Object { $_[$idx[$k]] -match '^(Ja|Yes)$' }).Count } }
