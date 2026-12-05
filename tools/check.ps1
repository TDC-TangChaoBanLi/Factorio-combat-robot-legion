# 0.2 秒语法预筛（LuaJIT）
# 用法: pwsh -File tools/check.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

$luajit = Get-ChildItem (Join-Path $root '.harness\tools') -Recurse -Filter 'luajit.exe' -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $luajit) {
  Write-Host "luajit.exe 未找到（.harness\tools 下）。跳过语法预筛，直接跑 Factorio 测试即可。" -ForegroundColor Yellow
  exit 0
}

& $luajit.FullName (Join-Path $PSScriptRoot 'luacheck.lua') $root
exit $LASTEXITCODE
