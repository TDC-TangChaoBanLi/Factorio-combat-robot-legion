# Combat Robot Legion commander / movement test

`zz_crot_command` drives the commander panel and movement modes through the
mod's test remotes, then checks the resulting drone state.

It runs with the **standalone graphical client** because the commander panel
needs a real `LuaPlayer`.  The scenario is deterministic and finishes in 500
ticks (~8 seconds after the client loads).

Run:

```powershell
$env:FACTORIO_EXE = 'D:\...\Factorio_2.1.25\bin\x64\factorio.exe'
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-command.ps1
```

Covered:

- open commander panel, default follow mode, selected/mode counts;
- click **Defend** → every drone anchors at its current position, panel closes;
- click **Attack** → pending point, `commander_point` marks the turret, sortie exists;
- click **Patrol** → two waypoints, start, drone moves;
- click **Follow** → mode changes (approach/break needs a real character and is
  covered by the in-game checklist);
- click empty ground → **Move** mode;
- independent defend drone: acquires a turret, stays in the 4–25 tile band,
  changes destination while fighting (orbit/strafe), returns to anchor.

The test logs `[CROT-COMMAND]` lines and finishes with
`[CROT-COMMAND] CROT-COMMAND PASS`.
