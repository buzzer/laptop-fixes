# Draws the app icon (toggle switches on a blue tile) with WPF and writes ..\NbookHxControl.ico.
# The ICO holds PNG frames in several sizes; sizes up to 24 px get a simplified single switch.
#   powershell -ExecutionPolicy Bypass -File .\make-icon.ps1 [-PreviewPng C:\Temp\icon.png]
param([string]$PreviewPng)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, WindowsBase
$out = Join-Path (Split-Path -Parent $PSScriptRoot) 'NbookHxControl.ico'

function New-Brush([string]$c) { $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($c)); $b.Freeze(); $b }
function New-Rect([double]$x, [double]$y, [double]$w, [double]$h) { New-Object System.Windows.Rect($x, $y, $w, $h) }
function New-Point([double]$x, [double]$y) { New-Object System.Windows.Point($x, $y) }

# Renders one frame; all coordinates are on a 256 x 256 canvas.
function Get-FramePng([int]$size) {
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $k = $size / 256
    $dc.PushTransform((New-Object System.Windows.Media.ScaleTransform($k, $k)))
    $bg = New-Object System.Windows.Media.LinearGradientBrush(
        [System.Windows.Media.ColorConverter]::ConvertFromString('#4F8DF7'),
        [System.Windows.Media.ColorConverter]::ConvertFromString('#1E4FD8'), 90)
    $dc.DrawRoundedRectangle($bg, $null, (New-Rect 8 8 240 240), 56, 56)
    $green = New-Brush '#2BD46B'; $white = New-Brush '#FFFFFF'; $offTrack = New-Brush '#5C86E8'
    if ($size -le 24) {
        # one large switch, "on"
        $dc.DrawRoundedRectangle($green, $null, (New-Rect 28 80 200 96), 48, 48)
        $dc.DrawEllipse($white, $null, (New-Point 178 128), 36, 36)
    } else {
        # upper switch on, lower switch off
        $dc.DrawRoundedRectangle($green, $null, (New-Rect 44 52 168 68), 34, 34)
        $dc.DrawEllipse($white, $null, (New-Point 178 86), 26, 26)
        $dc.DrawRoundedRectangle($offTrack, $null, (New-Rect 44 136 168 68), 34, 34)
        $dc.DrawEllipse($white, $null, (New-Point 78 170), 26, 26)
    }
    $dc.Pop(); $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($size, $size, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object System.IO.MemoryStream
    $enc.Save($ms); $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$frames = @(foreach ($s in $sizes) { , (Get-FramePng $s) })

# ICO container: header, one 16-byte directory entry per frame, then the PNG data.
$ms = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter($ms)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $d = $frames[$i]
    $dim = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$d.Length); $bw.Write([uint32]$offset)
    $offset += $d.Length
}
foreach ($d in $frames) { $bw.Write([byte[]]$d) }
$bw.Flush()
[System.IO.File]::WriteAllBytes($out, $ms.ToArray())
"Symbol geschrieben: $out ($($sizes -join ', ') px)"

if ($PreviewPng) {
    # preview sheet: every size side by side, on light and on dark background
    $w = 40 + ($sizes | Measure-Object -Sum).Sum + 16 * $sizes.Count; $h = 2 * 256 + 60
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle((New-Brush '#F3F3F3'), $null, (New-Rect 0 0 $w ($h / 2)))
    $dc.DrawRectangle((New-Brush '#202020'), $null, (New-Rect 0 ($h / 2) $w ($h / 2)))
    $x = 20
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $img = New-Object System.Windows.Media.Imaging.BitmapImage
        $img.BeginInit(); $img.StreamSource = New-Object System.IO.MemoryStream(, $frames[$i]); $img.EndInit()
        $s = $sizes[$i]
        $dc.DrawImage($img, (New-Rect $x (20 + 256 - $s) $s $s))
        $dc.DrawImage($img, (New-Rect $x ($h / 2 + 10 + 256 - $s) $s $s))
        $x += $s + 16
    }
    $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [System.IO.File]::Create($PreviewPng); try { $enc.Save($fs) } finally { $fs.Dispose() }
    "Vorschau: $PreviewPng"
}
