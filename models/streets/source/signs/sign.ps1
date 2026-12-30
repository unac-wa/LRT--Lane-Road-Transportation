# Four printed atlases. Each lower half shows the same street from behind.
using namespace System.Drawing
using namespace System.Drawing.Drawing2D
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'
$font = [FontFamily]::new('Noto Sans SC')
$latin = [FontFamily]::new('Arial')
$border = [Pen]::new([Color]::White,15)
$separator = [Pen]::new([Color]::White,9)

function Write-SignLetter([string]$Text, $X, $Y, $Height, $Typeface = $font) {
    # The strokes in Noto Sans SC overlap. Even-odd filling punches holes
    # in their intersections, so preserve the font's winding rule.
    $outline = [GraphicsPath]::new([FillMode]::Winding)
    $outline.AddString($Text, $Typeface, 1, 240, [PointF]::new(0,0), [StringFormat]::GenericTypographic)
    $box = $outline.GetBounds()
    $scale = $Height / $box.Height
    $matrix = [Matrix]::new($scale,0,0,$scale,$X-($box.X+$box.Width/2)*$scale,$Y-($box.Y+$box.Height/2)*$scale)
    $outline.Transform($matrix)
    $canvas.FillPath([Brushes]::White, $outline)
    $matrix.Dispose()
    $outline.Dispose()
}

function Write-RoadPlate($File, $Name, $English, $Axis, $Numbers) {
    $bitmap = [Bitmap]::new(2048,1228)
    $canvas = [Graphics]::FromImage($bitmap)
    $canvas.SmoothingMode = [SmoothingMode]::AntiAlias
    $canvas.Clear([Color]::FromArgb(7,81,163))
    foreach ($side in 0,1) {
        $outline = [GraphicsPath]::new()
        $outline.AddArc(20,20,22,22,180,90)
        $outline.AddArc(2006,20,22,22,270,90)
        $outline.AddArc(2006,572,22,22,0,90)
        $outline.AddArc(20,572,22,22,90,90)
        $outline.CloseFigure()
        $canvas.DrawPath($border, $outline)
        $outline.Dispose()
        foreach ($x in 332,1716) { $canvas.DrawLine($separator,$x,65,$x,549) }
        foreach ($i in 0,1,2) {
            Write-SignLetter $Name[$i] (594+430*$i) 202 244
        }
        Write-SignLetter $English 1024 464 150 $latin
        foreach ($i in 0,1) {
            $x = 178+1692*$i
            $dir = 1-2*$i
            $points = foreach ($p in @(-101,0),@(-16,-68),@(-16,-23),@(101,-23),@(101,23),@(-16,23),@(-16,68)) {
                [Point]::new(($x+$dir*$p[0]),(315+$p[1]))
            }
            $canvas.FillPolygon([Brushes]::White,[Point[]]$points)
            $end = $side -bxor $i
            Write-SignLetter $Axis[$end][0] ($x-59) 148 103
            Write-SignLetter $Axis[$end][1] ($x+63) 149 82 $latin
            Write-SignLetter $Numbers[$end] $x 475 88 $latin
        }
        $canvas.TranslateTransform(0,614)
    }
    $bitmap.Save((Join-Path $PSScriptRoot $File),[Imaging.ImageFormat]::Png)
    $canvas.Dispose()
    $bitmap.Dispose()
}

Write-RoadPlate 'sign.png'  '云浦路' 'Yunpu Rd.'   @('西W','东E') @(198,102)
Write-RoadPlate 'sign1.png' '青岚路' 'Qinglan Rd.' @('西W','东E') @(357,221)
Write-RoadPlate 'sign2.png' '静溪路' 'Jingxi Rd.'  @('南S','北N') @(156,268)
Write-RoadPlate 'sign3.png' '海棠路' 'Haitang Rd.' @('南S','北N') @(315,457)
$font.Dispose()
$latin.Dispose()
$border.Dispose()
$separator.Dispose()
