# Verify that every graphics asset referenced by Lua exists, and that every
# file listed in graphics/generated-manifest.txt is a real PNG.
#
#   powershell -ExecutionPolicy Bypass -File tools\check-assets.ps1
#
# This is the layer that catches a typo in a sprite path, or a committed icon
# that the art pipeline forgot to regenerate.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$prefix = '__combat-robot-overhaul-tdc__/'

$problems = @()
$checked = 0

$luaFiles = Get-ChildItem $root -Recurse -Filter '*.lua' -File |
  Where-Object { $_.FullName -notmatch '\\\.harness\\' }

$pattern = [regex]::Escape($prefix) + '([A-Za-z0-9_./-]+\.(?:png|ogg|wav))'
foreach ($file in $luaFiles) {
  $text = [IO.File]::ReadAllText($file.FullName)
  foreach ($match in [regex]::Matches($text, $pattern)) {
    $relative = $match.Groups[1].Value -replace '/', '\'
    $checked++
    if (-not (Test-Path (Join-Path $root $relative))) {
      $problems += "missing asset ($($file.Name)): $relative"
    }
  }
}

$manifest = Join-Path $root 'graphics\generated-manifest.txt'
if (-not (Test-Path $manifest)) {
  $problems += "missing manifest: graphics\generated-manifest.txt (run tools\gen-art.ps1)"
} else {
  foreach ($line in Get-Content $manifest) {
    $line = $line.Trim()
    if (-not $line) { continue }
    $full = Join-Path $root ($line -replace '/', '\')
    $checked++
    if (-not (Test-Path $full)) {
      $problems += "manifest entry not generated: $line"
      continue
    }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50) {
      $problems += "not a PNG: $line"
    }
  }
}

if ($problems.Count -gt 0) {
  $problems | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }
  exit 1
}

Write-Host "assets: $checked reference(s) checked, all present"
exit 0
