# The Drop: arctic environment plan

Approved by the user on 2026-12-31. A lead session runs one subagent per phase, one after another, and checks each result in the game before the next. Work is on the local branch `feature/the-drop-environment`: a commit after each phase, by the lead; nothing is pushed unless the user says so.

## Decisions (the user's)

1. **Tower** just outside the summit hairpin, the track's highest point (about lap metre 5,700, near x 1084, y 437, z 246). It is the centrepiece: a natural hill runs from it down to the water at the bottom of the drop.
2. **Weather:** light snowfall, fog thinned for this level only so the tower reads from the bottom of the drop (about 1.9 km), and some blue in the sky like the concept (`asset_experiments/building_03/ref/concept_full.png`).
3. **Trees:** Plant Factory spruces and lodgepole pine (`D:\05_eon\catalog\Coniferous`, LD or FG versions), reduced to real-time. Not the pine from the world builder repo.
4. **Track and land:** the track stays close to the snow for most of the lap, with a few raised stretches on supports over gullies and the water.

5. **Blockout approved 2026-12-31**, with the tower at (1255, 450, 350). It stays hidden from the bottom of the drop, because the track's own walls are in the way and the track doesn't change.
6. The walls hide most of the ground beside the road, so effort goes into tall trees near the track, cliffs and distant mountains. The ground right beside the road stays simple.
7. Trees approved 2026-12-31: Norway spruce, Engelmann spruce, lodgepole pine and black spruce are the main forest. The dead pine is dropped; bare rock and thinning spruces suit the summit better. The small spruce was approved the same day, after its rebuild, for young trees and near the summit.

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

### Phase 2: trees

**What is there.** Five conifers in `assets/forest/`, in a test scene only: nothing is planted. Scripts and rebuilding: `tools/the_drop/trees/README.md`.
Each `<id>.tres` (`DropTree`) is what a forest needs, `<id>.tscn` is a single tree to place by hand.

| id (`td_forest_`) | Plant Factory preset | Height | Width | Triangles near / mid / wide / flat | Shadow near / far | Hands on at |
|---|---|---|---|---|---|---|
| SpruceNorway | Picea abies, Forest 1 mat 100 | 28.3 m | 7.6 m | 3404 / 1416 / 626 / 2 | 936 / 136 | 63, 137, 210 m |
| SpruceEngelmann | Picea engelmannii, Forest 1 mat 100 | 26.4 m | 7.1 m | 3008 / 1170 / 550 / 2 | 668 / 116 | 62, 134, 206 m |
| PineLodgepole | Pinus contorta latifolia forest, Branchy 1 mat 100 | 20.1 m | 6.1 m | 2122 / 904 / 398 / 2 | 560 / 84 | 54, 117, 179 m |
| SpruceBlack | Picea mariana, Boreal mat 100 | 16.5 m | 2.9 m | 2520 / 1400 / 690 / 2 | 816 / 144 | 49, 106, 163 m |
| SpruceArctic (small) | Picea mariana, Arctic mat 75 | 5.9 m | 3.2 m | 2458 / 1210 / 286 / 2 | 280 / 64 | 45, 80, 115 m |

The originals are scaled 1.1-1.45 times. Five 1024 px textures a tree (color and data for the meshes; color, data and snow for the flat picture), one material
a version. Near shadows are cast to 220 m, far ones to 1,700 m.

**How they are made.** Every bough of the original keeps its place, length, droop and curve, and is drawn with pictures of about 15 real boughs of
the same tree. The small spruce is seen closer, so its two nearer versions are made of side twigs instead: each bough is cut into twigs about 0.3 m
long, drawn with pictures of 14 real ones. Each tree changes version by its own distance, over 26 m and spread by up to 24 m, so a stand never
changes in a line.

**The flat picture** has 16 directions and 3 heights. It keeps how white each spot is at four snow amounts (one averaged amount turned whole crowns an
even grey), how deep each bough lies, so the crown shades itself, and shows one direction at a time (two at once blur the boughs). Its brightness,
snow and contrast are set against the last mesh at the distance where one follows the other. Averages over the five trees, sun in front, at the side
and behind, snow 0.15, 0.5 and 0.85 (`test_trees.gd` match, `match_far.py`; 1.00 is the same as the mesh):

