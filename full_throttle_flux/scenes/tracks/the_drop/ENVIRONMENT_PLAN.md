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
- Clearance: nothing inside ±31 m sideways of the centreline, 2 m below to 19 m above, in the road's banked frame (`tools/utopia/check_clearance.gd`; it can't see the forest and rocks, which have their own check: `tools/the_drop/forest/check_forest.gd`). The track's own dressing stands inside that space on purpose, checked by `tools/the_drop/dressing/check_dressing.gd`.
- Terrain, trees and water must not collide with ships or change physics.
- Tower game package: `asset_experiments/building_03/game/export/summit_tower/` (git-ignored; copy, never edit there). Since phase 6 the level has its own version, without the oval of snowy hill, rebuilt by `tools/the_drop/tower/` (phase 6). Origin still at the footprint's middle at z = 0.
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
`TheDrop_Layout` (the tower). `DropLighting` replaces the old sun and environment. Nothing under them has collision. Since then also `DropSupports` (phase 6) and `DropDressing` (phase 7).

**Making the land again** (each step only needs the ones before it):

1. `godot --path . -s res://tools/the_drop/sample_track.gd` writes `track_samples.json`. Only when the track changes. Needs a window.
2. `python tools/the_drop/make_land.py` shapes the heights from the samples and `land_config.json` into
   `recipes/the_drop/fields/`, and paints `land/textures/map_shape.png` and `far_shape.png`. About 2.5 minutes, same input gives the same bytes.
   Needs numpy, scipy, numba and Pillow. `--preview DIR` draws maps (matplotlib), `--far-only` tries the mountains without saving, `--keep FILE.npz` and `--from FILE.npz` skip the slow first part while trying rock and shore. It prints the raised stretches; `land_report.json` has the gap under the road every 10 m of lap.
3. `godot --headless --path . --import`, for the two pictures. Then `godot --headless --path . -s res://tools/the_drop/bake_land.gd` bakes the recipe into
   `land/drop_land_map.res` (8 MB) and `land/drop_far_land.scn` (3 MB); `-- far` bakes only the second. An exported build never bakes.
4. The track's supports (phase 6), because they reach down to the land: `python tools/the_drop/supports/make_supports.py`, then
   `godot --headless --path . -s res://tools/the_drop/supports/bake_supports.gd`.
5. The sea and its ice (phase 4), because they follow the shore: `python tools/the_drop/make_sea.py`, then
   `godot --headless --path . -s res://tools/the_drop/bake_sea.gd`, then the wave check (`sea_clearance.gd` and `sea_clearance.py`, see phase 4).
6. The forest (phase 5), the track dressing (phase 7) and what is drawn of the forest (`see_forest.gd`, phase 9), then check: `tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_7_live.tscn DropCity`,
   `tools/the_drop/tower_view.gd` (where the tower shows; with a window since phase 7), `tools/the_drop/shots.gd -- <outdir>` (pictures, weather on).

To change the land, edit `land_config.json` (hand-placed heights, streams, raised stretches, cliffs, ridge sizes), not the baked files.

**Choices.**

- World builder: copied to `addons/worldbuilder` from its repo at c72a81e, without `sky`, `debug` and `surface/optional`. The plugin isn't
  enabled. It gives us the recipe, bake, layer weights and later scatter and water. The ground material is our own since phase 3.
- No streaming. The land is 3 km across and a ship crosses a 256 m piece in a second or two. `drop_land.gd` builds every piece on the
  thread pool while the track loads (0.2-1.1 s) in up to four distances. Pieces beside the road stop at the 4 m mesh: the 8 and 16 m ones cut
  corners up through the road.
- Beyond the core map (3,072 m) 107 simplified tiles (456,000 triangles) reach 9.2 km each way, sea on the west and south. `drop_land.gd` raises the camera's far to
  34 km, or the sea would end in a visible edge. The racing camera leaves it at Godot's 4 km.

**Numbers.**

- Sea level **-66.2**. The lowest real road or wall point is -65.22 at (-502, 1293), so the gap is 0.98 m. The raw spline is misleading here: the
  road is tilted by its own transform and ends about 23 m lower.
- Tower: `summit/td_summit_Tower` at (1255, 450, 350), yaw 108 degrees, scale 1. The model's front is -Z. The same numbers are in
  `land_config.json` ("tower"), because the land itself is now the hill the buildings stand on: change both, and make the land, supports, sea and forest again.
- It was first placed right behind the hairpin at (1235, 424, 232). There the walls of the road itself hid it on the whole climb. 118 m further
  south and 26 m higher it clears them.
- Raised stretches, as of phase 4 (all on supports since phase 6): over water at 1,980-2,040 (18 m), creeks at 2,210-2,340 (up to 32 m) and 2,610-2,710 (31 m), a hollow at 4,250-4,300 (15 m), the
  north valley at 6,420-6,490 (16 m). Elsewhere the ground is mostly under 4 m below the envelope (median 0.8 m).

**Known faults.**

- The tower is hidden from 1,150 to 2,300: the ship's own walls are in the way. The land isn't, and no sensible hill is high enough.
- Walls hide the ground close to the road on most of the lap, so what the player sees is what stands higher than the walls or lies far off.
- The blocky patches of distant snow and the grey sky of this phase are gone since phase 8.

**For the next phases.**

- 2-3: the layers in `recipes/the_drop/layers.json` (snow, rock, ice) are only data for scatter rules since phase 3; `bake_land.gd` keeps one splat plane, enough for
  four layers. More layers means keeping the second. `drop_land.gd` doesn't place scatter: the baked map can hold it, but something has to draw it.
  Things on the ground must stay out of the envelope too.
- 4: done. The recipe still has no water block: the sea has its own steps (phase 4).
- 5: weather is `resources/weather/snow_the_drop.tres`, used by `resources/track_fx/the_drop_environment.tres`. It sets no height fog, on purpose: that is placed
  from the road's mean height (about 280 m) and would fill the valley. Three of the shared weathers did exactly that, so the level has its own versions of them since phase 8.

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

**Snow.** Wanted amount = the material's `snow_amount` + the tree's own amount + 0.12 x the weather's frost (`env_frost`, 0.35 in this level's light snow since phase 8, 0.4 before).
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

**Planting.** Phase 5 rewrote `DropForest`: on the level it draws from a baked map of places, see there. `plant(tree, places, snow)` is still there for the test stand only.
A tree needs a uniform scale and a turn about y only: a tilted tree would break the flat picture. There is no collision.

### Phase 3: ground

**What is there.** `DropLand` draws the core map (`Ground`, 3 km) and the mountains (`FarLand`, 18.4 km) with one shader,
`land/drop_ground.gdshaderinc`. `drop_ground.tres` and `far_land.tres` hold their sizes and looks.

**Making it again.** The land: the steps under phase 1. The textures: `python tools/the_drop/ground/render_textures.py [snow] [rock] [ice]`,
then `--import`. It needs Substance Designer 11. Snow and ice are graphs of our own (scripts in `tools/the_drop/ground/`, `.sbs` and `.sbsar` in
`D:/04_projects/substance_experiments/ftf_snow_windpack` and `ftf_ice_shore`); rock is the SDB library's `rock_cliff` with settings in that script.

