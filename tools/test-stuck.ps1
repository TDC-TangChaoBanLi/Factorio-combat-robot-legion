# Combat Robot Legion stuck-drone regression test.
#
# Piles 80 defenders on one defend anchor, then orders a move. Every drone must
# escape (the unstick self-heal temporarily strips the hidden speed sticker) and
# must own exactly one model speed sticker again afterwards.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-stuck.ps1

param(
  [int]$Ticks = 1800,
  [string]$Save = 'stuck.zip'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$modName = 'combat-robot-legion'
$testMod = 'zz_crot_stuck'
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }

if (-not (Test-Path $exe)) { throw "Factorio not found: $exe" }
if (-not (Test-Path $mods)) { throw "missing $mods; run tools\test.ps1 once first" }
if ($Ticks -lt 1620) { throw "-Ticks must be >= 1620 (move at 900 + 720 check ticks)" }

# 1) sync the mod under test
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) sync the test mod and drop every other zz_crot_* mod (engine auto-enables them)
Get-ChildItem $mods -Directory -Filter 'zz_crot_*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force }
Copy-Item (Join-Path $root "tests\stuck\$testMod") (Join-Path $mods $testMod) -Recurse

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

$create = Invoke-Factorio ($common + @('--create', $savePath)) 'stuck-create.out'
if ($create.code -ne 0 -and -not (Test-Path $savePath)) {
  Get-Content $create.log -Tail 20
  throw "stuck save creation failed"
}
Select-String -Path $create.log -Pattern '\[CROT-STUCK\]|Error' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }

$run = Invoke-Factorio ($common + @('--benchmark', $savePath, '--benchmark-ticks', "$Ticks")) 'stuck-run.out'
Select-String -Path $run.log -Pattern '\[CROT-STUCK\]|Error|CROT-STUCK FAIL' | Select-Object -First 40 | ForEach-Object { $_.Line.Trim() }

$passed = Select-String -Path $run.log -Pattern '\[CROT-STUCK\] CROT-STUCK PASS' -Quiet
if (-not $passed) {
  Get-Content $run.log -Tail 30
  Write-Host "STUCK TEST FAILED" -ForegroundColor Red
  exit 1
}

Write-Host "STUCK OK" -ForegroundColor Green
exit 0
