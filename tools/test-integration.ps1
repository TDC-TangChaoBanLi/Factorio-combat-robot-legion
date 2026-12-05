# 集成测试：用独立的测试 mod 通过 remote interface 驱动被测模组，真正断言行为。
# 用法: powershell -ExecutionPolicy Bypass -File tools\test-integration.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$exe = 'e:\games\steam\steamapps\common\Factorio\bin\x64\factorio.exe'
$modName = 'combat-robot-overhaul-tdc'

if (-not (Test-Path $exe)) { throw "找不到 Factorio: $exe" }

# 1) 同步被测模组
$modDir = Join-Path $mods $modName
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools tests /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

# 2) 同步测试 mod
$testDst = Join-Path $mods 'zz_crot_test'
if (Test-Path $testDst) { Remove-Item $testDst -Recurse -Force }
Copy-Item (Join-Path $root 'tests\integration\zz_crot_test') $testDst -Recurse

# 3) 只启用 base + 被测模组 + 测试 mod
@"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true},{"name":"zz_crot_test","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

$savePath = Join-Path $harness 'saves\integration.zip'
if (Test-Path $savePath) { Remove-Item $savePath -Force }

function Invoke-Factorio($extraArgs, $logName) {
  $out = Join-Path $harness $logName
  $p = Start-Process -FilePath $exe `
    -ArgumentList (@('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods) + $extraArgs) `
    -WorkingDirectory (Split-Path $exe) -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $out
  return @{ code = $p.ExitCode; out = $out }
}

# 4) 建图（会执行测试 mod 的 on_init 断言）
$create = Invoke-Factorio @('--create', $savePath, '--disable-audio', '--no-log-rotation') 'it-create.out'
if ($create.code -ne 0) {
  Select-String -Path $create.out -Pattern 'Error|CROT-TEST' | Select-Object -First 12 | ForEach-Object { $_.Line.Trim() }
  exit 1
}

# 5) 跑 900 tick（tick 100/130 附近验证攻击集结，tick 300 验证港口/数量池，随后验证目标掉血）
$bench = Invoke-Factorio @('--benchmark', $savePath, '--benchmark-ticks', '1200', '--disable-audio', '--no-log-rotation') 'it-bench.out'
Select-String -Path $bench.out -Pattern 'CROT-TEST|Error' | Select-Object -First 12 | ForEach-Object { $_.Line.Trim() }
if ($bench.code -ne 0) { exit 1 }

if (-not (Select-String -Path $bench.out -Pattern 'CROT-TEST PASS' -Quiet)) {
  Write-Host "FAIL: 未看到 CROT-TEST PASS" -ForegroundColor Red
  exit 1
}

Write-Host "INTEGRATION OK" -ForegroundColor Green
exit 0
