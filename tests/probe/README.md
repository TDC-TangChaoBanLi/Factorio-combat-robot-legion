# Combat Robot Legion probe

A scripted diagnostic scenario, not a pass/fail test layer.  It exists to answer
"what does the game actually do here?" questions about target selection, damage
events and low-zoom rendering, and it prints everything as `[CROT-PROBE]` lines.

## Setup

Set `FACTORIO_EXE` (same as the other graphical tests).  `Rampant, fixed` is
optional: if `%APPDATA%\Factorio\mods\RampantFixed_2.03.08.zip` exists it is
enabled, otherwise the probe only covers vanilla entities.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-probe.ps1
```

The script:

1. syncs the mod under test and `tests/probe/zz_crot_probe` into `.harness/mods`;
2. creates `.harness/saves/probe.zip` headless (the scenario is built in `on_init`);
3. runs `--benchmark-graphics --benchmark-ticks 360`;
4. prints the probe log and copies `probe-*.png` to `.harness/art-preview/`.

## Scenes

| Scene | What it shows |
|---|---|
| A | one drone alone (legs are invisible in the world and on the map) |
| B | drone vs vanilla biters (engine gun auto-target works) |
| C | drone vs Rampant units (name lookup fails on some Rampant versions; harmless) |
| D | drone next to Rampant/vanilla fires |
| E | spitter projectile damage: `on_entity_damaged.cause` is the **spitter unit** |
| F | sentry with ammo next to a fire: no beam is drawn, i.e. the engine does not auto-target `fire` |
| G | remote-controller low-zoom screenshot: confirms `take_screenshot` still renders the world, not chart LOD |

## Findings this scenario established (2.1.25, Rampant, fixed 2.03.08)

- `fire` entities have `health = nil`, `max_health = 0` and `not-on-map`; the engine
  will not attack them.  Fire/acid damage arrives through `on_entity_damaged` with
  an empty `cause`, which used to keep drones permanently "engaged".
- `LuaEntity.shooting_target` is not readable on `spider-vehicle` (pcall fails), so
  target acquisition cannot be asserted directly — use projectile/beam screenshots
  or damage events instead.
- `game.take_screenshot` renders the world only; it does **not** render the map LOD
  (map icons/squares).  The red 1×1 squares a player sees in map view are enemy
  units drawn with their `enemy_map_color`, not drone legs.
