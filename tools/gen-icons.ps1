Add-Type -AssemblyName System.Drawing

function New-Icon([string]$path, [int]$size, [string]$accent, [string]$glyph) {
  $bmp = New-Object System.Drawing.Bitmap($size, $size)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.Clear([System.Drawing.Color]::Transparent)

  $pad = [int]($size * 0.06)
  $rect = New-Object System.Drawing.Rectangle($pad, $pad, ($size - 2*$pad), ($size - 2*$pad))
  $radius = [int]($size * 0.14)

  $bg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 34, 38, 45))
  $g.FillRectangle($bg, $rect)
  $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, $null, 0, 0), 1)
  $pen.Dispose()

  $borderColor = [System.Drawing.ColorTranslator]::FromHtml($accent)
  $border = New-Object System.Drawing.Pen($borderColor, [float]($size * 0.018))
  $g.DrawRectangle($border, $rect)

  $grid = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(38, 255, 255, 255), 1)
  for ($i = 1; $i -lt 8; $i++) {
    $x = $rect.Left + [int]($rect.Width * $i / 8)
    $y = $rect.Top + [int]($rect.Height * $i / 8)
    $g.DrawLine($grid, $x, $rect.Top, $x, $rect.Bottom)
    $g.DrawLine($grid, $rect.Left, $y, $rect.Right, $y)
  }

  $cx = [int]($size / 2); $cy = [int]($size / 2)
  $legPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 200, 208, 216), [float]($size * 0.022))
  $legLen = [int]($size * 0.30)
  foreach ($angle in 30, 90, 150, 210, 270, 330) {
    $rad = $angle * [Math]::PI / 180
    $x2 = [int]($cx + [Math]::Cos($rad) * $legLen)
    $y2 = [int]($cy + [Math]::Sin($rad) * $legLen)
    $g.DrawLine($legPen, $cx, $cy, $x2, $y2)
  }

  $bodyR = [int]($size * 0.16)
  $body = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 210, 218, 226))
  $g.FillEllipse($body, ($cx - $bodyR), ($cy - $bodyR), (2 * $bodyR), (2 * $bodyR))

  $coreR = [int]($size * 0.09)
  $core = New-Object System.Drawing.SolidBrush($borderColor)
  $g.FillEllipse($core, ($cx - $coreR), ($cy - $coreR), (2 * $coreR), (2 * $coreR))

  if ($glyph -eq 'pool') {
    $ring = New-Object System.Drawing.Pen($borderColor, [float]($size * 0.03))
    $r = [int]($size * 0.30)
    $g.DrawEllipse($ring, ($cx - $r), ($cy - $r), (2 * $r), (2 * $r))
    $ring2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(160, $borderColor), [float]($size * 0.015))
    $r2 = [int]($size * 0.36)
    $g.DrawEllipse($ring2, ($cx - $r2), ($cy - $r2), (2 * $r2), (2 * $r2))
  } elseif ($glyph -eq 'port') {
    $house = New-Object System.Drawing.Pen($borderColor, [float]($size * 0.03))
    $g.DrawRectangle($house, ($cx - [int]($size*0.22)), ($cy - [int]($size*0.16)), [int]($size*0.44), [int]($size*0.32))
    $g.DrawLine($house, ($cx - [int]($size*0.22)), ($cy - [int]($size*0.16)), $cx, ($cy - [int]($size*0.30)))
    $g.DrawLine($house, ($cx + [int]($size*0.22)), ($cy - [int]($size*0.16)), $cx, ($cy - [int]($size*0.30)))
  }

  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $bmp.Dispose()
}

New-Icon 'graphics\icons\crot-drone-port.png'      256 '#59c1d6' 'port'
New-Icon 'graphics\icons\crot-capacity.png'        256 '#6fbf73' 'pool'
New-Icon 'graphics\icons\crot-capacity-inf.png'    256 '#8fd18f' 'pool'
New-Icon 'graphics\icons\crot-upgrade-2.png'       256 '#7fb2ff' 'none'
New-Icon 'graphics\icons\crot-upgrade-3.png'       256 '#c48cff' 'none'
New-Icon 'graphics\icons\crot-commander.png'        64 '#f0b45a' 'none'
New-Icon 'graphics\icons\crot-ammo-laser.png'       64 '#ff8f6b' 'none'
New-Icon 'graphics\icons\crot-ammo-beam.png'        64 '#6bd6ff' 'none'
New-Icon 'graphics\icons\crot-gun-mg.png'           64 '#f0a24a' 'none'
New-Icon 'graphics\icons\crot-gun-laser.png'        64 '#ff6b6b' 'none'
New-Icon 'graphics\icons\crot-gun-arc.png'          64 '#6bd6ff' 'none'