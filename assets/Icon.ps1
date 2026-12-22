# Draws the ClodHopper icon (own artwork, not Claude's logo), orange on white:
# a burst with its bottom right cut away around a pair of swap arrows. Used for
# the Mac icon by Build-Mac.ps1 and for ClaudeAccounts.ico by Save-Ico below.
Add-Type -AssemblyName PresentationCore, PresentationFramework, WindowsBase
function Brush($hex) { $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); $b }
function Pt($x, $y) { New-Object System.Windows.Point $x, $y }

$orange = Brush '#D9623B'
$white = Brush '#FFFFFF'

# Rays that widen towards a rounded tip. $rays: angle, length pairs.
function Get-Burst($cx, $cy, $rays, $rootWidth, $tipWidth) {
    $g = New-Object System.Windows.Media.StreamGeometry
    $g.FillRule = 'Nonzero'
    $ctx = $g.Open()
    $b = $rootWidth / 2; $h = $tipWidth / 2
    foreach ($ray in $rays) {
        $c = [Math]::Cos($ray[0] * [Math]::PI / 180); $s = [Math]::Sin($ray[0] * [Math]::PI / 180); $d = $ray[1] - $h
        $ctx.BeginFigure((Pt ($cx + $b * $s) ($cy - $b * $c)), $true, $true)
        $ctx.LineTo((Pt ($cx + $d * $c + $h * $s) ($cy + $d * $s - $h * $c)), $true, $true)
        $ctx.ArcTo((Pt ($cx + $d * $c - $h * $s) ($cy + $d * $s + $h * $c)), (New-Object System.Windows.Size $h, $h), 0, $false, 'Clockwise', $true, $true)
        $ctx.LineTo((Pt ($cx - $b * $s) ($cy + $b * $c)), $true, $true)
    }
    $ctx.Close(); $g.Freeze()
    return $g
}
function Get-Outline($geo, $width) {
    $pen = New-Object System.Windows.Media.Pen $orange, $width
    $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'; $pen.LineJoin = 'Round'
    return $geo.GetWidenedPathGeometry($pen, 0.005, 'Absolute')
}
function Join-Shape($a, $b, $how) { [System.Windows.Media.Geometry]::Combine($a, $b, $how, $null, 0.005, 'Absolute') }

# The whole mark. Arrows run from $x0 to $x1 at heights $y1 and $y2, $head is
# the size of their half heads. The burst keeps the same $gap to them all round,
# and the points that cut leaves are rounded by $soft. $reach carries the cut's
# top edge on to the left, so both shortened rays end on one straight line.
function Get-Mark($burst, $x0, $x1, $y1, $y2, $head, $line, $gap, $soft, $reach) {
    $n = { param($v) $v.ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }
    $path = 'M {0},{2} H {1} L {4},{5} M {1},{3} H {0} L {6},{7}' -f @($x0, $x1, $y1, $y2, ($x1 - $head), ($y1 - $head), ($x0 + $head), ($y2 + $head) | ForEach-Object { & $n $_ })
    $lines = [System.Windows.Media.Geometry]::Parse($path)
    $between = New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect $x0, $y1, ($x1 - $x0), ($y2 - $y1))
    $cut = Join-Shape (Get-Outline $lines ($line + 2 * $gap)) $between 'Union'
    if ($reach) { $cut = Join-Shape $cut (New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect ($x0 - $reach), ($y1 - $line / 2 - $gap), ($reach + 1), ($line + 2 * $gap))) 'Union' }
    $rest = Join-Shape $burst $cut 'Exclude'
    if ($soft) {
        $core = Join-Shape $rest (Get-Outline $rest (2 * $soft)) 'Exclude'
        $rest = Join-Shape $core (Get-Outline $core (2 * $soft)) 'Union'
    }
    $mark = Join-Shape $rest (Get-Outline $lines $line) 'Union'
    $mark.Freeze()
    return $mark
}
$burst = Get-Burst 57 56 @(@(-92, 47.9), @(-57, 44.6), @(-27, 47.9), @(4, 43.9), @(36, 47.9), @(70, 44.6), @(101, 47.9), @(134, 45.2), @(167, 47.9), @(199, 43.9), @(232, 46.6)) 6.65 11.2
$mark = Get-Mark $burst 69.5 110 84 98 9.5 8 4.6 1.7 11.2

function Get-Tile([int]$size, $offset, $side, $geo) {
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRoundedRectangle($white, $null, (New-Object System.Windows.Rect $offset, $offset, $side, $side), ($side * 0.2265), ($side * 0.2265))
    $dc.DrawGeometry($orange, $null, $geo)
    $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv); $bmp.Freeze()
    return $bmp
}
# $margin: empty space around the tile, as a share of the icon's size.
function Render-Icon([int]$size, [double]$margin = 0.1) {
    $side = $size * (1 - 2 * $margin); $o = $size * $margin
    $k = $side / 128 * 0.92; $b = $mark.Bounds
    $m = New-Object System.Windows.Media.Matrix $k, 0, 0, $k, ($o + $side / 2 - $k * ($b.X + $b.Width / 2)), ($o + $side / 2 - $k * ($b.Y + $b.Height / 2))
    $geo = $mark.Clone(); $geo.Transform = New-Object System.Windows.Media.MatrixTransform $m
    return Get-Tile $size $o $side $geo
}
# Taskbar and title bar sizes: the same mark with thicker arrows on whole
# pixels (and fewer rays below 30), because the full one blurs when it is small.
function Render-SmallIcon([int]$s) {
    $line = [Math]::Max(2, [Math]::Round($s * 0.083)); $half = ($line % 2) / 2
    $y1 = [Math]::Round($s * 0.655) - $half; $y2 = $y1 + [Math]::Max($line + 1, [Math]::Round($s * 0.155))
    if ($s -lt 30) { $rays = @(0..7 | ForEach-Object { , @((-90 + 45 * $_), ($s * 0.37)) }); $w = 2; $c = [Math]::Round($s * 0.42) }
    else { $rays = @(@(-92, 36), @(-57, 33.5), @(-27, 36), @(4, 33), @(36, 36), @(70, 33.5), @(101, 36), @(134, 34), @(167, 36), @(199, 33), @(232, 35) | ForEach-Object { , @($_[0], ($_[1] / 36 * $s * 0.385)) }); $w = $s * 0.092; $c = $s * 0.435 }
    $geo = Get-Mark (Get-Burst $c $c $rays ($w * 0.75) $w) ($s * 0.54) ($s * 0.895) $y1 $y2 ($s * 0.09) $line ([Math]::Max(1, $s * 0.04)) 0 $(if ($s -lt 30) { 0 } else { $s * 0.09 })
    return Get-Tile $s 0 $s $geo
}
function Get-Png($bmp) {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object System.IO.MemoryStream; $enc.Save($ms); return , $ms.ToArray()
}
# The Windows icon, all sizes in one file:  . assets\Icon.ps1; Save-Ico "$PWD\windows\ClaudeAccounts.ico"
function Save-Ico([string]$path) {
    $sizes = 16, 20, 24, 30, 32, 36, 40, 48, 64, 256
    $pngs = @($sizes | ForEach-Object { , (Get-Png $(if ($_ -le 48) { Render-SmallIcon $_ } else { Render-Icon $_ 0 })) })
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
    $at = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $d = [byte]($sizes[$i] % 256)
        $w.Write($d); $w.Write($d); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]32)
        $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$at); $at += $pngs[$i].Length
    }
    foreach ($b in $pngs) { $w.Write([byte[]]$b) }
    [IO.File]::WriteAllBytes($path, $ms.ToArray())
}
