# Combat Robot Legion integration test: a separate test mod drives the mod under test via
# its remote interface and asserts the real gameplay behaviour.
#
#   powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1
#
# It only enables base + combat-robot-legion + zz_crot_test.

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }
$modName = 'combat-robot-legion'
$logRoot = $harness

if (-not (Test-Path $exe)) { throw "Factorio not found: $exe" }

# 1) sync the mod under test
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) sync the test mod; remove other test mods left by the perf harness
$testDst = Join-Path $mods 'zz_crot_test'
if (Test-Path $testDst) { Remove-Item $testDst -Recurse -Force }
Remove-Item (Join-Path $mods 'zz_crot_perf') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_perf_noai') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_visual') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_command') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_speed') -Recurse -Force -ErrorAction SilentlyContinue
Copy-Item (Join-Path $root 'tests\integration\zz_crot_test') $testDst -Recurse

# 3) only base + mod under test + test mod
@"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true},{"name":"zz_crot_test","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$savePath = Join-Path $harness 'saves\integration.zip'
if (Test-Path $savePath) { Remove-Item $savePath -Force }

function New-FactorioProcess([string[]]$arguments, [string]$logName) {
  $logPath = Join-Path $logRoot $logName
  $p = Start-Process -FilePath $exe `
    -ArgumentList $arguments `
    -WorkingDirectory (Split-Path $exe) -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $logPath
  return @{ code = $p.ExitCode; log = $logPath }
}

$common = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods)

# 4) create the map; the test mod's on_init runs and asserts the prototypes
$create = New-FactorioProcess ($common + @('--create', $savePath, '--disable-audio', '--no-log-rotation')) 'it-create.out'
if ($create.code -ne 0) {
  # The local Factorio launcher occasionally returns 1 even when the game
  # finished normally; trust the log and the save file in that case.
  $hasError = Select-String -Path $create.log -Pattern 'Error' -Quiet
  if ($hasError -or -not (Test-Path $savePath)) {
    Select-String -Path $create.log -Pattern 'Error|CROT-TEST' | Select-Object -First 12 | ForEach-Object { $_.Line.Trim() }
    exit 1
  }
}

# 5) run 1200 ticks: attack mark/gather/switch/return, defend, move, ammo, port filters
$bench = New-FactorioProcess ($common + @('--benchmark', $savePath, '--benchmark-ticks', '1200', '--disable-audio', '--no-log-rotation')) 'it-bench.out'
Select-String -Path $bench.log -Pattern 'CROT-TEST|Error' | Select-Object -First 12 | ForEach-Object { $_.Line.Trim() }

$passed = Select-String -Path $bench.log -Pattern 'CROT-TEST PASS' -Quiet
if (-not $passed) {
  Write-Host "FAIL: no CROT-TEST PASS in benchmark log" -ForegroundColor Red
  exit 1
}

Write-Host "INTEGRATION OK" -ForegroundColor Green
exit 0
