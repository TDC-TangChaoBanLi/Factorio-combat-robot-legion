# 用 Factorio 本体做权威验证：同步 mod -> 生成一次性存档 -> data/on_init 阶段报错即失败
#
# 用法:
#   pwsh -File tools/test.ps1                  # 生成 stage.zip
#   pwsh -File tools/test.ps1 -Save debug.zip  # 自定义存档名
#
# 退出码 0 = 加载成功；非 0 = 有错误（错误摘要会打印出来）
param(
  [string]$Save = 'stage.zip'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$mods = Join-Path $harness 'mods'
$modName = 'combat-robot-legion'
$modDir = Join-Path $mods $modName
$exe = $env:FACTORIO_EXE
if (-not $exe) { $exe = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe' }

if (-not (Test-Path $exe)) { throw "找不到 Factorio: $exe" }

# 1) 把工作区源码同步成 harness 里的一个 mod 副本（排除测试产物与文档）
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy 失败: $LASTEXITCODE" }

# 2) 清掉上一轮集成测试留下的测试 mod（留在 mods 目录里会被引擎自动启用），
#    然后只启用 base + 本 mod，绝不继承用户真实存档的 mod 列表
# 删除旧的 mod-settings.dat：否则第一次运行时的默认值会被记住，覆盖后续改过的默认值
Remove-Item (Join-Path $mods 'zz_crot_test') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_perf') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_perf_noai') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_visual') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_command') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'zz_crot_speed') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

@"
{"mods":[{"name":"base","enabled":true},{"name":"$modName","enabled":true}]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII

# 3) 生成一次性存档
$savePath = Join-Path $harness "saves\$Save"
if (Test-Path $savePath) { Remove-Item $savePath -Force }
$out = Join-Path $harness 'last-run.out'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$p = Start-Process -FilePath $exe `
  -ArgumentList @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods,
                  '--create', $savePath, '--disable-audio', '--no-log-rotation') `
  -WorkingDirectory (Split-Path $exe) -NoNewWindow -Wait -PassThru `
  -RedirectStandardOutput $out
$sw.Stop()

Write-Host ("exit={0}  {1:N1}s  log={2}" -f $p.ExitCode, $sw.Elapsed.TotalSeconds, $out)

if ($p.ExitCode -ne 0) {
  Select-String -Path $out -Pattern 'Error' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }
  exit $p.ExitCode
}

# 4) 成功时也把 mod 自己 log 出来的警告列出来，避免"能跑但不对"
Select-String -Path $out -Pattern 'Warning.*combat-robot-legion' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }
Write-Host "OK" -ForegroundColor Green
exit 0
