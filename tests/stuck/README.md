# Combat Robot Legion stuck-drone regression

`zz_crot_stuck` reproduces the "defender gets a destination but never moves"
pile-up bug and guards the geometric sidestep recovery in `scripts/ai.lua` (`maybe_unstick`).

Scene:

1. spawn 80 defenders and pile them on one defend anchor (16 sentries are a
   control group);
2. after 900 ticks, order every drone to move to a formation slot;
3. after 720 more ticks, every defender must have left its start position,
   every sentry must have moved, and every defender must own exactly one
   `crot-drone-speed-defender` sticker again.

Why it used to fail: the engine spider's start thrust scales with the hidden
`vehicle_speed_modifier` sticker. With the old 0.70 defender tier, squeezing
by neighbours left `speed` at 0. Since 1.0.6 every model uses 1.00 (destroyer
speed), so the speed floor no longer causes the stall. Recovery no longer
strips the sticker (it is useless at 1.00); after 90 stalled ticks the drone
sidesteps to a temporary point for up to 60 ticks. This test still proves all
80 defenders escape, all 16 sentries travel normally, and each drone keeps
exactly one model sticker. The fly-over-walls return case lives in `tests/combat`.

Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-stuck.ps1
```

It runs headless (`--benchmark`) and is part of `tools\test-all.ps1`.
