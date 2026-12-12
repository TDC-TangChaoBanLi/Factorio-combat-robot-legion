# Combat Robot Legion graphical visual test.
#
# Uses the standalone Factorio client (no Steam) to run a small scenario with
# graphics, create the port/commander panels, and take screenshots.
#
#   $env:FACTORIO_EXE = 'D:\...\Factorio_2.1.25\bin\x64\factorio.exe'
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-visual.ps1
#
# This is intentionally separate from tools\test-all.ps1: it needs a display
# and a full (non-headless) Factorio executable.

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
if (-not $exe -or -not (Test-Path $exe)) {
  throw "Factorio executable not found; set FACTORIO_EXE to a standalone 2.1 client"
}
Write-Host "using $exe"

New-Item -ItemType Directory -Force -Path $mods, $saves, $out | Out-Null

# Remove test mods that Factorio would auto-enable from the harness directory.
foreach ($name in @('zz_crot_test', 'zz_crot_perf', 'zz_crot_perf_noai', 'zz_crot_shot', 'zz_crot_command', 'zz_crot_speed')) {
  $path = Join-Path $mods $name
  if (Test-Path $path) { Remove-Item $path -Recurse -Force }
}

$mainDst = Join-Path $mods 'combat-robot-legion'
if (Test-Path $mainDst) { Remove-Item $mainDst -Recurse -Force }
robocopy $root $mainDst /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

$visualDst = Join-Path $mods 'zz_crot_visual'
if (Test-Path $visualDst) { Remove-Item $visualDst -Recurse -Force }
Copy-Item (Join-Path $root 'tests\visual\zz_crot_visual') $visualDst -Recurse

@"
{"mods":[{"name":"base","enabled":true},{"name":"combat-robot-legion","enabled":true},{"name":"zz_crot_visual","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$save = Join-Path $saves 'visual.zip'
if (Test-Path $save) { Remove-Item $save -Force }

$common = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods, '--disable-audio', '--no-log-rotation')

function Invoke-Factorio([string[]]$arguments, [string]$logName) {
  $log = Join-Path $harness $logName
  $p = Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory (Split-Path $exe) `
    -NoNewWindow -Wait -PassThru -RedirectStandardOutput $log
  return @{ code = $p.ExitCode; log = $log }
}

$create = Invoke-Factorio ($common + @('--create', $save)) 'visual-create.out'
if ($create.code -ne 0 -or -not (Test-Path $save)) {
  Get-Content $create.log -Tail 20
  throw "visual save creation failed (exit $($create.code))"
}

Remove-Item (Join-Path $harness 'write\script-output\visual-*.png') -Force -ErrorAction SilentlyContinue
$run = Invoke-Factorio ($common + @('--benchmark-graphics', $save, '--benchmark-ticks', '170')) 'visual-run.out'
if ($run.code -ne 0) {
  Get-Content $run.log -Tail 30
  throw "graphical run failed (exit $($run.code))"
}

$shots = @{
  'visual-port.png' = 'visual-port.png'
  'visual-commander.png' = 'visual-commander.png'
  'visual-patrol.png' = 'visual-patrol.png'
}
foreach ($source in $shots.Keys) {
  $src = Join-Path $harness "write\script-output\$source"
  if (-not (Test-Path $src)) { throw "missing screenshot: $src" }
  Copy-Item $src (Join-Path $out $shots[$source]) -Force
  Write-Host "screenshot: $(Join-Path $out $shots[$source])"
}

Write-Host "VISUAL OK" -ForegroundColor Green
exit 0
