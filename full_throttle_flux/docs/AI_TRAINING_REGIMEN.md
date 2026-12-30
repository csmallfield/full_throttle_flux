# AI Training Regimen

How to produce a fast, well-behaved AI opponent for a given **ship** on a given **track**, and what to check at each stage.

Everything here runs headless and offline. Nothing in this pipeline runs at game time — the output is a `BakedRacingLine` resource that ships with the game.

---

## The short version

```
godot --headless --path . res://tools/style_search.tscn     # ~6 min per ship per track
godot --headless --path . res://tools/train_ai_lines.tscn   # ~4 min per ship per track
```

Style search first, trainer second. The trainer seeds from whatever the style search saved, so running them the other way round throws work away.

Output lands in `res://resources/ai_data/<track_id>_<ship_id>_trained_line.tres` and `AIShipController` picks it up automatically.

---

## What the pipeline actually is

Five stages, each one feeding the next. They were built in this order and the order matters.

### 1. Bake — the racing line

`AIRacingLineBaker` samples the track spline, measures the drivable corridor by raycasting the walls, then solves for a **minimum-curvature** line inside that corridor.

Minimum curvature, not minimum length. This distinction is the single biggest source of AI pace in the whole system. The old elastic-band relaxation minimised path *length*, which converges to a line pinned inside-to-inside with sharp transitions. Measured on circuit 7, converging that solver made the AI **slower** (66.17s → 69.2s) even though it hugged the apexes exactly as intended. The minimum-curvature solver accepts a longer path to reduce peak curvature, which is what corner speed actually scales with.

The solver is a projected gradient descent on bending energy, run through a stride cascade (coarse to fine) because bending energy relaxes as n⁴ without one.

### 2. Speed profile — the analytic first guess

`ShipPerformanceModel.corner_speed()` solves `v * kappa = yaw_rate(v)` in closed form for every sample, then two feasibility passes make the profile reachable: you must be able to brake into every sample and you cannot exceed what full throttle delivers out of the previous one.

This is only a starting point. It ignores scrub while sliding, the controller's own tracking error, and hover transitions.

### 3. Style search — which technique, where

`tools/style_search.tscn`. Drives a menu of **styles** (different lookahead, airbrake commitment, brake aggression, steering gain, cornering confidence) around the track, times each one per track segment, and assembles the winners into one strategy.

Segment boundaries are placed where **speed variance across styles is lowest**, not at hand-labelled features. Segment times do not simply add up — the fastest way through a corner depends on the entry speed — so cutting where every style agrees on speed minimises the splice error.

Assembly is **anchored**: it starts from the best single style (a lap actually driven end to end, so zero splice risk) and only swaps a segment when another style beats it there by more than `MIN_SEGMENT_GAIN`. Unanchored splicing was measured at 52.03s against 51.45s for simply running the best single style. Every boundary is a chance for a style to inherit an entry speed it has never driven, so each swap must pay for that risk.

The tool refuses to save an assembly that fails to beat the best single style. A bad splice cannot ship.

### 4. Trainer — measured corner speeds

`tools/train_ai_lines.tscn`. Drives laps and adjusts the speed profile where the ship runs wide or leaves margin, hill-climbing on **measured lap time** with revert. It cannot finish worse than it started.

Seeds from an existing trained line if one is present, so run it after the style search.

### 5. Verify

Watch it. See "Watch mode" below.

---

### 6. Corner search — the last few seconds

`tools/dev/corner_search/` starts from a trained line and changes line, speed and controls together, corner by corner, judged only by driven time. It found 2.4 to 7 s a lap on the four circuits. It needs Python with numpy, and about 3 to 4 hours per track on a fast desktop (20 headless games at once).

```
set GODOT=<Godot 4 console executable>
python search.py     test_circuit_6_live 110 s        # then "120 s2 s" etc. to continue from a result
python alternates.py test_circuit_6_live s 40 a
python routes.py     test_circuit_6_live a r
python straighten.py test_circuit_6_live r t
python export.py     test_circuit_6_live t ../../../resources/ai_data/test_circuit_6_live_default_racer_trained_line.tres
python spots.py      test_circuit_6_live 154 96      # the ship's Medium and Easy grip
CS_SCRIPT=driven.gd CS_TRACK=test_circuit_6_live CS_SHIP=default_racer CS_LINE=res://resources/ai_data/test_circuit_6_live_default_racer_trained_line.tres \
  godot --headless --fixed-fps 60 --path <project> -s res://tools/dev/corner_search/boot.gd
```

Set `CORNER_SHIP=<ship id>` for any ship but the Kestrel. Start from the Kestrel's line with its flat-out parts raised to the new top speed if that beats the ship's own trained line: for the Tiburon it did on three circuits of four.

What to know:

