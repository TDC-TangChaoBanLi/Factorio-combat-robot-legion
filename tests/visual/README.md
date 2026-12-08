# Combat Robot Legion visual tests

These tests run the **standalone** Factorio client (no Steam) with graphics and a
small scenario mod.  They complement the headless integration tests: they catch
sprite/GUI construction errors and produce screenshots for inspection.

## Setup

Set `FACTORIO_EXE` to a standalone Factorio 2.1 executable:

```powershell
$env:FACTORIO_EXE = 'D:\lihao\Downloads\factorio-space-age_win_2.1.25\Factorio_2.1.25\bin\x64\factorio.exe'
```

Then run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-visual.ps1
```

The script:

1. syncs the mod under test and `tests/visual/zz_crot_visual` into `.harness/mods`;
2. creates `.harness/saves/visual.zip` headless;
3. runs `--benchmark-graphics --benchmark-ticks 150` (graphical, no Steam);
4. copies `visual-port.png` / `visual-commander.png` to `.harness/art-preview/`.

`game.take_screenshot{showgui=true}` on a benchmark player does not render the
scripted GUI overlay, but the scenario still executes `DronePort.render` and
`Commander.open`; Lua/GUI errors fail the run.  Use a normal graphical client
if you need the actual panel pixels.

## What it exercises

- 2×2 port, roboport, five drones, port GUI construction;
- commander state + panel construction with five selected drones;
- `game.take_screenshot` at ticks 60 and 120;
- graphics rendering of our spider-vehicles (catches the old NaN leg crash).
