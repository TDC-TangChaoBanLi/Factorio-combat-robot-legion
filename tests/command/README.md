# Combat Robot Legion commander / movement test

`zz_crot_command` drives the commander panel and movement modes through the
mod's test remotes, then checks the resulting drone state.

It runs with the **standalone graphical client** because the commander panel
needs a real `LuaPlayer`.  The client loads with a player but no character, so
the test switches the controller to `god` and calls `player.create_character()`
before the follow scenario.  The scenario is deterministic and finishes in
1100 ticks (~15 seconds after the client loads).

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
- click **Follow** → mode changes; three drones owned by the real player spawn
  ~18 tiles away and must come within 12 tiles (engine `follow_target` stays set),
  catch up after the character moves 20 tiles; entering the remote/map controller
  and panning the camera 350 tiles away must keep all of them in follow mode near
  their physical character; after returning to the character controller, jumping
  the character beyond the 200-tile break distance still falls back to **defend**;
- click empty ground → **Move** mode;
- independent defend drone: acquires a turret, stays in the 4–25 tile band,
  completes a stateful orbit leg before choosing the next one, keeps direction for
  the 15-second hold window, and returns to anchor;
- recall radius filtering + capsule delivery; holding the vanilla `spidertron-remote`
  while a foreign selection is seeded is stripped by the every-tick guard; dispatching
  the remote-use event restores the AI's previous destination for a foreign remote,
  while the same dispatcher still applies commands from the mod's own commander;

The test logs `[CROT-COMMAND]` lines and finishes with
`[CROT-COMMAND] CROT-COMMAND PASS`.
