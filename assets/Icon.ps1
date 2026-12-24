# Draws the ClodHopper icon (own artwork, not Claude's logo): a playful orange
# burst whose rays bend as if it is spinning round, on a light peach tile. Used
# for the Mac icon by Build-Mac.ps1 and for ClaudeAccounts.ico by Save-Ico below.
Add-Type -AssemblyName PresentationCore, PresentationFramework, WindowsBase
function Brush($hex) { $b = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); $b }
function Pt($x, $y) { New-Object System.Windows.Point $x, $y }

$orange = Brush '#D9623B'
$peach = Brush '#FFEFE6'

# The mark for a tile $s wide. Every ray turns $twist degrees on its way out and
# widens towards a rounded tip. Small sizes are drawn a little bigger and with
# thinner roots, and the smallest have fewer rays, so the gaps stay open.
function Get-Mark([double]$s, [int]$n = 64) {   # $n: points along each ray
    if ($s -ge 32) { $count = 8; $start = -104; $twist = 50; $reach = 0.415; $root = 0.075; $tip = 0.11; $bend = 1.15 }
    elseif ($s -ge 24) { $count = 8; $start = -104; $twist = 48; $reach = 0.435; $root = 0.06; $tip = 0.105; $bend = 1.15 }
    else { $count = 6; $start = -112; $twist = 52; $reach = 0.45; $root = 0.09; $tip = 0.14; $bend = 1.1 }
    $h = $tip * $s / 2; $length = $reach * $s - $h
    $g = New-Object System.Windows.Media.StreamGeometry
    $g.FillRule = 'Nonzero'
    $ctx = $g.Open()
    for ($k = 0; $k -lt $count; $k++) {
        $x = New-Object double[] ($n + 1); $y = New-Object double[] ($n + 1)      # along the middle of the ray
        for ($i = 0; $i -le $n; $i++) {
            $a = ($start + 360 / $count * $k + $twist * [Math]::Pow($i / $n, $bend)) * [Math]::PI / 180
            $x[$i] = $s / 2 + $length * $i / $n * [Math]::Cos($a); $y[$i] = $s / 2 + $length * $i / $n * [Math]::Sin($a)
        }
        $one = New-Object System.Windows.Point[] ($n + 1); $two = New-Object System.Windows.Point[] ($n + 1)      # its two sides
        for ($i = 0; $i -le $n; $i++) {
            $from = [Math]::Max(0, $i - 1); $to = [Math]::Min($n, $i + 1)
            $dx = $x[$to] - $x[$from]; $dy = $y[$to] - $y[$from]; $w = ($root + ($tip - $root) * $i / $n) * $s / 2 / [Math]::Sqrt($dx * $dx + $dy * $dy)
            $one[$i] = Pt ($x[$i] + $dy * $w) ($y[$i] - $dx * $w)
            $two[$n - $i] = Pt ($x[$i] - $dy * $w) ($y[$i] + $dx * $w)
        }
        $ctx.BeginFigure($one[0], $true, $true)
        $ctx.PolyLineTo($one, $true, $true)
        $ctx.ArcTo($two[0], (New-Object System.Windows.Size $h, $h), 0, $false, 'Clockwise', $true, $true)
        $ctx.PolyLineTo($two, $true, $true)
    }
    $ctx.Close(); $g.Freeze()
    return $g
}
# The tile behind it: a square with softly rounded sides.
function Get-Tile([double]$s) {
    $points = New-Object System.Windows.Point[] 720
    for ($i = 0; $i -lt 720; $i++) {
        $c = [Math]::Cos($i * [Math]::PI / 360); $d = [Math]::Sin($i * [Math]::PI / 360)
        $points[$i] = Pt ($s / 2 * (1 + [Math]::Sign($c) * [Math]::Pow([Math]::Abs($c), 0.42))) ($s / 2 * (1 + [Math]::Sign($d) * [Math]::Pow([Math]::Abs($d), 0.42)))
    }
    $g = New-Object System.Windows.Media.StreamGeometry
    $ctx = $g.Open(); $ctx.BeginFigure($points[0], $true, $true); $ctx.PolyLineTo($points, $true, $true); $ctx.Close(); $g.Freeze()
    return $g
}
# $margin: empty space around the tile, as a share of the icon's size.
function Render-Icon([int]$size, [double]$margin = 0.1) {
    $o = [Math]::Round($size * $margin); $side = $size - 2 * $o
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.PushTransform((New-Object System.Windows.Media.TranslateTransform $o, $o))
    $dc.DrawGeometry($peach, $null, (Get-Tile $side))
    $dc.DrawGeometry($orange, $null, (Get-Mark $side))
    $dc.Close()
    $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($dv); $bmp.Freeze()
    return $bmp
}
function Get-Png($bmp) {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object System.IO.MemoryStream; $enc.Save($ms); return , $ms.ToArray()
}
# The README's logo, the mark and the name side by side. The letters are saved as
# shapes, so it looks the same without the font. The colours are the website's:
#   . assets\Icon.ps1; Save-WideLogo "$PWD\assets\logo-wide.svg" '#23110B'; Save-WideLogo "$PWD\assets\logo-wide-dark.svg" '#FFEFE6'
function Save-WideLogo([string]$path, [string]$textColour) {
    $font = New-Object System.Windows.Media.GlyphTypeface ([Uri](Join-Path (Split-Path $PSScriptRoot) 'windows\fonts\HankenGrotesk-SemiBold.ttf'))
    $size = 64; $mark = Get-Mark 105 24; $b = $mark.Bounds
    $x = $b.Width + 24; $line = $b.Height / 2 + $font.CapsHeight * $size / 2      # capitals sit level with the mark
    $name = New-Object System.Windows.Media.GeometryGroup; $name.FillRule = 'Nonzero'
    foreach ($c in 'ClodHopper'.ToCharArray()) {
        $i = $font.CharacterToGlyphMap[[int]$c]
        $g = $font.GetGlyphOutline($i, $size, $size).Clone(); $g.Transform = New-Object System.Windows.Media.TranslateTransform $x, $line
        $name.Children.Add($g); $x += ($font.AdvanceWidths[$i] - 0.02) * $size
    }
    $word = [System.Windows.Media.PathGeometry]::CreateFromGeometry($name)
    $corner = New-Object System.Windows.Media.GeometryGroup; $corner.FillRule = 'Nonzero'      # a group, so its shift ends up in the points
    $mark = $mark.Clone(); $mark.Transform = New-Object System.Windows.Media.TranslateTransform (-$b.X), (-$b.Y); $corner.Children.Add($mark)
    $mark = [System.Windows.Media.PathGeometry]::CreateFromGeometry($corner)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $draw = { param($g) [regex]::Replace(($g.ToString($inv) -replace '^F1\s*'), '-?\d+\.\d+(E-?\d+)?', { param($m) [Math]::Round([double]::Parse($m.Value, $inv), 2).ToString($inv) }) }
    $w = [Math]::Ceiling($word.Bounds.Right); $h = [Math]::Ceiling([Math]::Max($b.Height, $word.Bounds.Bottom))
    [IO.File]::WriteAllText($path, "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"$w`" height=`"$h`" viewBox=`"0 0 $w $h`" role=`"img`" aria-label=`"ClodHopper`"><path fill=`"#D9623B`" d=`"$(& $draw $mark)`"/><path fill=`"$textColour`" d=`"$(& $draw $word)`"/></svg>`n")
}
# One size of the Windows icon as a plain bitmap: the pixels from the bottom up, then the see-through ones.
function Get-Dib($bmp) {
    $n = $bmp.PixelWidth; $row = 4 * $n; $maskRow = 4 * [Math]::Ceiling($n / 32)
    $px = New-Object byte[] ($row * $n); $mask = New-Object byte[] ($maskRow * $n)
    (New-Object System.Windows.Media.Imaging.FormatConvertedBitmap $bmp, ([System.Windows.Media.PixelFormats]::Bgra32), $null, 0).CopyPixels($px, $row, 0)
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    foreach ($v in 40, $n, (2 * $n)) { $w.Write([int]$v) }
    $w.Write([int16]1); $w.Write([int16]32)
    foreach ($v in 0, ($px.Length + $mask.Length), 0, 0, 0, 0) { $w.Write([int]$v) }
    for ($y = 0; $y -lt $n; $y++) {
        $w.Write($px, $row * ($n - 1 - $y), $row)
        for ($x = 0; $x -lt $n; $x++) { if ($px[$row * ($n - 1 - $y) + 4 * $x + 3] -eq 0) { $i = $maskRow * $y + [Math]::Floor($x / 8); $mask[$i] = $mask[$i] -bor (0x80 -shr ($x % 8)) } }
    }
    $w.Write($mask); return , $ms.ToArray()
}
# The Windows icon, all sizes in one file:  . assets\Icon.ps1; Save-Ico "$PWD\windows\ClaudeAccounts.ico"
# The square logo:  [IO.File]::WriteAllBytes("$PWD\assets\logo.png", (Get-Png (Render-Icon 1024 0)))
# Only the largest is a PNG: Chrome can't read those for its list of downloads.
function Save-Ico([string]$path) {
    $sizes = 16, 20, 24, 30, 32, 36, 40, 48, 64, 256
    $images = @($sizes | ForEach-Object { $b = Render-Icon $_ 0; , $(if ($_ -lt 256) { Get-Dib $b } else { Get-Png $b }) })
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
    $at = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $d = [byte]($sizes[$i] % 256)
        $w.Write($d); $w.Write($d); $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]32)
        $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$at); $at += $images[$i].Length
    }
    foreach ($b in $images) { $w.Write([byte[]]$b) }
    [IO.File]::WriteAllBytes($path, $ms.ToArray())
}