- **Score many skill levels.** Skill scales the line and the speeds, so a line tuned at four fixed levels brushed walls at the levels in between. `search.py` uses eight and moves them every round.
- **`precise_tracking`.** These lines are driven with the exact lap position (the spline helper's own moves in steps of up to 14 m) and without the automatic lookahead cut. Older lines are tuned around both and get slower without them, so it is set per line.
- **Alternate lines** (`variant_*` in `BakedRacingLine`) are second ways through a braking zone, a pass-width beside the main one. `AIContactStrategy` picks between them when attacking, covering, or after a knock.
- **Leave room for error.** Ships in a race are rarely exactly on the line and arrive faster behind another ship. Lines are therefore also scored a metre to either side and with a slipstream on the straights (`with_error()` in `pool.py`), and wall touches count against them. Lines tuned on clean solo laps alone were faster on paper and hit walls in races.
- **The driven path.** Ships do not run exactly on the trained line. `driven.gd` records where they really go at each level (`BakedRacingLine.driven`, `driven_eased`). Run it last, after any change to the line, the grips, the careful spots or the steering.
- **One stubborn corner** can be worked on alone with `corners.py`, then continue with export, spots and driven.
- **Races differ from solo laps.** With 90% of the lap flat out there is little speed difference left, so these lines produce fewer lead changes. Check wall touches and respawns with `ai_race_probe`.

## Adding a new ship

1. Create the `.tres` under `resources/ships/`. Set `ship_id` — it keys the output filename.
2. Add its path to `SHIP_PROFILES` at the top of `tools/style_search.gd` and `tools/train_ai_lines.gd`.
3. Run style search, then trainer.
4. Run the corner search (`CORNER_SHIP`), then lock Hard.
5. Tune its own Medium and Easy, see [Difficulty levels](#difficulty-levels).
6. Check races with `ai_race_probe` (`PROBE_SHIP=<ship id>`), at all three levels.
7. Run the fairness check, `tools/dev/ai_parity_boot.gd` (`PARITY_SHIP`, `PARITY_TRACK`). An AI ship and a player ship get the same inputs and must fly the same path: the AI may only be better by skill.

Both tools take `--ship=<ship id>` and `--track=<part of the name>`. If one has printed its result but does not exit, the result is saved and it can be stopped; the Tiburon's style search did that on every circuit.

**Check the profile is coherent before training.** `max_speed` is authoritative (a soft limiter enforces it), so `thrust_power` now governs how quickly the ship reaches top speed rather than what top speed is. A profile whose thrust can never reach its `max_speed` will train fine and feel wrong — `fast_racer` originally declared `max_speed = 600` against a real equilibrium of ~186, so its `speed_ratio` never passed 0.31 and it had almost no FOV or roll response at all.

Also note all retention coefficients are **per second**, not per frame. `ShipController._migrate_rate()` converts legacy per-frame values and warns, but a new profile should be authored in per-second units.

## Adding a new track

1. Add the scene path to `TRACKS` in both tools.
2. **Check the root node name is unique.** Track ids derive from the scene *file* name now, but several existing tracks share a root node name (`test_circuit_3_live` and `test_circuit_4_live` are both rooted `TestCircuit3`; 6 and 7 are both `TestCircuit6`). Anything else keyed on node names has the same exposure.
3. Watch the bake output for the corridor ray-miss ratio. A high miss ratio means walls are not on collision layer 4, or the track's drivable geometry is not all described by the spline the AI follows. `test_circuit_4_live` has two separate `Path3D` nodes and only one is visible to the AI: 74% of wall rays missed, the corridor fell back to a flat 12m, curvature came out near zero, and the speed profile was a flat 120 across the whole track. The AI drove into a wall at full speed and ground along it for 35 seconds.

## When to retrain

Retrain after **any** change to:

- `ShipProfile` handling values (grip, drag, thrust, max_speed, airbrake behaviour)
- the racing line solver or its parameters
- `AIControlDecider` gains or logic
- track geometry or the spline

Bake caches invalidate themselves via a source hash that covers the profile and spline, and `bake_version` guards the trained-line format.

Trained lines store the ship's **handling hash** (`ShipProfile.handling_hash()`) from v17 on. If you change a handling value, the AI still loads the line but reports it as `TRAINED (STALE: handling changed since training)` in the console and the spectator overlay. Re-run the style search to clear it. Lines made before v17 have no hash and report as `unverified` until re-run.

---

## Watch mode

`AISpectator`, added automatically by `ModeBase` when `debug_spectator_enabled` is true. Dormant until you press a key.

| key | action |
|---|---|
| F9 | toggle spectator |
| `[` / `]` | previous / next ship |
| `\` | back to the player's ship |
| F10 | overlay detail: off / basic / full |
| F11 | freeze the readout |

Full detail shows speed, slip angle, yaw rate, visual roll, the raw inputs the AI is writing, its required-versus-available yaw budget, its target speed and how far off it is, and the per-sample style gains in effect at that point on the track.

It works by reassigning the chase camera's `ship` property and re-snapping — `AGCamera2097` reads everything else off the ship. It discovers ships by scanning the tree, so it works in race, time trial or a bare test scene without those modes registering anything.

Set `debug_spectator_enabled = false` on the mode for release builds.

---

## Things that are known not to work

Recorded, so nobody re-derives them.

**Training the style gains.** Extending the hill-climb to perturb per-sample cornering airbrake and steering reserve made every perturbation worse than perturbing speeds alone (53.02s against 51.33s), all reverted. The style search already picked those gains per segment from measured laps, so a blind nudge from tracking error steps away from a measured optimum. Ships behind `train_style_gains = false`.

**Per-segment line geometry.** Four geometry variants (late apex, early apex, centre bias, shortest path) were built and searched. Every one is substantially slower as a whole lap than the min-curvature line, and splicing them per segment produced 51.27s against 50.93s for control styles alone. Ships behind `USE_GEOMETRY_VARIANTS = false`. Kept because it is the right basis for **opponent variance** — four distinct drivable lines with a 7-second spread on circuit 3, without touching ship performance.

(The corner search above does change geometry per corner, but by small bumps judged on driven time, not by swapping whole variants.)

**A wider corridor.** Cutting `ship_clearance` from 4.0 to 2.5 to 1.5 raised max curvature from 0.0746 to 0.0888 to 0.1005. The extra width lets the line reach into regions where the surface probe is noisy and the solver chases that noise.

**Global `cornering_confidence` as a tuning knob.** It sat at 1.05 for a while, which is openly compensating for the analytic model being wrong rather than describing anything. The trainer and style search replace it with per-segment measurement. It is back at 1.0 as the honest starting point.

---

**A stronger limit on how fast the AI moves the stick.** `AIControlDecider.max_steer_rate` is 18 per second, which halves the quick back-and-forth twitches of the old 30 at no cost. At 14 ships started to run into walls on The Drop, and at 10 everywhere (1.5 wall hits a lap in Hard races instead of 1.2). Retraining the lines for 10, or allowing faster steering near walls, did not fix that. The bigger sudden swings are not caused by the stick speed: they stay the same at 18.

---

## Diagnostics worth knowing

**The simulation is deterministic.** Two runs of the same style produced identical lap times to four decimal places. This is what makes the whole search cheap — one lap per style, no repeats. If you ever add per-frame randomness to the AI (skill jitter, avoidance noise), every style needs repeat runs and the compute budget multiplies.

**Training runs at 8x** by raising `Engine.time_scale` and `physics_ticks_per_second` together, which advances sim time faster while keeping per-step delta at its normal value. This is only valid because the handling model is tick-rate independent. Before that change, top speed halved when the tick rate doubled — training at 8x would have produced a profile for a different game.

**`speed_ratio` is clamped to 0–1** and `max_speed` is genuinely enforced. Everything keyed to it (FOV, camera distance, roll scaling, rumble threshold, HUD, AI planning) can rely on that.

---

## Current results

Solo laps on the four gameworthy circuits (December 2026, seconds). Hard and Medium at skill 1.0, Easy at 0.95: the fastest pilot of each level on their best form.

| circuit | ship | Hard | Medium | Easy | before the corner search |
|---|---|---|---|---|---|
| 3 | `default_racer` | 47.5 | 52.8 | 58.4 | 50.5 |
| 5 | `default_racer` | 65.6 | 72.7 | 79.6 | 71.0 |
| 6 | `default_racer` | 56.8 | 66.2 | 72.8 | 64.3 |
| 7 | `default_racer` | 57.8 | 65.0 | 69.5 | 62.5 |
| 3 | `tiburon` | 40.9 | 44.9 | 49.0 | 43.7 |
| 5 | `tiburon` | 56.1 | 63.8 | 70.0 | 61.9 |
| 6 | `tiburon` | 49.7 | 56.7 | 62.8 | 56.1 |
| 7 | `tiburon` | 49.3 | 55.3 | 59.6 | 54.1 |

Wall hits per lap in races, all eight ship and track pairs averaged: Hard about 1.15, Medium 0.34, Easy 0.10. Much of that is ships pushing each other, which is fine.

### Difficulty levels

AI opponents always fly the same ship as the player (`RaceMode.ai_ship_profile`).

Hard drives the lines as trained and should be as fast as possible. For the Kestrel, Medium is set so its fastest ship matches the best human flying lap on Utopia (circuit 3, 52.78s), and Easy is the same step below Medium again (about 58.4s). When Hard gets faster, re-tune the other two afterwards.

Every ship has its own Medium and Easy, measured from its own Hard and not matched to another ship. There are no human laps in the Tiburon yet, so it has the same average gap to Hard over the four circuits as the Kestrel: about 13% on Medium and 23% on Easy. Matching the gap on Utopia alone made it easier than the Kestrel on circuits 5 and 7.

The levels differ in `ShipProfile.ai_medium_corner_grip` / `ai_easy_corner_grip` (Kestrel 154 / 96, Tiburon 218 / 135; whole numbers only, the tools need that): the most lateral acceleration a ship allows itself in bends (`BakedRacingLine.eased()`). Recorded laps showed that people are flat out on the straights like Hard and lose the time in the bends, while lowering `skill_level` slows the straights too and makes ships clip walls. More grip is faster: on Utopia about 0.05 to 0.09s a lap per unit at Medium and 0.18s at Easy. The same values are used on every track. `levels.py` in the corner search folder sweeps them.

Cautious pilots also stay 5m off the walls, which tightens some bends more than the grip limit knows. The Tiburon crashed in one S-bend on Swoopy on every Medium lap because of that. `spots.py <track> <medium grip> <easy grip>` finds such bends and stores a short, lower speed limit for each in the line (`BakedRacingLine.careful_spots`). Hard ignores them. Run it after every export, because exporting clears them. Things that did not help: a smaller distance to the walls, other steering gains, a stricter limit at high speed, averaging the curvature over a shorter distance.

### Ship classes

Before the corner search the two ships were within 0.03s of each other on circuit 3, and it looked as if an entire speed class bought nothing there. That was a limit of the training, not of the ships: with searched lines the Tiburon is 12 to 15% faster than the Kestrel on every circuit.

---

## Player recordings

Every lap the player drives is recorded automatically — **on ships whose profile has `recordable = true`** — and the best ten per bucket are kept. Recordings are a data source only. Since v17 nothing in the AI steers by them.

### Buckets

```
user://recordings/<track>/<ship>/<handling_hash>/<mode>/<flying|standing>/<ms>_<unix>.res
```

- **Handling hash** — a lap only ranks against laps driven on identical handling. Changing a profile starts a fresh bucket; old buckets stay on disk as an archive.
- **Mode** — `time_trial`, `endless` or `race`. Race laps include traffic and avoidance, so they never rank against clean laps.
- **Pool** — lap 1 is a standing start from the grid and ranks separately from flying laps.

Laps covering less than 90% of the track are rejected as cut or broken.

Turn `recordable` on only once a ship is a real candidate for the game. Laps driven on a profile you're still inventing rank against a handling model that won't survive.

### Collecting from testers

Testers press **EXPORT RECORDINGS** on the main menu. It writes one zip to their Desktop containing their laps and a manifest (anonymous tester id, build version, the handling hashes of every recordable ship).

Drop received zips into `res://recordings_inbox/` and run:

```
godot --headless --path . res://tools/import_recordings.tscn
```

It merges every package — plus your own local laps — into `res://recordings_library/`, keeping the best ten **per tester** per bucket, so one fast, prolific tester can't crowd out a different line from someone else. Imported packages move to `recordings_inbox/processed/`.

It then prints the benchmark that matters: best human flying lap against the trained AI's measured peak, per track and ship, current handling only.

Tester ids are random and per-install, deliberately not the OS user name. `user://tester.cfg` has an optional `name` field testers can fill in by hand.


---

## The analysis loop

The workflow that found the flat-out technique on circuit 7:

1. **Drive** — record laps in any mode (recording is automatic on `recordable` ships).
2. **Export** from the main menu, drop the zip in `res://recordings_inbox/`.
3. **Import** — `tools/import_recordings.tscn`. Prints human vs AI per track.
4. **Analyse** — `tools/analyze_laps.tscn` (optionally `-- --track=<id>`). Drives the trained AI for a flying lap, records it with the same `LapRecorder`, and compares it with the best human lap across 16 equal-distance sections: time, speed, lateral position, airbrake use and throttle. It also prints a technique summary — % of the lap at full throttle, airbrake use, mean speed — which is usually where a new technique shows up first. Reports are written to `res://recordings_analysis/`.
5. **Translate** what the human does into a style in `tools/style_search.gd`, run the search, re-analyse.

Circuit 7 went from 63.93s to 62.65s this way, from six laps of human driving. The human lap held full throttle through 100% of the lap with 9% airbrake; the AI was at 91% throttle and 19% airbrake. The fix was a style, not code.

### Tools must test the line they pass

`AIShipController.prefer_trained_line` defaults to true, which races want: the trained line replaces whatever the caller passes. The offline tools set it to **false**. Between v16 and v18 they didn't, so the style search silently loaded the existing trained line, and its per-sample style gains overwrote four parameters of every style under test — airbrake, steering reserve, sensitivity and lookahead. Style searches run on a track that already had a trained line during that window searched a narrowed space; their saved results were still genuinely measured, just not as good as they could have been. Re-run them.
