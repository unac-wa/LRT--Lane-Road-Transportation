Add-Type -AssemblyName System.Drawing
$bitmap = [System.Drawing.Bitmap]::new(512, 1024)
$canvas = [System.Drawing.Graphics]::FromImage($bitmap)
$canvas.Clear([System.Drawing.Color]::Black)
$canvas.TextRenderingHint = 'AntiAliasGridFit'
$font = [System.Drawing.Font]::new('Microsoft YaHei', 116, 'Bold', 'Pixel')
$format = [System.Drawing.StringFormat]::new()
$format.Alignment = 'Center'
$format.LineAlignment = 'Center'
$y = 96
foreach ($line in '直行车辆','允许进入','待行区','直行车辆','禁止进入','待行区') {
    $canvas.DrawString($line, $font, [System.Drawing.Brushes]::White, 256, $y, $format)
    $y += 160
    if ($y -eq 576) { $y += 32 }
}
$bitmap.Save((Join-Path $PSScriptRoot '05_text.png'), [System.Drawing.Imaging.ImageFormat]::Png)
$canvas.Dispose()
$bitmap.Dispose()
$font.Dispose()
$format.Dispose()
