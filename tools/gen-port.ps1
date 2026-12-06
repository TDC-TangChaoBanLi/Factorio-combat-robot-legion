# Generate the drone-port sprites with bpy (Blender as a Python module).
#
#   powershell -ExecutionPolicy Bypass -File tools\gen-port.ps1
#
# The first run provisions a Python 3.11 venv under .harness and installs
# bpy==4.5.17 + Pillow.  The venv is git-ignored; only the final PNGs and the
# generated-manifest entries are committed.

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$harness = Join-Path $root '.harness'
$pyenv = Join-Path $harness 'tools\pyenv'
$pyenvPython = Join-Path $pyenv 'Scripts\python.exe'
$uv = Join-Path $pyenv 'Scripts\uv.exe'
$bpyVenv = Join-Path $harness 'tools\pyenv-bpy'
$bpyPython = Join-Path $bpyVenv 'Scripts\python.exe'
$pythonInstall = Join-Path $harness 'tools\uv-python'
$cache = Join-Path $harness 'tools\uv-cache'
$tmp = Join-Path $harness 'tmp'

$env:UV_CACHE_DIR = $cache
$env:UV_PYTHON_INSTALL_DIR = $pythonInstall
$env:UV_HTTP_TIMEOUT = '300'
$env:TEMP = $tmp
$env:TMP = $tmp
$env:TMPDIR = $tmp
New-Item -ItemType Directory -Force -Path $cache, $pythonInstall, $tmp | Out-Null

if (-not (Test-Path $pyenvPython)) { throw "missing python venv: $pyenvPython (run tools\gen-art.ps1 first)" }

if (-not (Test-Path $uv)) {
  Write-Host "installing uv into the art venv ..."
  & $pyenvPython -m pip install --disable-pip-version-check -i https://pypi.tuna.tsinghua.edu.cn/simple uv
  if ($LASTEXITCODE -ne 0) { & $pyenvPython -m pip install --disable-pip-version-check uv }
  if ($LASTEXITCODE -ne 0) { throw "pip install uv failed" }
}

if (-not (Test-Path $bpyPython)) {
  $py311 = Get-ChildItem $pythonInstall -Directory -Filter 'cpython-3.11*' -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if (-not $py311) {
    Write-Host "installing managed Python 3.11 ..."
    & $uv python install 3.11
  }
  $py311 = Get-ChildItem $pythonInstall -Directory -Filter 'cpython-3.11*' -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if (-not $py311) { throw "Python 3.11 is unavailable; cannot install bpy" }

  $py311Exe = Join-Path $py311.FullName 'python.exe'
  Write-Host "creating bpy venv: $bpyVenv"
  if (Test-Path $bpyVenv) { Remove-Item $bpyVenv -Recurse -Force }
  & $uv venv $bpyVenv --python $py311Exe
  if ($LASTEXITCODE -ne 0) { throw "uv venv failed: $LASTEXITCODE" }
}

& $bpyPython -c "import bpy, PIL" *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host "installing bpy + Pillow into the bpy venv ..."
  & $uv pip install --python $bpyPython -i https://pypi.tuna.tsinghua.edu.cn/simple bpy==4.5.17 pillow==13.0.0
  if ($LASTEXITCODE -ne 0) {
    Write-Host "mirror failed, retrying with the default index ..."
    & $uv pip install --python $bpyPython bpy==4.5.17 pillow==13.0.0
    if ($LASTEXITCODE -ne 0) { throw "pip install bpy failed" }
  }
}

& $bpyPython (Join-Path $PSScriptRoot 'gen-port.py')
exit $LASTEXITCODE
