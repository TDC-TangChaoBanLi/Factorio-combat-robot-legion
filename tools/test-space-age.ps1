# Space Age 冒烟测试：启用官方 DLC 后重新跑 data 阶段 + on_init。
#
# 默认的 tools\test.ps1 只加载 base + 本模组（验证"无 DLC 也能跑"）；
# 本脚本验证另一侧：启用 space-age / quality / elevated-rails / recycler 时，
# 原型（surface_conditions、隐藏原版战斗机器人、科技前置）不会报错。
#
# 用法:
#   powershell -ExecutionPolicy Bypass -File tools\test-space-age.ps1 [-Save space-age.zip]
param(
  [string]$Save = 'space-age.zip'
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

# 1) 同步源码（排除测试产物与文档）
if (Test-Path $modDir) { Remove-Item $modDir -Recurse -Force }
robocopy $root $modDir /E /XD .git .harness docs tools /XF *.md /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy 失败: $LASTEXITCODE" }

# 2) 清掉集成测试 mod，避免被引擎自动启用；启用全部官方 DLC
Get-ChildItem $mods -Directory -Filter 'zz_crot_*' -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Item $_.FullName -Recurse -Force }
Remove-Item (Join-Path $mods 'mod-settings.dat') -Force -ErrorAction SilentlyContinue

@"
{"mods":[
  {"name":"base","enabled":true},
  {"name":"elevated-rails","enabled":true},
  {"name":"quality","enabled":true},
  {"name":"recycler","enabled":true},
  {"name":"space-age","enabled":true},
  {"name":"$modName","enabled":true}
]}
"@ | Set-Content (Join-Path $mods 'mod-list.json') -Encoding ASCII

# 3) 生成一次性存档：data 阶段或 on_init 报错都会以非 0 退出
$savePath = Join-Path $harness "saves\$Save"
if (Test-Path $savePath) { Remove-Item $savePath -Force }
$out = Join-Path $harness 'space-age.out'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$p = Start-Process -FilePath $exe `
  -ArgumentList @('-c', (Join-Path $harness 'config.ini'), '--mod-directory', $mods,
                  '--create', $savePath, '--disable-audio', '--no-log-rotation') `
  -WorkingDirectory (Split-Path $exe) -NoNewWindow -Wait -PassThru `
  -RedirectStandardOutput $out
$sw.Stop()

Write-Host ("space-age exit={0}  {1:N1}s  log={2}" -f $p.ExitCode, $sw.Elapsed.TotalSeconds, $out)

if ($p.ExitCode -ne 0) {
  Select-String -Path $out -Pattern 'Error' | Select-Object -First 20 | ForEach-Object { $_.Line.Trim() }
  exit $p.ExitCode
}

Select-String -Path $out -Pattern 'Warning.*combat-robot-legion' | Select-Object -First 20 |
  ForEach-Object { $_.Line.Trim() }
Write-Host "OK (space-age)" -ForegroundColor Green
exit 0
