# Combat Robot Legion movement-speed measurement.
#
# Spawns one drone per model (plus a vanilla spidertron reference), disables the
# mod AI, sends them on a long straight cruise and samples LuaEntity.speed every
# tick for $Ticks ticks. Prints [CROT-SPEED] lines and fails unless PASS.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-speed.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-speed.ps1 -Baseline
#
# -Baseline prints the measured numbers only (no PASS requirement); use it on a
# build where all models still share one spider-leg to record the current maximum.

param(
  [switch]$Baseline,
  [int]$Ticks = 900,
  [string]$Save = 'speed.zip'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$modName = 'combat-robot-legion'
$speedMod = 'zz_crot_speed'
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }

if (-not (Test-Path $exe)) { throw "Factorio not found: $exe" }
if (-not (Test-Path $mods)) { throw "missing $mods; run tools\test.ps1 once first" }
if ($Ticks -lt 860) { throw "-Ticks must be >= 860 (the scene reports at tick 840; --benchmark-ticks N runs ticks 0..N-1)" }

# 1) sync the mod under test
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) sync the speed test mod and drop every other zz_crot_* mod (engine auto-enables them)
Get-ChildItem $mods -Directory -Filter 'zz_crot_*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force }
Copy-Item (Join-Path $root "tests\speed\$speedMod") (Join-Path $mods $speedMod) -Recurse

@"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true},{"name":"$speedMod","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$savePath = Join-Path $harness "saves\$Save"
if (Test-Path $savePath) { Remove-Item $savePath -Force }

$common = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods, '--disable-audio', '--no-log-rotation')

function Invoke-Factorio([string[]]$arguments, [string]$logName) {
  $log = Join-Path $harness $logName
  $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory (Split-Path $exe) `
    -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log
  return @{ code = $p.ExitCode; log = $log }
}

$create = Invoke-Factorio ($common + @('--create', $savePath)) 'speed-create.out'
if ($create.code -ne 0 -and -not (Test-Path $savePath)) {
  Get-Content $create.log -Tail 20
  throw "speed save creation failed"
}
Select-String -Path $create.log -Pattern '\[CROT-SPEED\]|Error' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }

$run = Invoke-Factorio ($common + @('--benchmark', $savePath, '--benchmark-ticks', "$Ticks")) 'speed-run.out'
Select-String -Path $run.log -Pattern '\[CROT-SPEED\]|Error' | Select-Object -First 40 | ForEach-Object { $_.Line.Trim() }

if ($Baseline) {
  Write-Host "BASELINE measured (no PASS requirement; numbers above are the current maximum speed)" -ForegroundColor Yellow
  exit 0
}

$passed = Select-String -Path $run.log -Pattern '\[CROT-SPEED\] PASS' -Quiet
if (-not $passed) {
  Get-Content $run.log -Tail 30
  Write-Host "SPEED TEST FAILED" -ForegroundColor Red
  exit 1
}

Write-Host "SPEED OK" -ForegroundColor Green
exit 0