**How the look is decided.** `make_land.py` paints `textures/map_shape.png` (1 m a texel) and `far_shape.png` (9 m): the ground's normal, how open
it is to the sky, and how bare it is. Every mesh distance reads the same picture, so they shade alike.

- Rock: from about 41 degrees (`rock.bare_degrees`). Projected from two sides, in layers that dip like the ledges in the land, and from above where the ground is
  gentler than about 45 degrees (since phase 4: the dip could cancel the slope there and pull the picture out into streaks).
  Tiles of 10 and 58 m. The rock's own relief moves the edge of the snow, so it follows ledges and cracks.
- Snow: everything else, turned to the wind (40 degrees, as the weather). Tiles of 9 and 43 m, patches of crust and loose snow at 137 and 460 m.
- Shore: wet stone up to about 2 m above the sea where it's steep or right at the water, snow drifts over it on gentle ground, ice from 0.3 to about 5 m on snow
  flatter than about 40 degrees.
- The small tiles fade out between 170 and 420 m, and the snow's edge softens with the ground a pixel covers. Both are against sparkle.
- The shader ignores the weather's frost, so nothing is whitened twice. Wetness darkens the rock.

**Shape.** Steep ground gets buttresses, gullies, beds and jointed blocks, all cut downwards. Since phase 4 their thickness, depth, dip and length differ from
place to place, with plain faces between. A bluff of about 5 m runs along the sea, and open snow has wind
drifts. The mountains are cut by simulated rivers and reach 1,947 m. There are **no separate outcrop or cliff meshes**: the height field was judged enough
at race speed.

**Reading the land from a script.** Read `land/drop_land_map.res` (`StreamedMap`): `height_at(x, z)` for the height, and `splat[0]` for the layers, four bytes a
sample every 2 m in the order snow, rock, ice, unused. Rock there is what the shader draws, before ledges move its edge. Slope: the red and green of `map_shape.png`.

**Checks on the final land.** Clearance: 605 meshes, 0 intrusions. The tower shows as much as before or slightly more at every place tested.
A full race with 8 ships finished without errors or warnings in the log. A second `make_land.py` run gave the same bytes.

**Frame time** (RTX 3080, 1080p, GPU). In races of 15 s, all scenery shown against hidden. The same build varies a lot from run to run:

| | Shown | Hidden | Difference |
|---|---|---|---|
| Phase 1 | 3.21, 3.25 ms | 3.07, 2.90 ms | 0.14, 0.35 ms |
| Phase 3, four pairs | 4.74, 3.51, 3.65, 4.38 ms | 2.74, 2.75, 2.99, 3.95 ms | 2.00, 0.76, 0.66, 0.43 ms |

A fifth shown run, without a hidden one, gave 3.83 ms. Steadier, from 24 fixed cameras round the lap without ships: 2.58 ms without the ground, 3.24 and 3.26 ms
with it, so the ground costs about 0.67 ms. Of that the shader is about 0.2, its shadows 0.2 and the mountains 0.1 ms. Phase 1's ground wasn't measured this way.

**Memory and size.** The land takes 50 MB of textures and 107 MB of mesh buffers in video memory. `land/` is 76 MB on disk (64 MB of it PNG), was about 16 MB.

**Known faults.**

- The cut at 3,500 was the plainest face: the clearance ceiling limits its shape. Phase 5 broke it up with ledges and trees at its foot.
- A thin, very even line of snow runs along a ledge on the cliff at 4,900.
- Small snow patches on rock are near a pixel in size at 150-300 m. In still frames they hold together, but against a 4K reference the error didn't improve with the
  softer edge. Nobody has judged it in motion.
- The small teeth beside the road in the picture of the foot of the drop are the shadow map's texels, not the ground. Shadow settings are shared, so they stay.
- The shadows on the far mountains are painted in for the sun at 232 / 25 degrees (`sun_azimuth`, `sun_elevation` in `land_config.json`). If phase 8 moves
  the sun, change those and make the land again. It didn't.

### Phase 4: water

**What is there.** `Sea` and `Ice` in `land/the_drop_land.tscn` replace the plain plane. Everything is in `land/sea/`. Nothing has collision, and no ship asks for a height.

- `Sea` (`drop_sea.gd`) runs the world builder's waves: 4 tiles of 36 waves each, drawn by a small compute shader, on its ring mesh that follows the camera.
  It repeats after 4,096 s. `drop_sea.gdshader` is the world builder's solid water (no transparency, so MSAA and motion vectors work) with our own last step:
  the hill and mountains mirrored from a picture made beforehand, the low road mirrored and the water dark under it, foam at the shore, wind lanes that break up the sun's glitter.
- `Ice` (`drop_ice.scn`, 36 meshes, 122,639 triangles): an ice foot along 4.8 km of shore and 1,519 floes from 0.3 to 69 m wide, 24 of them over 15 m.

**Making it again** (after any change to the land near the shore; step 5 under phase 1):

1. `python tools/the_drop/make_sea.py` (`--preview DIR` draws a plan) writes to `.godot/the_drop_sea/`, which isn't kept. Also needs contourpy and shapely. Settings: "sea" and "ice" in `land_config.json`.
2. `godot --headless --path . -s res://tools/the_drop/bake_sea.gd` writes `drop_sea_map.res` (7.0 MB) and `drop_ice.scn` (1.8 MB).
3. `godot --path . -s res://tools/the_drop/sea_clearance.gd` (needs a window), then `python tools/the_drop/sea_clearance.py`. It must say PASS.

**Waves against the road.** The lowest road or wall point is 0.97 m over the sea's level, near (-502, 1293). The check takes the real road and wall meshes, every
metre under them, the whole 4,096 s in steps of 1/8 s, 16 wind directions at the strongest sea, and adds the shore's own waves at their highest at the same moment.

| | Least gap | Highest water under the road |
|---|---|---|
| Worst wind (blowing toward 292.5 degrees), strongest sea | 0.365 m | 0.61 m (0.64 m in another wind) |
| This level's usual weather | 0.527 m | 0.49 m |

The check's copy of the waves matched the game's own numbers to 0.0000 m in 680 places. The sea's strength runs from 0.38 to 0.45 (`strength`, for winds of 1-12 m/s), and
`calm` lowers it round the road. **Raising `strength`, `swell_m` or `wind_mps`, or lowering `calm`, needs the check again.** `calm` 0.35 failed.

**Weather.** Wind strength is followed in small steps. A new direction is taken at once, when the wind has settled, because it turns every wave. That was only tried
with this level's weather, whose wind doesn't turn.

**Ice.** The foot is a shelf 0.3-1.6 m high that reaches 1-5.5 m out. It is missing on steep rock and more often where the sea comes in from far. Floes are packed within about
95 m of the shore in some bays, loose ones and 15 large ones lie farther out. All keep 44 m from the middle of the road where that is low, and out of the envelope. Each floe rides the
waves at its own middle; it doesn't drift. Small ones aren't drawn beyond 900 m.

**Changes to the copied addon** (both do nothing for other users of it):

