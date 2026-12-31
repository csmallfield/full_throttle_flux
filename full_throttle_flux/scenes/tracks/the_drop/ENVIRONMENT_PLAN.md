# The Drop: arctic environment plan

Approved by the user on 2026-12-31. A lead session runs one subagent per phase, one after another, and checks each result in the game before the next. Work is on the local branch `feature/the-drop-environment`: a commit after each phase, by the lead; nothing is pushed unless the user says so.

## Decisions (the user's)

1. **Tower** just outside the summit hairpin, the track's highest point (about lap metre 5,700, near x 1084, y 437, z 246). It is the centrepiece: a natural hill runs from it down to the water at the bottom of the drop.
2. **Weather:** light snowfall, fog thinned for this level only so the tower reads from the bottom of the drop (about 1.9 km), and some blue in the sky like the concept (`asset_experiments/building_03/ref/concept_full.png`).
3. **Trees:** Plant Factory spruces and lodgepole pine (`D:\05_eon\catalog\Coniferous`, LD or FG versions), reduced to real-time. Not the pine from the world builder repo.
4. **Track and land:** the track stays close to the snow for most of the lap, with a few raised stretches on supports over gullies and the water.

5. **Blockout approved 2026-12-31**, with the tower at (1255, 450, 350). It stays hidden from the bottom of the drop, because the track's own walls are in the way and the track doesn't change.
6. The walls hide most of the ground beside the road, so effort goes into tall trees near the track, cliffs and distant mountains. The ground right beside the road stays simple.

## Fixed facts

