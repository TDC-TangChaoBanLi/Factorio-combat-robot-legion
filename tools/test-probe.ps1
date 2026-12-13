# Combat Robot Legion probe: diagnostics for target selection / map rendering.
#
# Runs a scripted scenario with RampantFixed enabled, prints [CROT-PROBE] lines
# and takes screenshots.  Not part of tools\test-all.ps1: it is a debugging aid.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-probe.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$saves = Join-Path $harness 'saves'
$out = Join-Path $harness 'art-preview'

$exe = $env:FACTORIO_EXE
if (-not $exe) {
  $candidates = @(
    'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe'
  )
  $exe = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $exe -or -not (Test-Path $exe)) { throw "Factorio executable not found; set FACTORIO_EXE" }

New-Item -ItemType Directory -Force -Path $mods, $saves, $out | Out-Null

# Remove test mods that Factorio would auto-enable from the harness directory.
Get-ChildItem $mods -Directory -Filter 'zz_crot_*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force }

$mainDst = Join-Path $mods 'combat-robot-legion'
if (Test-Path $mainDst) { Remove-Item $mainDst -Recurse -Force }
robocopy $root $mainDst /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

$probeDst = Join-Path $mods 'zz_crot_probe'
if (Test-Path $probeDst) { Remove-Item $probeDst -Recurse -Force }
Copy-Item (Join-Path $root 'tests\probe\zz_crot_probe') $probeDst -Recurse

# RampantFixed is optional: taken from the local Factorio mods folder (zip load is fine).
# Without it the probe only covers vanilla fire / vanilla units.
$rampantZip = Join-Path $env:APPDATA 'Factorio\mods\RampantFixed_2.03.08.zip'
$rampantEntry = ''
if (Test-Path $rampantZip) {
  Copy-Item $rampantZip (Join-Path $mods 'RampantFixed_2.03.08.zip') -Force
  $rampantEntry = ',{"name":"RampantFixed","enabled":true}'
} else {
  Write-Host "RampantFixed zip not found; running the probe with vanilla fire only" -ForegroundColor Yellow
}

# WaterTurret is optional too: it spawns combat-robot "fire dummies" at every fire,
# which are valid targets for the drones' engine guns (the "attacking acid" report).
$waterZip = Join-Path $env:APPDATA 'Factorio\mods\WaterTurret-revived_2.0.15.zip'
$waterEntry = ''
if (Test-Path $waterZip) {
  Copy-Item $waterZip (Join-Path $mods 'WaterTurret-revived_2.0.15.zip') -Force
  $waterEntry = ',{"name":"WaterTurret-revived","enabled":true}'
} else {
  Write-Host "WaterTurret zip not found; fire dummies will not be created" -ForegroundColor Yellow
}

@"
{"mods":[{"name":"base","enabled":true},{"name":"combat-robot-legion","enabled":true}$rampantEntry$waterEntry,{"name":"zz_crot_probe","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$save = Join-Path $saves 'probe.zip'
if (Test-Path $save) { Remove-Item $save -Force }

$common = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods, '--disable-audio', '--no-log-rotation')

function Invoke-Factorio([string[]]$arguments, [string]$logName) {
  $log = Join-Path $harness $logName
  $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory (Split-Path $exe) `
    -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log
  return @{ code = $p.ExitCode; log = $log }
}

$create = Invoke-Factorio ($common + @('--create', $save)) 'probe-create.out'
if ($create.code -ne 0 -or -not (Test-Path $save)) {
  Get-Content $create.log -Tail 40
  throw "probe save creation failed (exit $($create.code))"
}
Get-Content $create.log | Select-String -Pattern 'CROT-PROBE' | ForEach-Object { $_.Line.Trim() }

Remove-Item (Join-Path $harness 'write\script-output\probe-*.png') -Force -ErrorAction SilentlyContinue
$run = Invoke-Factorio ($common + @('--benchmark-graphics', $save, '--benchmark-ticks', '360')) 'probe-run.out'
if ($run.code -ne 0) {
  Get-Content $run.log -Tail 40
  throw "probe run failed (exit $($run.code))"
}

Get-Content $run.log | Select-String -Pattern 'CROT-PROBE' | ForEach-Object { $_.Line.Trim() }

foreach ($shot in (Get-ChildItem (Join-Path $harness 'write\script-output') -Filter 'probe-*.png' -ErrorAction SilentlyContinue)) {
  Copy-Item $shot.FullName (Join-Path $out $shot.Name) -Force
  Write-Host "screenshot: $(Join-Path $out $shot.Name)"
}

if (Select-String -Path $run.log -Pattern 'Error while running' -Quiet) {
  throw "probe run reported a Lua error; see $($run.log)"
}

Write-Host "PROBE OK" -ForegroundColor Green
exit 0
