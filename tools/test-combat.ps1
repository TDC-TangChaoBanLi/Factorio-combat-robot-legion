# Combat Robot Legion combat-spacing regression (headless benchmark).
#
# Runs solo orbit, six-turret cluster, edge-of-zone and fly-over-walls scenes.
# It is deterministic, headless, and reports [CROT-COMBAT] metrics.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-combat.ps1

param(
  [int]$Ticks = 3050,
  [string]$Save = 'combat.zip'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$modName = 'combat-robot-legion'
$testMod = 'zz_crot_combat'
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }

if (-not (Test-Path $exe)) { throw "Factorio not found: $exe" }
if (-not (Test-Path $mods)) { throw "missing $mods; run tools\test.ps1 once first" }
if ($Ticks -lt 3020) { throw "-Ticks must be >= 3020 (report tick is 3000; --benchmark-ticks N runs ticks 0..N-1)" }

# 1) sync the mod under test
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) sync the combat test mod and drop every other zz_crot_* mod
Get-ChildItem $mods -Directory -Filter 'zz_crot_*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force }
Copy-Item (Join-Path $root "tests\combat\$testMod") (Join-Path $mods $testMod) -Recurse

@"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true},{"name":"$testMod","enabled":true}]}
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

$create = Invoke-Factorio ($common + @('--create', $savePath)) 'combat-create.out'
if ($create.code -ne 0 -or -not (Test-Path $savePath)) {
  Get-Content $create.log -Tail 30
  throw "combat save creation failed"
}
Select-String -Path $create.log -Pattern '\[CROT-COMBAT\]|Error' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }

$run = Invoke-Factorio ($common + @('--benchmark', $savePath, '--benchmark-ticks', "$Ticks")) 'combat-run.out'
Select-String -Path $run.log -Pattern '\[CROT-COMBAT\]|Error' | Select-Object -First 80 | ForEach-Object { $_.Line.Trim() }

$passed = Select-String -Path $run.log -Pattern '\[CROT-COMBAT\] CROT-COMBAT PASS' -Quiet
if (-not $passed) {
  Get-Content $run.log -Tail 40
  Write-Host 'COMBAT TEST FAILED' -ForegroundColor Red
  exit 1
}

Write-Host 'COMBAT OK' -ForegroundColor Green
exit 0
