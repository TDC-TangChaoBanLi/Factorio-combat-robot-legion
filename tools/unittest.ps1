# 纯数学单元测试（LuaJIT，<0.2 秒）
# 用法: powershell -ExecutionPolicy Bypass -File tools\unittest.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

$luajit = Get-ChildItem (Join-Path $root '.harness\tools') -Recurse -Filter 'luajit.exe' -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $luajit) {
  Write-Host "luajit.exe 未找到（.harness\tools 下）。单元测试需要 LuaJIT。" -ForegroundColor Yellow
  exit 0
}

Push-Location $root
try {
  & $luajit.FullName (Join-Path $root 'tests\unit\run.lua') $root
  $code = $LASTEXITCODE
} finally {
  Pop-Location
}
exit $code
