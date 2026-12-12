# Combat Robot Legion commander / movement test.
#
# Drives the commander through defend/attack/patrol/follow/move, then checks
# follow break and move arrival.  Uses the standalone Factorio client.
#
#   $env:FACTORIO_EXE = 'D:\...\Factorio_2.1.25\bin\x64\factorio.exe'
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-command.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$exe = $env:FACTORIO_EXE
if (-not $exe) {
  $candidates = @(
    'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe'
  )
  $exe = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $exe -or -not (Test-Path $exe)) { throw "Factorio executable not found; set FACTORIO_EXE" }
if (-not (Test-Path $mods)) { throw "missing $mods; run tools\test.ps1 once first" }

# Sync the mod under test.
$mainDst = Join-Path $mods 'combat-robot-legion'
if (Test-Path $mainDst) { Remove-Item $mainDst -Recurse -Force }
robocopy $root $mainDst /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# Sync the command test mod and remove other test mods.
foreach ($name in @('zz_crot_test', 'zz_crot_perf', 'zz_crot_perf_noai', 'zz_crot_visual', 'zz_crot_command', 'zz_crot_speed')) {
  $path = Join-Path $mods $name
  if (Test-Path $path) { Remove-Item $path -Recurse -Force }
}
Copy-Item (Join-Path $root 'tests\command\zz_crot_command') (Join-Path $mods 'zz_crot_command') -Recurse

@"
{"mods":[{"name":"base","enabled":true},{"name":"combat-robot-legion","enabled":true},{"name":"zz_crot_command","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$save = Join-Path $harness 'saves\command.zip'
if (Test-Path $save) { Remove-Item $save -Force }

$common = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods, '--disable-audio', '--no-log-rotation')

function Invoke-Factorio([string[]]$arguments, [string]$logName) {
  $log = Join-Path $harness $logName
  $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory (Split-Path $exe) `
    -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log
  return @{ code = $p.ExitCode; log = $log }
}

$create = Invoke-Factorio ($common + @('--create', $save)) 'command-create.out'
if ($create.code -ne 0 -or -not (Test-Path $save)) {
  Get-Content $create.log -Tail 20
  throw "command save creation failed"
}

$run = Invoke-Factorio ($common + @('--benchmark-graphics', $save, '--benchmark-ticks', '700')) 'command-run.out'
Select-String -Path $run.log -Pattern 'CROT-COMMAND' | Select-Object -First 30 | ForEach-Object { $_.Line.Trim() }

$passed = Select-String -Path $run.log -Pattern 'CROT-COMMAND PASS' -Quiet
if (-not $passed) {
  Get-Content $run.log -Tail 30
  Write-Host "COMMAND TEST FAILED" -ForegroundColor Red
  exit 1
}

Write-Host "COMMAND OK" -ForegroundColor Green
exit 0