- Track scene `scenes/tracks/test_circuit_7_live.tscn`, 7,100 m a lap. **The track does not change:** AI lines and lap records depend on it.
- Spline bounds x -519..1087, z -71..1287. No stretch passes over another (nearest other stretch is over 40 m away in plan), so a heightfield works.
- Lowest road point about y -39 at (-487, 1267), lap metre 1,940. Start straight y 320. Summit y 437.
- The road is banked and offset from the spline (`groundGeo`'s own transform, `road_xf`), so measure undersides from the real meshes, not the spline.
- Clearance: nothing inside ±31 m sideways of the centreline, 2 m below to 19 m above, in the road's banked frame (`tools/utopia/check_clearance.gd`).
- Terrain, trees and water must not collide with ships or change physics.
- Tower game package: `asset_experiments/building_03/game/export/summit_tower/` (git-ignored; copy, never edit there). Its base includes an oval of snowy hill, 304 x 252 m at the rim, origin at the footprint's middle at z = 0.
- World builder: `D:\01_github\01_godot\worldbuilder`, read-only. Copy what is needed into this project. No class names clash (40 there, 169 here).
- Frame time: the world builder's oak forest takes 12.5-13.7 ms on high (RTX 3080, 1080p); a Utopia race took about 3.8 ms GPU. The forest here must be much lighter. Budgets are goals to report against, not gates. The GTX 1080 Ti minimum card cannot be tested here.

## Phases

| # | Phase | Result |
|---|---|---|
| 1 | Blockout | Plain-coloured hill, water level, tower in place, rough snow sky. **User review.** |
| 2 | Trees | 4-6 snowy conifers with distance versions, shown to the user before planting |
| 3 | Ground | Snow, ice and rock materials, cliffs, shoreline, distant mountains |
| 4 | Water | Dark, cold sea at the foot of the drop, ice along the shore |
| 5 | Forest and rocks | Scattered by slope and height, clear of the track, thinning toward the summit |
| 6 | Tower and supports | Tower blended into the hill, the brace through a balcony fixed, track supports |
| 7 | Track dressing | Greeble zones: service on straights, hairpin style in corners, a colder set at the drop and summit |
| 8 | Weather and light | Final snow, sky, fog and sun |
| 9 | Finish | Speed, clearance and full race checks, new menu picture. **Final user review.** |

## Phase notes

Each phase adds what the next one needs to know here.

### Phase 1: blockout

**What is there.** `DropCity` in the track scene holds `DropLand` (ground and sea, `land/the_drop_land.tscn`) and
`TheDrop_Layout` (the tower). `DropLighting` replaces the old sun and environment. Nothing under them has collision.

**Making the land again** (each step only needs the ones before it):

1. `godot --path . -s res://tools/the_drop/sample_track.gd` writes `track_samples.json`. Only when the track changes. Needs a window.
2. `python tools/the_drop/make_land.py` shapes the heights from the samples and `land_config.json` into
   `recipes/the_drop/fields/`. Half a minute, same input gives the same bytes. Needs numpy, scipy, numba. `--preview DIR` draws maps
   (matplotlib). It prints the raised stretches; `land_report.json` has the gap under the road every 10 m of lap.
3. `godot --headless --path . -s res://tools/the_drop/bake_land.gd` bakes the recipe into `land/drop_land_map.res` (14 MB) and
   `land/drop_far_land.res` (1 MB). The game only reads these two, so an exported build never bakes.
4. Check: `tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_7_live.tscn DropCity`,
   `tools/the_drop/tower_view.gd` (where the tower shows), `tools/the_drop/shots.gd -- <outdir>` (pictures, weather on).

To change the land, edit `land_config.json` (hand-placed heights, streams, raised stretches, cliffs, ridge sizes), not the baked files.

**Choices.**

- World builder: copied to `addons/worldbuilder` from its repo at c72a81e, without `sky`, `debug` and `surface/optional`. The plugin isn't
  enabled. It gives us the recipe, bake, layer weights, ground material and later scatter and water.
- No streaming. The land is 3 km across and a ship crosses a 256 m piece in a second or two. `drop_land.gd` builds every piece on the
  thread pool while the track loads (about 0.9 s) in up to four distances. Pieces beside the road stop at the 4 m mesh: the 8 and 16 m ones cut
  corners up through the road.
- Beyond the core map (3,072 m) one coarse mesh reaches 6 km each way, sea on the west and south. `drop_land.gd` raises the camera's far to
  34 km, or the sea would end in a visible edge. The racing camera leaves it at Godot's 4 km.

**Numbers.**

- Sea level **-66.2**. The lowest real road or wall point is -65.22 at (-502, 1293), so the gap is 0.98 m. The raw spline is misleading here: the
  road is tilted by its own transform and ends about 23 m lower.
- Tower: `summit/td_summit_Tower` at (1255, 450, 350), yaw 108 degrees, scale 1. The model's front is -Z. The same numbers are in
  `land_config.json` ("tower"), because the ground is shaped to its oval: change both.
- It was first placed right behind the hairpin at (1235, 424, 232). There the walls of the road itself hid it on the whole climb. 118 m further
  south and 26 m higher it clears them.
- Raised stretches: over water around 1,925-2,025, creeks at 2,220-2,330 (up to 32 m) and 2,610-2,710 (32 m), a hollow at 4,250-4,310 (14 m), the
  north valley at 6,420-6,490 (16 m). Elsewhere the ground is mostly 1-4 m under the envelope.

**Known faults.**

- The tower is hidden from 1,150 to 2,300: the ship's own walls are in the way. The land isn't, and no sensible hill is high enough.
- Walls hide the ground close to the road on most of the lap, so what the player sees is what stands higher than the walls or lies far off.
- The rim of the tower's own hill shows as a line from behind (phase 6).
- Light snow draws faint blocky patches as well as flakes. They come from the shared far-snow shader, not from this level.
- Rock edges are soft and the steepest cuts (3,000-3,500, below the upper road) are plain. The sun's patch on the plain sea is too strong.
- The sky is greyer than the concept's deep blue.

**For the next phases.**

- 2-3: layers are plain colours in `recipes/the_drop/layers.json` (snow, rock from 40-52 degrees, ice at the shore); `bake_land.gd` keeps one splat plane, enough for
  four layers. More layers means keeping the second. `drop_land.gd` doesn't place scatter: the baked map can hold it, but something has to draw it.
  Things on the ground must stay out of the envelope too.
- 4: the sea is a plain plane in `the_drop_land.tscn`; the recipe has no water block yet. Waves must stay under about 0.9 m at the foot of the drop.
- 5: weather is `resources/weather/snow_the_drop.tres`, used by `resources/track_fx/the_drop_environment.tres`. It sets no height fog, on purpose: that is placed
  from the road's mean height (about 280 m) and would fill the valley. The other weathers on the list are the shared ones and weren't looked at here.
