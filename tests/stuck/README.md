# Combat Robot Legion stuck-drone regression

`zz_crot_stuck` reproduces the "defender gets a destination but never moves"
bug and guards the self-heal in `scripts/ai.lua` (`maybe_unstick`).

Scene:

1. spawn 80 defenders and pile them on one defend anchor (16 sentries are a
   control group);
2. after 900 ticks, order every drone to move to a formation slot;
3. after 720 more ticks, every defender must have left its start position,
   every sentry must have moved, and every defender must own exactly one
   `crot-drone-speed-defender` sticker again.

Why it used to fail: the engine spider's start thrust scales with the hidden
`vehicle_speed_modifier` sticker. The defender uses 0.70; when squeezed by
neighbours it cannot start (`speed` stays 0), while sentries (0.85) can. The
self-heal temporarily strips the sticker so the drone can break free; the
maintenance bucket re-adds the model sticker within 60 ticks.

Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-stuck.ps1
```

It runs headless (`--benchmark`) and is part of `tools\test-all.ps1`.
