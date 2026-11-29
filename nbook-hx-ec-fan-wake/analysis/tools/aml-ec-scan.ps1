# Minimal AML scanner (read-only): EC OperationRegions + Fields, _Qxx methods, WMI _WDG GUIDs
param([string[]]$Paths)

function Get-PkgLen([byte[]]$b, [int]$i) {
    $lead = $b[$i]; $n = $lead -shr 6
    if ($n -eq 0) { return @(($lead -band 0x3F), ($i + 1)) }
    $v = $lead -band 0x0F
    for ($k = 0; $k -lt $n; $k++) { $v = $v -bor ([int]$b[$i + 1 + $k] -shl (4 + 8 * $k)) }
    return @($v, ($i + 1 + $n))
}
function Test-Lead($c) { ($c -eq 0x5F) -or ($c -ge 0x41 -and $c -le 0x5A) }
function Test-NameChar($c) { (Test-Lead $c) -or ($c -ge 0x30 -and $c -le 0x39) }
function Get-NameString([byte[]]$b, [int]$i) {
    $s = ''
    while ($b[$i] -eq 0x5C -or $b[$i] -eq 0x5E) { $s += [char]$b[$i]; $i++ }
    if ($b[$i] -eq 0) { return @($s, ($i + 1)) }
    if ($b[$i] -eq 0x2E) { $cnt = 2; $i++ } elseif ($b[$i] -eq 0x2F) { $cnt = $b[$i + 1]; $i += 2 } else { $cnt = 1 }
    $segs = @()
    for ($k = 0; $k -lt $cnt; $k++) {
        if ($i + 4 -gt $b.Length) { return $null }
        if (-not (Test-Lead $b[$i])) { return $null }
        for ($q = 1; $q -lt 4; $q++) { if (-not (Test-NameChar $b[$i + $q])) { return $null } }
        $segs += ([Text.Encoding]::ASCII.GetString($b, $i, 4)); $i += 4
    }
    return @(($s + ($segs -join '.')), $i)
}
function Get-Int([byte[]]$b, [int]$i) {
    switch ($b[$i]) {
        0x00 { return @(0, ($i + 1)) }
        0x01 { return @(1, ($i + 1)) }
        0xFF { return @(0xFFFFFFFF, ($i + 1)) }
        0x0A { return @([int]$b[$i + 1], ($i + 2)) }
        0x0B { return @([BitConverter]::ToUInt16($b, $i + 1), ($i + 3)) }
        0x0C { return @([BitConverter]::ToUInt32($b, $i + 1), ($i + 5)) }
        0x0E { return @([BitConverter]::ToUInt64($b, $i + 1), ($i + 9)) }
    }
    return @($null, $i)
}
function Find-Bytes([byte[]]$b, [byte[]]$pat) {
    $res = New-Object System.Collections.Generic.List[int]
    for ($i = 0; $i -le $b.Length - $pat.Length; $i++) {
        if ($b[$i] -ne $pat[0]) { continue }
        $ok = $true
        for ($k = 1; $k -lt $pat.Length; $k++) { if ($b[$i + $k] -ne $pat[$k]) { $ok = $false; break } }
        if ($ok) { $res.Add($i) }
    }
    return $res
}

