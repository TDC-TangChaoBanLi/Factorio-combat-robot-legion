# 1000-drone performance harness (optional; not part of tools/test-all.ps1)
#
#   powershell -ExecutionPolicy Bypass -File tools\test-perf.ps1
#
# It creates two saves with the same 1000-drone scenario:
#   perf-on.zip   AI enabled
#   perf-off.zip  AI disabled (remote call in on_init)
# and benchmarks both for 600 ticks. The delta of the reported average tick
# time is the mod AI cost in this scenario.

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }
$modName = 'combat-robot-legion'
$perfName = 'zz_crot_perf'
$noAiName = 'zz_crot_perf_noai'
$ticks = 600

if (-not (Test-Path $exe)) { throw "Factorio not found: $exe" }

# 1) sync the mod under test
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) sync the perf mod
$perfDst = Join-Path $mods $perfName
if (Test-Path $perfDst) { Remove-Item $perfDst -Recurse -Force }
Copy-Item (Join-Path $root "tests\perf\$perfName") $perfDst -Recurse

# 3) the no-AI variant is created after the AI-on save, because New-PerfSave
#    removes every other zz_crot_* mod directory before creating its save.
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Write-ModList([string]$perfMod) {
  @"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true},{"name":"$perfMod","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
}

function Remove-OtherTestMods([string]$keep) {
  foreach ($name in @('zz_crot_test', 'zz_crot_perf', 'zz_crot_perf_noai', 'zz_crot_visual', 'zz_crot_command', 'zz_crot_speed')) {
    if ($name -ne $keep) {
      Remove-Item (Join-Path $mods $name) -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

function Invoke-Factorio($extraArgs, $logName) {
  $out = Join-Path $harness $logName
  $all = @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods) + $extraArgs
  $argString = $all -join ' '
  Write-Host "run: $argString"

  $p = Start-Process -FilePath $exe -ArgumentList $argString `
    -WorkingDirectory (Split-Path $exe) -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $out
  return @{ code = $p.ExitCode; out = $out }
}

function New-PerfSave([string]$perfMod, [string]$saveName, [string]$logName) {
  Remove-OtherTestMods $perfMod
  Write-ModList $perfMod
  Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

  $savePath = Join-Path $harness "saves\$saveName"
  if (Test-Path $savePath) { Remove-Item $savePath -Force }

  $create = Invoke-Factorio -extraArgs @('--create', $savePath, '--disable-audio', '--no-log-rotation') -logName $logName
  if ($create.code -ne 0) {
    Select-String -Path $create.out -Pattern 'Error|PERF' | Select-Object -First 20 | ForEach-Object { Write-Host $_.Line.Trim() }
    throw "save creation failed: $saveName (exit $($create.code))"
  }
  Select-String -Path $create.out -Pattern 'PERF' | Select-Object -First 10 | ForEach-Object { Write-Host $_.Line.Trim() }
  return $savePath
}

function Measure-Avg([string]$savePath, [string]$logName) {
  $bench = Invoke-Factorio -extraArgs @('--benchmark', $savePath, '--benchmark-ticks', "$ticks", '--disable-audio', '--no-log-rotation') -logName $logName
  Select-String -Path $bench.out -Pattern 'PERF|avg:|Error' | Select-Object -Last 12 | ForEach-Object { Write-Host $_.Line.Trim() }
  $line = Select-String -Path $bench.out -Pattern 'avg: ([0-9.]+) ms' | Select-Object -Last 1
  if (-not $line) { throw "could not parse benchmark average from $logName" }
  $match = [regex]::Match($line.Line, 'avg: ([0-9.]+) ms')
  return [double]$match.Groups[1].Value
}

$onSave = New-PerfSave $perfName 'perf-on.zip' 'perf-on-create.out'
$onAvg = Measure-Avg $onSave 'perf-on-bench.out'

# 4) build the no-AI variant now (the AI-on phase removes other zz_crot_* dirs)
$noAiDst = Join-Path $mods $noAiName
if (Test-Path $noAiDst) { Remove-Item $noAiDst -Recurse -Force }
Copy-Item $perfDst $noAiDst -Recurse

$infoPath = Join-Path $noAiDst 'info.json'
$info = [IO.File]::ReadAllText($infoPath)
$info = $info.Replace('"name": "zz_crot_perf"', '"name": "zz_crot_perf_noai"')
[IO.File]::WriteAllText($infoPath, $info, $utf8)

$controlPath = Join-Path $noAiDst 'control.lua'
$control = [IO.File]::ReadAllText($controlPath)
$control = $control.Replace('local AI_DISABLED = false', 'local AI_DISABLED = true')
[IO.File]::WriteAllText($controlPath, $control, $utf8)

$offSave = New-PerfSave $noAiName 'perf-off.zip' 'perf-off-create.out'
$offAvg = Measure-Avg $offSave 'perf-off-bench.out'

$delta = $onAvg - $offAvg
Write-Host ("perf: ai-on avg={0:N3} ms  ai-off avg={1:N3} ms  delta={2:N3} ms/tick  ticks={3}" -f $onAvg, $offAvg, $delta, $ticks)
exit 0
