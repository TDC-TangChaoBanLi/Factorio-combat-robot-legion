# Run every test layer in order; fail fast.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$layers = @(
  @{ name = 'syntax';      file = 'tools\check.ps1' },
  @{ name = 'assets';      file = 'tools\check-assets.ps1' },
  @{ name = 'unit';        file = 'tools\unittest.ps1' },
  @{ name = 'smoke';       file = 'tools\test.ps1' },
  @{ name = 'speed';       file = 'tools\test-speed.ps1' },
  @{ name = 'stuck';       file = 'tools\test-stuck.ps1' },
  @{ name = 'combat';      file = 'tools\test-combat.ps1' },
  @{ name = 'integration'; file = 'tools\test-integration.ps1' },
  @{ name = 'space-age';   file = 'tools\test-space-age.ps1' }
)

foreach ($layer in $layers) {
  Write-Host "=== $($layer.name) ==="
  $path = Join-Path $root $layer.file
  $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $path) -NoNewWindow -Wait -PassThru
  if ($p.ExitCode -ne 0) {
    Write-Host "FAILED at layer: $($layer.name) (exit $($p.ExitCode))" -ForegroundColor Red
    exit 1
  }
}

Write-Host "ALL TEST LAYERS PASSED" -ForegroundColor Green
exit 0