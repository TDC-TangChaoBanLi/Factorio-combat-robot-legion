# Create the local Python venv (once) and regenerate every Combat Robot Legion icon / sprite.
#
#   powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
#
# The generated PNGs are committed; running this script is only needed when the
# art pipeline itself changes. Pillow is installed from the Tsinghua mirror first
# (fast in CN), then from the default index as a fallback.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$venv = Join-Path $root '.harness\tools\pyenv'
$python = Join-Path $venv 'Scripts\python.exe'

if (-not (Test-Path $python)) {
  Write-Host "creating venv: $venv"
  python -m venv $venv
  if ($LASTEXITCODE -ne 0) { throw "python -m venv failed: $venv" }
}

& $python -c "import PIL" *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host "installing Pillow in the venv ..."
  & $python -m pip install --disable-pip-version-check --timeout 20 --retries 1 `
    -i https://pypi.tuna.tsinghua.edu.cn/simple pillow==13.0.0
  if ($LASTEXITCODE -ne 0) {
    Write-Host "mirror install failed, retrying with the default index ..."
    & $python -m pip install --disable-pip-version-check pillow==13.0.0
    if ($LASTEXITCODE -ne 0) { throw "pip install pillow failed" }
  }
}

& $python (Join-Path $PSScriptRoot 'gen-art.py')
exit $LASTEXITCODE