foreach ($p in $Paths) {
    $b = [IO.File]::ReadAllBytes($p)
    $out = New-Object System.Collections.Generic.List[string]
    $ec = @{}
    foreach ($m in (Find-Bytes $b @(0x5B, 0x80))) {
        $r = Get-NameString $b ($m + 2); if (-not $r) { continue }
        $j = $r[1]; if ($j -ge $b.Length) { continue }
        if ($b[$j] -ne 3) { continue }
        $o = Get-Int $b ($j + 1); $l = Get-Int $b $o[1]
        $short = ($r[0] -split '\.')[-1].TrimStart('\', '^')
        $ec[$short] = $true
        $out.Add("  OperationRegion $($r[0]): EmbeddedControl offset=$($o[0]) len=$($l[0])  (Tabellen-Offset 0x{0:X})" -f $m)
    }
    foreach ($m in (Find-Bytes $b @(0x5B, 0x81))) {
        $pl = Get-PkgLen $b ($m + 2); $end = ($m + 2) + $pl[0]
        $r = Get-NameString $b $pl[1]; if (-not $r) { continue }
        $short = ($r[0] -split '\.')[-1].TrimStart('\', '^')
        if (-not $ec.ContainsKey($short)) { continue }
        $j = $r[1]; $flags = $b[$j]; $j++
        $acc = @('Any', 'Byte', 'Word', 'DWord', 'QWord', 'Buffer')[[Math]::Min(($flags -band 0x0F), 5)]
        $out.Add(("  Field({0}, {1}Acc) @0x{2:X}:" -f $r[0], $acc, $m))
        $bit = 0
        while ($j -lt $end) {
            $c = $b[$j]
            if ($c -eq 0x00) { $x = Get-PkgLen $b ($j + 1); $bit += $x[0]; $j = $x[1] }
            elseif ($c -eq 0x01) { $j += 3 }
            elseif ($c -eq 0x03) { $j += 4 }
            elseif (Test-Lead $c) {
                $fn = [Text.Encoding]::ASCII.GetString($b, $j, 4); $x = Get-PkgLen $b ($j + 4); $n = $x[0]; $j = $x[1]
                $byte = [int][Math]::Floor($bit / 8); $sb = [int]($bit % 8)
                if (($n % 8 -eq 0) -and ($sb -eq 0)) {
                    $d = '0x{0:X2}' -f $byte; if ($n -gt 8) { $d += '..0x{0:X2}' -f [int]($byte + $n / 8 - 1) }; $d += " ($n Bit)"
                } else { $d = '0x{0:X2}.{1} ({2} Bit)' -f $byte, $sb, $n }
                $out.Add(('      {0,-22} {1}' -f $d, $fn)); $bit += $n
            } else { break }
        }
    }
    $txt = [Text.Encoding]::ASCII.GetString($b)
    $qs = [regex]::Matches($txt, '_Q[0-9A-F]{2}') | ForEach-Object Value | Sort-Object -Unique
    if ($qs) { $out.Add('  EC-Query-Methoden: ' + ($qs -join ' ')) }
    foreach ($m in [regex]::Matches($txt, '_WDG\x11')) {
        $i = $m.Index + 5; $pl = Get-PkgLen $b $i; $sz = Get-Int $b $pl[1]; $start = $sz[1]
        if ($null -eq $sz[0]) { continue }
        $out.Add(("  _WDG @0x{0:X}: {1} WMI-Block(s)" -f $m.Index, [Math]::Floor($sz[0] / 20)))
        for ($k = 0; $k + 20 -le $sz[0]; $k += 20) {
            $gb = New-Object byte[] 16; [Array]::Copy($b, $start + $k, $gb, 0, 16)
            $g = [Guid]::new($gb)
            $o1 = $b[$start + $k + 16]; $o2 = $b[$start + $k + 17]; $inst = $b[$start + $k + 18]; $fl = $b[$start + $k + 19]
            $kind = @(); if ($fl -band 2) { $kind += 'Methode' }; if ($fl -band 8) { $kind += 'Event' }; if ($fl -band 1) { $kind += 'Expensive' }; if ($fl -band 4) { $kind += 'String' }
            if ($fl -band 8) { $oid = 'Notify 0x{0:X2}' -f $o1 } else { $oid = [string][char]$o1 + [char]$o2 }
            if (-not $kind) { $kind = @('Daten') }
            $out.Add(('      {0}  ObjectId={1}  Instanzen={2}  {3}' -f $g, $oid, $inst, ($kind -join ',')))
        }
    }
    $names = [regex]::Matches($txt, '(?<![A-Z0-9_])(FAN[0-9A-Z_]|[A-Z_]?RPM[0-9A-Z_]|TACH|FSPD|FDUT|FMOD|PWM[0-9A-Z_]|CTMP|WFAN|FANS)') | ForEach-Object Value | Sort-Object -Unique
    if ($names) { $out.Add('  Auffaellige Namen: ' + ($names -join ' ')) }
    if ($out.Count) { "== $([IO.Path]::GetFileName($p))"; $out }
}