| | Colour off by (of 255) | Contrast | Boughs against gaps, up the crown | Snow share off by | Size |
|---|---|---|---|---|---|
| Before | 12.5 | 0.59 | 0.27 | 4.5 points | 0.81 |
| Now | 6.2 | 0.79 | 0.79 | 1.5 points | 0.94 |

**Snow.** Wanted amount = the material's `snow_amount` + the tree's own amount + 0.12 x the weather's frost (`env_frost`, 0.4 in this level's light snow).
`snow_amount` is 0.55, black spruce 0.46, small spruce 0.40 (`SNOW_OF` in `build_trees.gd`). It lands on what is open to the sky, in the weather's own snow
colour, at every distance. About 0.15 is nearly bare, 0.85 heavily loaded. The trees don't use the shared weather surface code, so nothing whitens them twice.

**Wind.** It follows the weather's `env_wind`: the trunk leans and boughs bob on the two nearest versions. `wind_amount` 0 in a material turns it off.

**Frame time** (RTX 3080, 1080p, 3,000 trees of the five kinds in the mix below, vsync off). The first run had six kinds, with the dead pine:

| View | Trees hidden | Shown | Without their shadows | Shown, first run | Draw calls and triangles | Shadow draw calls and triangles |
|---|---|---|---|---|---|---|
| Start of the stand | 1.90 ms | 4.00 ms | 3.68 ms | 3.94 ms | 533, 2.14 M | 393, 2.40 M |
| In the middle | 1.90 ms | 4.42 ms | 3.78 ms | 4.30 ms | 365, 2.40 M | 604, 4.69 M |
| From outside | 1.90 ms | 2.20 ms | 2.09 ms | 2.26 ms | 379, 0.16 M | 261, 0.84 M |
| From above | 1.84 ms | 2.21 ms | 2.10 ms | 2.27 ms | 379, 0.17 M | 275, 0.98 M |

**Known faults.**

- Flat pictures still have about a fifth less contrast than the meshes they follow, most with the sun behind or with little snow. The black spruce's
  is a seventh narrower.
- Their finer detail also flickers more from frame to frame than before: by 11-26 % in brightness; against their own contrast about as before,
  the lodgepole 0.18 instead of 0.14. Measured on single trees at 236-275 m. Not judged in a moving picture.
- Version changes: 4-5 % contrast in the worst single frame for the two big spruces and the lodgepole, 9-10 % for the black and small spruce. That is as before.
- The small spruce's snow lies in sharper, whiter strokes than its needles when seen from a few metres, and its last mesh is ragged if looked at closer than
  it is used (80 m). The lodgepole's tufts are slightly leaf-like up close.
- Soft shadows show a dot pattern. That is the game's own shadow filter: the plain test figure has it too.
- Only looked at in this level's light snow. The other weathers weren't tried.

**For phase 5.**

- Add a `DropForest` node and call `plant(tree, places, snow)` once for each kind while the track loads. `places` are transforms in the node's space with a uniform
  scale and a turn about y only: a tilted tree would break the flat picture. The test stand uses scales of 0.8-1.15 and any turn.
- `snow` is one number a tree, added to the amounts above: raise it with height, and vary it a little from tree to tree (0.12 either way in the test).
- `drop_land.gd` doesn't draw scatter, so the forest has to go through this node. `far_end` stops drawing trees beyond a distance (0: never).
- Keep trunks at least 31 m from the centreline plus the crown's half width (up to 3.8 m, times scale). There is no collision.
- Mix used in the test: Norway 27 %, Engelmann 35 %, lodgepole 13 %, black 17 %, small 8 %. Toward the summit: fewer tall ones, more black and small
  spruce, then bare rock.
- Set the trunk foot slightly into the ground on slopes: it ends flat, at the tree's origin for the spruces and about 0.4 m below it for the lodgepole.