- `water/water_body.gdshaderinc`: the define `WATER_OWN`. A shader that sets it supplies `water_own()`, the last step above, and the water then never cuts itself away over dry ground.
- `water/sea_waves.gd`: `_init()` may get no map.

**The mirror picture.** New large rocks or trees do not appear in the sea's mirror picture. `make_sea.py` (`mirrored`) could paint a forest into it. Phase 5 didn't.

**For phase 8.**

- The sea takes the sun's colour and strength, the sky's strength and the fog from the level's own `Sun` and `WorldEnvironment` twice a second. Its colour is `deep_color` in `drop_sea.tres`.
- `sky_share` in `drop_sea.gd` is the colour of the sky's light on mirrored land, times the environment's `ambient_light_energy`. Set it again if either changes (phase 8 did). The mirror picture has the shadows of the sun at 232 / 25 degrees painted in, like the mountains.
- The middle of the sun's streak was pure white from the crest. Since phase 8 the sun's own `light_specular` is low, and the streak keeps its shape.
- Weathers with rain weren't looked at.

**Checks.** Clearance: 640 meshes, 0 intrusions. Tower view: about as in phase 3 (places where it's clear 676 instead of 674, shown 240 instead of 239, small shifts both ways). A full race with 8 ships ran without errors or warnings in the log.
Flicker: 64 frames in a row at race speed without snowfall, against the same frames in 4K (brightness, of 255; the road surface in the same frames for comparison):

| | Horizon | Glitter | Dark sea | Road |
|---|---|---|---|---|
| Average error | 0.35 | 0.99 | 0.51 | 1.21 |
| Change of the error from frame to frame | 0.51 | 1.26 | 0.68 | 1.55 |

**Frame time** (RTX 3080, 1080p, GPU). Fixed cameras without ships, four rounds in alternating order, what the sea and ice add:

| Camera | Sea | Ice |
|---|---|---|
| Crest 1,120 / 1,250 | +0.44 / +0.60 ms | +0.06 / +0.08 ms |
| Plunge 1,600 | +0.58 | +0.08 |
| Foot 1,900 / 1,960 | +0.55 / +0.38 | +0.05 / +0.05 |
| Just after, 2,100 | +0.08 | +0.05 |
| Summit 5,700, start, inland 3,500 | +0.01 to +0.05 | up to +0.03 |
| Low over the water, from outside the road | +0.54 | +0.09 |

In races of 30 s, water shown against hidden, in alternating order: 4.73, 3.86, 4.72 and 3.98 ms against 3.66, 3.99, 3.64 and 3.89 ms. That is 0.53 ms on average, from -0.13 to +1.08, so the fixed cameras say more.
The single frames of 0.3-2.6 s in these runs came from the test: Godot's output went to a file, and the race mode's printing of positions then stalls. With the output sent to nul the longest frame in 60 s was 12.0 ms (Utopia 13.7). Always bench that way, with `RB_OUT`.

**Load, memory and size.** The sea is ready in 26-133 ms, slowest right after a shader change. Nothing is baked in the game. The whole land with the sea takes 73 MB of textures and 113 MB of buffers in video memory, was 50 and 107 MB. `land/sea/` is 8.8 MB.

**Known faults.**

- At the very foot of the drop (1,900-2,050) the race camera sees road walls and little water. The sea is seen best from 1,100 to 1,800. From outside the road the water is close under it.
- The mirrored road is a plain grey shape without its lights or ships.
- The ice foot's edge is an even band from some angles, and where it is missing the wet rock is a thin straight strip.
- There is no foam at the road itself, because the water never touches it.
- Contour-like rock lines run over the snow on some gentle slopes near the shore.

### Phase 5: forest and rocks

**What is there** (counts as of phase 5; phase 6 moved a few hundred, see `forest_report.json`). 178,969 trees and 16,169 rocks, drawn by the `Forest` node in `the_drop_city.tscn`. Positions are baked; nothing is worked out in the game.

| Trees | | Rocks | |
|---|---|---|---|
| Engelmann spruce | 56,063 | Boulders (3 shapes) | 6,599 |
| Norway spruce | 45,912 | Scree (2) | 6,642 |
| Small spruce | 43,346 | Ribs on steep faces (3) | 2,177 |
| Lodgepole pine | 17,921 | Outcrops on gentle ground (3) | 751 |
| Black spruce | 15,727 | | |

31,592 of the trees stand on the land beyond the core map, out to 2,700 m, as flat pictures. Further on the forest is painted on the ground (`land/textures/far_forest.png`).
Exact counts: `tools/the_drop/forest/forest_report.json`.

**How trees are placed.** Fields made by `make_forest.py` (settings: `tools/the_drop/forest/forest_config.json`) feed the world builder's rule engine (`recipes/the_drop_forest/rules/`):

- `forest_stand` closed forest on good, sheltered ground; `forest_under` smaller trees in it; `forest_edge` young ones along its edges; `forest_island`, `forest_family` and `forest_lone` in the open;
  `forest_line` stunted ones at the tree line; `forest_tall` full-grown trees 36-76 m from the road's middle, where the ground is at most 30 m under it.
- Growth falls from full at y 285 to nothing at y 440, 75 m lower on windy ground. None on slopes over 31-42 degrees, on ice or lower than y -61.5. Kinds stand in groups of one kind. Snow on a tree rises with height and exposure.
- **A rule can't read a tag that it emits itself.** The engine stops with a loop error.

**How rocks are placed.** Boulders and scree are the world builder's stone shapes, ribs and outcrops are own, bedded like the cliffs. `bake_forest.gd` presses each one into the ground (`_bed_in`) and leaves out those that don't fit.
Snow lies on top and drifts against the foot, by the ground's height and slope that each rock carries. The ground is darker under trees (`map_forest.png`). The land's shape wasn't changed.

**Rebuild,** in this order, from the project folder (steps 1-5 only if the land or the sea changed):

1. `tools/the_drop/make_land.py`, `bake_land.gd`, `sample_track.gd`, `supports/make_supports.py`, `supports/bake_supports.gd`, `make_sea.py`, `bake_sea.gd`
2. `tower_view.gd -- 10 save=res://tools/the_drop/view_samples.json`: the views to keep free
3. `tools/the_drop/forest/make_rocks.gd` (headless): the rock meshes
4. `python tools/the_drop/forest/make_forest.py`: the fields, about half a minute. It needs `.godot/the_drop_sea/`, which `make_sea.py` leaves
5. `tools/the_drop/forest/bake_forest.gd` (headless): the places, about a minute. Then `--import`
6. `build_dressing.gd` (phase 7): the dressing keeps out of the same views
7. `tools/the_drop/forest/see_forest.gd` (since phase 9, with a window, about 15 minutes): what the game draws. Then `--import`. **Without it the game keeps drawing the old forest;** `check_forest.gd` says so
8. The checks: `check_forest.gd`, `check_clearance.gd`, `check_dressing.gd`, `tower_view.gd -- 10`

`recipes/the_drop_forest/fields/` (17 MB) is made by step 4, isn't needed by the game and is not in git (`.gitignore`).

**Clearance: 0 intrusions.** `check_clearance.gd` only looks at `MeshInstance3D` and counts 640 meshes, as in phase 4 (729 since phase 6): **it doesn't see the forest at all.** `check_forest.gd` tests the real triangles of the nearest
version of every tree and rock near the road (18,490 and 1,067) against the envelope, and once more with 0.6 m for swaying: 0 both times. It also puts one tree in the road and must find it. Without that,
a first version reported 0 because Jolt had run out of bodies (10,240 at most), so it now works in batches.

**Views.** The bake keeps trees out of the rays in `view_samples.json`, except groups within 110 m of the camera on a tenth of the lap.

- Tower, `tower_view.gd` every 10 m, eight heights each, in the picture and in the clear: 1,228 without trees, 1,157 with them (94 %). Since phase 6 the lowest height lies inside the hill and never counts, so compare with the numbers there. It is hidden completely only at 3,950 and 4,150-4,180.
- Sea from the race camera, 1,050-1,900: 99.4 % of the rays that reach it pass the trees.

**Drawing** (until phase 9, which changed it: see there). `DropForest` uses rendering server instances without nodes, by squares, in three sorts (`DropForestMap`): near the road and seen from it, all versions; deep or hidden behind the walls, the last two; far, only the flat one.
The size of the squares is a balance. **On D3D12 every MultiMesh takes at least 64 KB of video memory:** 19,500 small squares took about 1.3 GB, 4,900 large ones 0.4 GB but 1.2 ms more. Now it is 9,028.
A smaller tree changes version nearer, at the same size in the picture (`td_share` in `td_forest.gdshaderinc`); a tree of full size looks as approved.

**Quality settings,** followed at once: Low effects bring the versions nearer (x 0.7). Shadows of distant trees end at 700 m on Low and High (380 m until phase 9, but the large squares of that time carried them about as far); only Ultra draws them all, which nobody could tell apart in pictures.

**Frame time** (RTX 3080, 1080p, GPU, the game's default High shadows). **This machine's saved settings have shadows on Low**, so set `FTF_SHADOWS=1` for any bench or picture. Which setting the
earlier phases' times were taken on wasn't noted; probably Low too.

| | Without | With forest and rocks | Difference |
|---|---|---|---|
| Races of 45 s, four pairs in alternating order | 4.26, 4.24, 4.32, 4.30 ms | 6.62, 7.24, 6.22, 6.37 ms | +2.3 ms on average (1.9 to 3.0) |
| The same on Low shadows, before the squares were made larger | 3.86, 4.26, 4.00, 3.96 | 5.64, 5.92, 5.83, 5.68 | +1.7 |
| 13 fixed cameras, average | 3.89 | 6.17 | +2.3 (of that 0.7 shadows) |
| Densest, 6,000 | 3.96 | 8.01 | +4.1, the worst |
| 6,300 / 6,900 / start | 4.11 / 3.77 / 3.86 | 7.39 / 7.53 / 6.86 | +3.3 / +3.8 / +3.0 |
| Crest 1,120 | 4.06 | 4.64 | +0.6 |
| Foot 1,900 | 3.93 | 4.03 | +0.1 |
| Summit 5,700 | 4.10 | 4.96 | +0.9 |

The goal was +2 on average and +3 at worst, so this is over it. Drawing takes about 1.1 ms more on the processor in a race. No frame in the pairs was longer than 14 ms. A full race has one frame of 42-44 ms, with the forest hidden too.
To save more, look at rocks (about 0.5 ms), then at the third version of the trees.

**Loading, memory, size** (until phase 9, which lowered all three). Loading takes about 0.9 s longer: 0.48 s for the places file and 0.42 s to build. Video memory: +635 MB. On disk: about 10 MB for the game, and 17 MB of fields.

Trees and rocks keep off the tower's buildings and its yard, the large rocks off its whole hill: see phase 6.

**For phase 7** (done). Nothing of the land, forest, tower or supports stands over the walls or above the road up to 19 m; the dressing does since phase 7. Tall trees show over both walls at the start straight, 600-900, 6,000-6,300 and 6,900: high equipment there would hide them.

**For phase 8.**

- The trees' flat pictures and shadows on the ground follow the sun. The dark snow under trees (`forest_shade`, `forest_dark`) and the painted far forest don't. The painted forest was toned again in phase 8.
- Fog helps the change from flat trees to painted forest at 2,200-2,700 m. Looked at again in phase 8.

**Known faults.**

- Distant trees look paler and smoother than near ones. The change is gradual; no single tree was seen to jump in 64 frames in a row at 5,960, 2,560 and 4,980.
- Few or no tall trees at 2,000-2,600 on the right, 3,200-4,600 on the left, and at 3,900 and 5,400: the ground lies 22-37 m under the road there, or it is the bare ridge.
- The painted far forest is patchy from the air, and has no height.
- Rocks are coarse from less than about 5 m. No race camera comes that near.
- About half of the 857 shore boulders lie partly or wholly under water. They have no foam of their own.
- The sea's mirror picture has no forest in it.

### Phase 6: tower and supports

**The hill.** The tower's package no longer has ground of its own. Its oval of snow is gone from the model, and the land has the same hill instead, so it is drawn with `drop_ground.tres` like the rest.

- `tools/the_drop/tower/summit_hill.py` holds the hill the model was built on. `make_land.py` follows it to about 0.2 m under the buildings, then lets it run out into the mountain, with 15 crags (`crags` in `land_config.json`: x and y in the
  model's metres, size, height) and drifts against the walls. `footprint.png` says where the walls are. The land now reaches 514 m.
- Nearly all of the change is within 300 m of the tower. Small ones (99 % under 0.6 m) reach further, because the rivers and drifts are worked out again.
- No trees on the hill. Boulders and scree lie there, but no outcrops or ribs: on such round ground their snow skirts stood out like plinths.

**The model.** `patch_model.py` changes a copy of the film model, then the `building-assets` game steps run again. Position, look, materials and distances are as approved.

- The brace through the balcony: the ties between the two raking girders are gone. A concrete beam in the ground between their shoes takes the spread. Two galleries that ran into a girder moved beside it, and a stair that ended in it is a caged ladder.
- Red obstruction lights: on three roof masts, and at 165 m on corners. They are part of the mesh, with no light source, so they cost nothing. Windows and lights glow in the dark; in this level's daylight they are only just noticeable.
- No loose pieces in the game version (28,042 checked). `summit_tower.glb` went from 58.9 to 54.2 MB.
- Again: `bash tools/the_drop/tower/build_tower.sh <work folder>`, then `--import`. About 20 minutes. Needs Blender 5.0, `asset_experiments/building_03` and the skill. Only needed if `patch_model.py` changes.
  Run once from start to end: the same GLB to the byte, textures the same but for the bake's noise. **If `footprint.png` changes by even a pixel, the land changes in small ways all over the map:** then make the land and everything after it again.

**The supports.** `DropSupports` in `the_drop_city.tscn`. Each edge of the road is looked at by itself every 2 m, from its real underside:

| Gap under the edge | What is built | How much |
|---|---|---|
| Up to 0.12 m | nothing | |
| Up to 8 m | retaining wall with a white coping, pilasters, anchor plates and a snow bank | 6.6 km, both edges together |
| More | steel edge girder on concrete piers, abutments at its ends | 4.5 km, 162 piers, tallest 36.2 m |
| Low over the sea, 1,904-1,978 | sea wall with an ice foot | |

So the piers stand on far more of the lap than the five raised stretches: nearly all of 1,080-2,740, 3,040-4,120 and 4,210-5,270, mostly under the outer edge only, where the road is cut into a slope. Piers are 26 m apart with one open edge and 36 m with two.
A pier has one column per open edge and a crosshead that follows the road's bank and slope; with one column it runs into the hill. Tall single columns are strutted to the rock, pairs are braced. Three piers stand in the sea, on caissons with ice collars.

- Rebuild, after every `make_land.py`: `make_supports.py` (`WHERE=1` lists problems), then `bake_supports.gd`. `dump_road.gd` first, only if the track changes. All in `tools/the_drop/supports/`, numbers in `supports_report.json`.
- One material, `assets/supports/drop_supports.tres`. Its snow is drawn as the ground's and reads the ground's maps. **If `snow_*` in `drop_ground.gdshaderinc` changes, change it there too.**
- 45 pieces of 160 m, each near (to 420 m, casts shadows) and far (to 3,000 m, no shadows): 161,000 and 78,000 triangles.

**Clearance: no exception was needed.** The track's outer walls reach lower (2.13-2.65 m under the middle, in the banked frame) than the slab (1.9 m). The supports meet the road there, under the walls, and stay below the envelope's -2 m. `make_supports.py` also tests points 0.6 m apart
over every face against the same envelope: highest -2.01 m, none inside. An early version tested only corners and missed 5 places that `check_clearance.gd` found.

**Checks on the final content.** `check_clearance.gd`: 729 meshes, 0 intrusions. `check_forest.gd`: 0, and 0 with sway. Waves: PASS, least gap 0.365 m, as before. The supports don't come into that check: they stand in the water on purpose, with ice round them.
No tree or rock stands in a support; the nearest is 3.6 m away (measured once, in a script that isn't kept).

**Tower view:** 1,178 of the rays show the tower, 1,120 with trees (95 %). Phase 5's 1,228 and 1,157 had one height more: 40 m up, which is now inside the hill. Without it they were 1,177 and about 1,120. `tower_view.gd` now counts supports as in the way, and since phase 7 the track dressing too: 1,171 and 1,117.

**Cost** (RTX 3080, 1080p, GPU, High shadows):

| | Supports hidden | Shown |
|---|---|---|
| 15 fixed cameras, average of four rounds | 6.34 ms | 6.39 ms (+0.05, worst +0.12 at 2,300) |
| Races of 45 s, four pairs in alternating order | 6.25, 6.22, 6.41, 6.37 | 6.19, 6.39, 6.24, 6.24 (no difference) |

Video memory +31 MB, loading +0.11 s, 9.6 MB on disk. A full race with 8 ships on the final content finished without errors or warnings in the log: 6.27 ms, longest frame 46.1 ms (phase 5: 42-44). The pairs and fixed cameras were measured one rebuild earlier; only the land's finest shapes and a few trees moved since.

**For phase 7.**

- Keep equipment off the edge girders' outer face and the copings, or test it with `check_clearance.gd`. A walkway or pipes under the road fit between the piers.
- From the climb (2,400-3,500) players see the viaduct at 4,300-5,000 side on, and pass close below it at 3,300-3,600. Lights or signs there would be seen most.

**For phase 8.** The red lights and windows would show more in dimmer light. The supports' rime is on the faces that look into the wind (`wind`, 40 degrees as everywhere).

**Known faults.**

- On the right at 3,346-3,414 a slot of up to 0.3 m is left between the supports and the road's underside. It didn't show in any picture.
- Footings on sheer rock end in a slanted lower edge where the block goes into the face.
- The outcrops and ribs of phase 5 may show their pale skirts on other round ground too. Only the tower's hill was cleared of them.
- Race cameras rarely see the retaining walls or what is under the road: they are seen from across the valley, and from outside the track.

### Phase 7: track dressing

**What is there.** `DropDressing` in `the_drop_city.tscn`, three parts. Nothing in it has collision, and the track scene itself didn't change.

- `TrackDresser`: 6,877 pieces in 20 zones, placed by rules on a grid of bays, as on Utopia.
- `Landmarks`: start gantry, chequered boards, grid slots, three lattice bridges (2,240, 3,230, 3,480), countdown boards before five hard corners, six wind socks, and a lit orange panel over every pier of the viaduct (4,130-5,060), for the view from the climb.
- `WallSnow`: uneven snow on both wall tops, shaped on the real walls.

`TrackGreebles` was no option: it takes its road from `TrackRoadSegment` children, and this track is made of CSG shapes. So the rails are surveyed from the real road and walls, as on Utopia.

**Styles.** Service and hairpin are the shared styles, with the shared pieces repainted in the tower's white, orange-red and dark steel (`td_*.res`, copies; the shared ones are untouched). Their 20 m fins are left out, because they would hide trees and tower. Added: an insulated pipe along
one wall, cabinets, snow poles. *Service lit* has lamps, *sweep* is hairpin at twice the spacing for wide bends. *Frost*, *frost low* and *frost hairpin* are the colder set: heaters on the wall tops, pale lights in a quick row, little else.

| Lap metres | Zone | Style | Corner |
|---|---|---|---|
| 0-340 | start straight | service | |
| 340-600 | first hairpin | hairpin | left 135 degrees, radius 41 |
| 600-890 | forest bend | hairpin, mirrored | right 98, r 58 |
| 890-1,130 | crest | frost | |
| 1,130-1,800 | plunge | frost low | |
| 1,800-2,090 | foot | frost hairpin | left 121, r 43 |
| 2,090-2,690 | climb | service lit | wide right at 2,320-2,550 |
| 2,690-3,180 | valley bend | sweep | left 134, r 134 |
| 3,180-3,780 | under the viaduct | service lit | |
| 3,780-4,130 | cliff hairpin | hairpin, mirrored | right 213, r 36 |
| 4,130-4,660 | viaduct | service, mirrored | |
| 4,660-4,980 | ridge sweep | sweep | left 88, r 110 |
| 4,980-5,240 | esses left | sweep | left 63, r 78 |
| 5,240-5,510 | esses right | sweep, mirrored | right 101, r 74 |
| 5,510-5,610 | summit approach | frost | |
| 5,610-5,860 | summit hairpin | frost hairpin | left 157, r 28 |
| 5,860-6,040 | summit descent | frost hairpin, mirrored | right 55, r 72 |
| 6,040-6,280 | forest hairpin | hairpin | left 138, r 52 |
| 6,280-6,480 | north valley | hairpin, mirrored | right 77, r 63 |
| 6,480-7,100 | north straight | service | |

Chevrons are always on the outside wall. Ground pieces keep off the start line and the painted words and arrows (`KEEP_CLEAR`). The track has no boost pads; if it gets some, add them there.

**The road is creased.** Where it hardly bends, its mesh has triangles over 100 m long, and where it also banks they fold it: at 4,240-4,400 it lies up to 1.2 m beside any smooth frame. Pieces placed on rails alone floated or sank there.
So `DropDresser` (a child class of `UtopiaZoneDresser`, `assets/dressing/drop_dresser.gd`) sets every piece on the real triangles, and seams are made of eight parts across the road.

**Rebuild** (all in `tools/the_drop/dressing/`):

1. Only if the track's shape changes: `tools/utopia/survey_road.gd -- <track scene> <assets/dressing/drop_road_rails.scn> 33`, then `dump_surface.gd` (headless). The 33 is how far out it looks for the walls' outer faces; the default 45 hits the neighbouring stretch at 3,700.
2. `make_pieces.gd` (headless): pieces and their paint. Then `--import` if pieces are new.
3. `build_dressing.gd`, **with a window** (headless Godot loses MultiMesh places): styles, zones and everything else. It overwrites changes made in the editor. To try something, change a zone or style on `TrackDresser` and press Rebuild.
4. `check_dressing.gd`, **with a window** too.

After a change of the land or the tower's place: `view_samples.json` first (phase 5, step 2), then steps 3 and 4. The tower's place is also in `build_dressing.gd`.

**Checks on the final content.**

- `check_dressing.gd`: PASS. It tests the real triangles of every piece. Over the flat road 0 of 4,394 pieces up to 11.3 m, and 0 up to 13 m; the two pieces placed wrongly on purpose are both found. The highest ground piece is 0.29 m over the road.
  No piece reaches past 29.4 m sideways or 20.7 m up. None is within 2.5 m of the 24 cinematic cameras (whether one blocks their view wasn't checked).
- Trees, rocks and supports: `check_clearance.gd` 729 meshes, 0 intrusions; `check_forest.gd` 0, and 0 with sway. Both again with the space raised to 21 m, because the bridges reach over its 19 m: 0. That run was a few rebuilds earlier, with the same bridges. `check_forest.gd` leaves `DropDressing` out, or it would report every piece of it.
- Headroom: in a race the ships' highest point was 4.2 m over the road, so their camera is at about 8 m. The start gantry's lowest edge is 13.2 m, the bridges' 15.2 m.
- Tower, `tower_view.gd -- 10`, which now counts the dressing as in the way: 1,171 rays, 1,117 with trees (1,178 and 1,120 without the dressing). 17 pieces are left out to keep it so (`view_samples.json`, as for the trees).
- A full race with 8 ships to the finish: no errors or warnings, 6.26 ms GPU, longest frame 45.7 ms (phase 6: 46.1).
- Flicker: consecutive frames of a race at 60 fps, eight in a row looked at in three places (near 2,100, near 3,500 and before the start line). Nothing flickered or jumped.

**Cost** (RTX 3080, 1080p, High shadows, 2027-01-01):

| | Hidden | Shown |
|---|---|---|
| Races of 80 s, three pairs in alternating order, GPU | 6.45, 6.46, 6.43 ms | 6.33, 6.56, 6.40 ms (no difference) |
| The same, processor time for drawing | 2.21, 2.15, 2.21 ms | 2.33, 2.39, 2.40 ms (+0.18) |
| The same, draw calls | 1,654 | 1,824 (+170) |
| 17 fixed cameras, GPU average | 6.41 ms | 6.47 ms (+0.06, worst +0.13 at 3,500 and 4,300) |

The goal was +0.4 ms. Video memory +40 MB for 514 MultiMeshes, loading about +0.2 s, 3.3 MB on disk. The pairs, cameras and checks were all measured on the final content.
What keeps it cheap: one MultiMesh per piece and 200 m of lap whatever the zone, one material, a distance for each piece at which it stops being drawn (`FAR` in `make_pieces.gd`), and no shadows from anything flat.

**For phase 8.**

- The lights are only bright paint: they light nothing and don't follow the weather. In dimmer light the lamps (2,090-2,690, 3,180-3,780), heaters and viaduct panels would show much more. `UV2.x` of a piece is its brightness.
- Rime is painted on the faces that look into the wind (40 degrees, as everywhere); the wind socks point with it. `WIND` in `build_dressing.gd`, and the material.
- The snow on the walls has its own colour (`drop_wall_snow.tres`), toned again in phase 8.

**For phase 9.** If draw calls matter, `td_far` and the 200 m chunks are the first things to try. `drop_road_surface.scn` and `drop_road_rails.scn` (1.1 MB) are only for rebuilding; since phase 9 they are left out of exports.

**Known faults.**

- On folded road pieces still don't sit perfectly: kerbs up to 0.24 m above it at one end (6,210), wall pieces up to 0.27 m off the wall, a pipe saddle 0.6 m into it at 4,167. None of it showed in the pictures.
- In the plunge the heaters and wall snow hide 2.6 % of the sea that the race camera sees, 16 % at worst, at 1,890.
- The start gantry always shows five red lights. They don't follow the countdown.
- The two white posts beside the gantry belong to the track's own start line.
- Large plain grey stretches of wall are left where the snow is thin, most of all in tight corners close to the inner wall.
- Only looked at with the normal camera: not with Close, Nose or the widest views.

### Phase 8: weather and light

**What is there.** A clear, cold, sunny day with light snowfall, toned after the concept. `DropLighting` (`the_drop_lighting.tscn`) holds sun, sky and picture settings. The sun didn't move (232 / 25 degrees), so nothing that has its shadows painted in had to be made again.

Colours in the pictures, 0-255, race camera or a fixed view:

| | Before | Now | Concept |
|---|---|---|---|
| Sky, high / low | 79 100 127 / 117 139 160 | 36 80 117 / 69 119 154 | 47 78 100 / 90 138 174 |
| Sunlit snow on the tower's hill, from afar / nearby | 168 171 180 / not measured | 200 205 219 / 239 242 250 | 243 244 247 |
| Snow in the shade | 116 130 150 | 136 163 192 | |
| Tower's orange, from afar / nearby | 232 148 125 / not measured | 255 163 122 / 255 152 98 | 231 86 49 |
| The sun on the road at the crest, share pure white | 97 % | 0 | |
| The same on the start straight | 71 % | 21 % | |

**Settings and why.**

- **Own sky material,** `drop_sky_material.tres`. Before, the level used Utopia's. `UtopiaSkyController` writes its values into that material, so a track with its own sky should have its own file.
- No cloud heaps (`coverage` 0), only thin high ice cloud (`cirrus_amount` 0.43). Below 0.01 the sky shader leaves the heaps out, and with `god_ray_intensity` 0 the god rays aren't drawn. That is where the time saved comes from.
- The grey wash round the sun came from fog lit by the sun (`fog_sun_scatter` 0.3, now 0.03), fog over the sky (`fog_sky_affect`, now 0), a wide glow (`mie_*`, `halo_strength`) and a fixed bright band at the horizon (`sun_band`, now 0.05).
- **Shade** is lit by half the sky and half a fixed blue (`ambient_light_sky_contribution` 0.5, `ambient_light_color`). With only the sky, as before, `ambient_energy` does nothing at all.
- **Sun:** `sun_energy` 3.8, a whiter tint, and `light_specular` 0.05. The low value is for the road: frost makes it glossy, and the sun's mirror image was a white blob.
- **Picture:** AgX as everywhere, with `tonemap_agx_white` 2.5, `tonemap_agx_contrast` 1.22 and `adjustment_saturation` 1.25. They decide how white the snow is and how orange the tower. More than about 1.3 saturation makes the yellow stripes and the ships glaring.
- **Fog** 0.0001 and bluer: the mountains still fall back, and the tower stays clear.
- **Changed with the light:** the sea's `sky_share` (0.49, 0.62, 0.78), and the painted far forest (`forest_dark`, `forest_snow` in `far_land.tres`), which had become a dark blotch beside the pale flat trees. The snow on the walls (`snow_tint` in `drop_wall_snow.tres`, 0.98 to 0.84), which was flat pure white in the sun and now is as bright as the ground's. The shade under the trees, snow on the supports, windows, red lights, lamps and panels still fit and weren't touched.
- **The sea's mirror picture** ended at the far land's edge and was stretched outwards from there: a striped wedge behind the headland from the crest. The old haze hid it. Rays past the edge now meet no land (`drop_sea.gdshader`).

**Distant snow without patches.** The patches were noise of 1-2 m cells, cut off hard. `fine_far_snow` on a track's `TrackEnvironment` draws single flakes instead, in three layers round the camera that stream past with its speed. It is off by default and on here, for all snow weathers.

**Weathers.** All six were looked at from nine or ten places:

| Weather | File | Found |
|---|---|---|
| Snow, light, clear air (default) | `resources/weather/snow_the_drop.tres` | frost 0.4 to 0.35, fog 0.00016 to 0.0001 |
| Clear, light snow | the shared ones | good as they are |
| Snow, Blizzard, Mist | `weather/drop_snow_medium`, `drop_snow_heavy`, `drop_mist` | **the shared ones couldn't be raced here:** their height fog starts at the road's mean height (274 m) and hid everything at 1,600, the ship too. The level's own have none, and thinner fog |

Height fog depends only on how low a place is, not on how far away. So it suits no track with 480 m between its highest and lowest road. `FTF_WEATHER` only finds files in `resources/weather`, so the level's own can't be forced with it; the debug overlay cycles through them.

**Changes to shared files** (all off or the same by default):

- `shaders/env/precip_far.gdshader`, `scripts/env/weather_fx.gd`, `scripts/resources/track_environment.gd`: `fine_far_snow`.
- `scenes/tracks/utopia/sky/utopia_sky_common.gdshaderinc`: `sun_band`, 0.25 as before.

Checked on Utopia in medium snow and in clear weather, with the old files twice and the new ones once: the same pictures but for falling snow and the pulsing light strips, which also differ between two old runs.

**To change it,** open `the_drop_lighting.tscn`. Colours, sun and fog: `SkyController`. Shade, picture: `WorldEnvironment`. Glow, cloud shapes: the material. The sky's light on things follows about 60 frames late. After a change of `ambient_energy` or the sky's colour, set `sky_share` again.

**Checks on the final content.** `check_clearance.gd`: 729 meshes, 0 intrusions. `check_forest.gd`: 0, and 0 with sway. `check_dressing.gd`: PASS. `tower_view.gd -- 10`: 1,171 and 1,117, as before. A full race with 8 ships: all finish, no errors or warnings in the log, 5.72 ms GPU, longest frame 51.9 ms (phase 7: 45.7; a single frame). In 12 bursts of 16 frames from a race nothing flickered. All of this, and the cost, was measured before the last change, the colour of the wall snow; the pictures and a race of 75 s without errors came after it. The wave check wasn't needed: waves and `strength` didn't change, and the blizzard's 12 m/s is the strongest wind it covers.

**Cost** (RTX 3080, 1080p, High shadows). Races of 80 s, old against new in alternating order, GPU: 6.29, 6.38, 6.59 ms before, 5.85, 5.87, 5.88 ms now: **0.55 ms less**. Draw calls are the same. The flakes in a blizzard, races of 50 s, off against on: 6.93, 7.20 and 7.14, 7.29 ms, so about 0.15 ms. Not measured with fixed cameras.

**For phase 9.**

- The fix for the snow patches would help the other snowy tracks too (looked at on Utopia): one tick on their `TrackEnvironment`. That is for the user to decide.
- The menu picture of the track still shows the old light. Done in phase 9.

**Known faults.**

- The tower's orange is lighter than the concept's orange-red in full sun. Done in phase 9.
- The sun on the start straight still has a small pure white middle.
- In Mist and the shared light snow, fog over the sea ends in a visible edge against the clouds.
- The plain blue sky rises in steps of one brightness level; on a large screen faint bands may show.
- In the blizzard the tower is only a shadow from 700 m on.
- The flat trees are still a little greener and paler than the painted forest behind them.
- Not looked at with Close, Nose and the widest views, in HDR, or on a real screen by a person.

### Phase 9: finish

**Speed.** The level was compared with its state before this phase (5522acf), RTX 3080, 1080p, High shadows:

| | Before | Now |
|---|---|---|
| Races of 80 s, 8 ships, three pairs in alternating order, GPU | 6.04, 6.13, 5.99 ms | 5.48, 5.64, 5.46 ms (-0.53) |
| The same, processor time for drawing | 2.31, 2.46, 2.38 ms | 1.82, 1.83, 1.83 ms (-0.56) |
| The same, frame p50 / p95 | 8.0 / 11.7 ms | 6.6 / 10.1 ms |
| 36 fixed cameras, every 200 m, GPU / processor | 5.78 / 2.17 ms | 5.16 / 1.66 ms |
| Ten dense places (0, 1,120, 2,800, 2,900, 3,900, 5,900, 6,000, 6,300, 6,400, 6,900) | 6.85 / 2.48 ms | 6.16 / 1.81 ms |
| Of that, forest and rocks | 3.4 ms | 2.7 ms (goal +3) |
| The densest place, 6,000 | 7.50 / 2.44 ms | 6.48 / 1.60 ms |
| Draw calls there, picture + shadows | 1,372 + 965 | 662 + 1,335 |
| Video memory, exported game | 2,608 MB | 1,786 MB (Utopia: 1,274) |

Shadows have more draw calls than before, but lighter ones; the processor time still falls. The 36 cameras were measured before the film trees for the new cameras (below) were added; those are on a layer the race camera skips.

**Where the time was saved: trees that nobody sees.** `DropForest` used to draw 179,170 trees and 16,516 rocks, most of them behind a wall, a hill or other trees.
`tools/the_drop/forest/see_forest.gd` now looks from 24,977 places a player's camera can be in (every 2 m of the lap, seven across and up, all round, for both distances of versions), and from 11,164 where a camera after the finish can.
It writes which trees can be seen, in which version, into `drop_forest_drawn.res` (`DropForestDrawn`): 136,038 trees and 7,347 rocks. Trees that only the cameras after the finish see are on render layer 16,
which `DropForest` takes off the race camera. Shadows are thinned the same way from the sun. In pictures from the lap the only differences are single pixels in the leaves.

**Where the memory was saved.**

- Every MultiMesh takes at least 64 KB on D3D12, so 9,000 of them cost more than the trees in them. All squares now share a few empty MultiMeshes and read their trees from one picture (`td_places.gdshaderinc`). An instance stands at x = its first texel, and its box is moved back by as much.
- The tower's twelve textures are 2048 instead of 4096 (`process/size_limit` in their `.import` files; the PNGs didn't change). No difference in 71 pictures from the lap nor from 290 m away in the air. The cameras after the finish come nearer, about 200 m; its lettering is sharp there too, but that wasn't compared with the old textures.

**Possible, but visible, so not done:** near shadows of trees only to 132 m instead of 220 (-0.14 ms; seen at 1,500, 5,900 and 6,300).

**The single long frame** of 42-52 ms comes when the player crosses the finish line, and Utopia has it too (48.4 ms here, 47.9 there). It is shared game code, so nothing was changed: `ResultsScreen` builds the results page in that one frame (21 ms),
`RaceMode` hands the ship to the AI (6 ms), the recorder files the lap (3 ms), and the next physics step takes 14 ms. About 2 s later comes a second one of 20-28 ms, when the cameras take over. Building the page beforehand, or over a few frames, would remove most of it.
A bench that drives the player's ship also has one of 45 ms at the green light: that is the bench itself.

**Loading,** exported game, from choosing the track to the start of the countdown (4 s more to the green light):

| | The Drop before | The Drop now | Utopia |
|---|---|---|---|
| First start, no shaders compiled | 26.9 s | 23.6 and 27.5 s | 12.6 s |
| Later starts | 5.3 s | 4.5 and 4.7 s | 3.0 s |

In the first start 14.5 s are one frame in which 144 shader pipelines are compiled (Utopia 7.4 s for 96); the picture stands still. In the first lap after that no frame was longer than 18.4 ms. The graphics driver has a cache of its own that wasn't emptied, so the first start on another machine can take longer.

**Exported build.** Left out of all three presets now: `tools/the_drop/`, `recipes/`, `drop_road_surface.scn`, `drop_road_rails.scn` and `drop_forest_places.res`. The game loads none of them. A Windows build was raced for a lap in The Drop and started in Utopia: land, sea, ice, forest, supports, tower,
equipment, sky and snow are all there, no errors or warnings in the log. Size, the .exe and .pck together: 450 MB without this level (`main`), 879 MB before this phase, **680 MB now**. Linux and macOS weren't exported.

**Tower's orange.** `orange_tint` (0.38, 0.28, 0.55) in `m_summit_tower_a` to `_d.tres`, `drop_supports.tres` and `drop_dressing.tres` deepens the orange-red paint and nothing else (`td_orange.gdshaderinc`). In the sun it was 255 149 92 and is now 247 78 40 close by, 242 84 57 from afar; the concept has 231 86 49.
To undo it, set `orange_tint` to (1, 1, 1) in all six. Supports and equipment have the same paint, so they got the same setting.

**Menu picture.** `ui/menu/the_drop.jpg` is the plunge at 1,330 m. Made like the others: `{"name":"the_drop","d":1330,"settle":60}`, `FTF_SCALE=0`. (The table in `tools/menu/README.md` still says 2,000.)

**Cameras.**

- Close and Nose: looked at every 4 s of a lap, nothing in the way, no edge of the world.
- 180 degrees: the same. In tight left corners the camera cuts the track's own wall open beside the ship, and one sees the ground behind it. At that angle the nearest 0.3 m of the picture are several metres wide, so this is the camera's and will happen on other tracks too.
- **After the finish: trees, equipment or ground hide the ship in 32 of the 74 shots, in some of them completely.** They were baked before this scenery existed. A new bake, with the forest counted in, still has the ship hidden for a moment in 15 of 73; without those, 38 moving shots and 20 fixed spots are left
  (the fixed ones see 81 % of the lap; the flying ones 91-100 %). That belongs in `resources/track_cameras/test_circuit_7_live.tres`, which this phase wasn't allowed to change, so the file was handed to the lead. The forest is already worked out for both the old and the new cameras.
  `FTF_FOREST_SOLID=1` makes the camera baker see the trees: `FTF_FOREST_SOLID=1 TC_TRACK=test_circuit_7_live godot --path . -s res://tools/dev/track_camera_baker_boot.gd`. Run `see_forest.gd` after it.

**Quality settings,** a lap with 8 ships each:

| | GPU | Frame p50 / p95 | Video memory |
|---|---|---|---|
| Low (900 lines) | 3.71 ms | 4.8 / 9.9 ms | 1,211 MB |
| Standard, 1080p | 5.5 ms | 6.5 / 10.2 ms | 1,527 MB |
| High, at 3840 x 2130 | 14.75 ms | 15.3 / 19.0 ms | 2,866 MB |

The level holds together on all three.

**Checks on the final content.** `check_clearance.gd`: 729 meshes, 0 intrusions. `check_forest.gd`: 0, and 0 with sway; it now also says whether the drawn forest was made from the present places. `check_dressing.gd`: PASS. `tower_view.gd -- 10`: 1,171 and 1,117. Wave check: PASS, least gap 0.365 m.
Two full races with 8 ships: all finish, no errors or warnings, 5.36 and 5.28 ms GPU, 47.6 and 46.8 ms in the frame at the finish.
Both also had frames of 0.2 to 2.9 s (three and one), always in a frame whose number divides by 300. There `RaceMode` prints the order of the race, and `print` writes to the log file at once. The disks of this machine were stalling at that time:
the same small writes without the game took up to 3.9 s. Ten earlier races of this phase, one of them in Utopia, had none. It is shared code, in exported builds too, so a player with a busy disk can get it on any track.

**Done after phase 9, on the user's word:** the new cameras after the finish are in place (a full race: the view was blocked for 1.7 of 150 s); `fine_far_snow` is on for Utopia, the only other track with weather; the position print in `RaceMode` runs in debug builds only.

**Done 2027-01-02, for all tracks except the lights**

- `LoadingScreen` covers every race while it loads. `RaceLauncher` loads the files piece by piece and draws the track once behind it, in three steps.
- Exports prepare the shaders (`shader_baker`, Windows and Linux). Exported, from choosing The Drop to the countdown, with nothing cached on the computer: 13.4 s clear, 17.5 s storm, the longest still picture 3.2 and 4.7 s. Later starts: about 5.3 s.
- The frame at the finish: 47 to 17 ms here, 48 to 18 ms in Utopia. What took longest was the trained line, read from the disk just then; it is loaded beforehand now, and the results page is built in the two frames after.
- `StartLights` (`the_drop_city.tscn`) follows the countdown: red from the outside in, green on GO. The gantry's piece has no lamps of its own any more, and the countdown's digits moved up so they don't cover them.
- `ai_race_probe`: same checksums before and after, here and in Utopia.

**Open after phase 9**

- "What is left out" in `docs/EXPORTING.md` and the table in `tools/menu/README.md` don't know the changes of this phase.
- Large plain grey stretches of wall; few tall trees at 2,000-2,600 on the right and 3,200-4,600 on the left.
- In Mist, and in the shared light snow, fog over the sea ends in a visible edge.
- Not tested: a GTX 1080 Ti or any card but the RTX 3080, HDR, the Linux and macOS builds, a person driving. With free cameras outside the lap (the editor, debug views) trees are missing: only what the game's cameras can see is drawn.
