# Art pass: from gray box to finished assets

This is the pipeline for replacing the gray box scenery with modelled, textured and shaded assets. **Hairpin Alley, Utopia and Swoopy are fully converted.** The Drop is set up but has only its track so far: [its gray box starts in Maya](#the-drop-gray-boxing-from-the-track).

Greebles are handled apart from the levels: they are one library shared by every level (and future ones), and where they go is level editing in Godot (the Track Builder's zones). See [Greebles](#greebles).

## The idea

* Every gray box asset (a building, a hairpin tower, a sky-bridge) becomes **its own scene** in the repo, with its pivot at the origin and at true size.
* A **layout scene** per level instances those scenes. It holds every transform, and it is now the source of truth for placement. The gray box builders no longer generate converted districts.
* An **export** writes everything Maya needs to `D:\03_projects\FTF_MPJ\data\level_assets\<level>\`, outside the repo: a glTF guide per asset, the track baked as a mesh, and a JSON of every placement.
* You model against the guide, bring the result back into the asset's own scene, and the level picks it up wherever that asset is placed.

## In the repo

```
scenes/tracks/<level folder>/                  hairpin_alley, utopia, swoopy
  <level>_layout.tscn                          one group per district, one instance per placement
  assets/<district>/<id>/<id>.tscn             the asset scene
  assets/<district>/<id>/<your art>.fbx|.glb   your finished model + textures go here
tools/art_pass/
  art_levels.gd            per-level settings (which districts, how they group, output folder)
  bake_assets.gd           one-time: district -> asset scenes + layout
  export_level_assets.gd   re-runnable: layout -> guides, track mesh, JSON
  export_greebles.gd       re-runnable: the shared greeble library -> guides, JSON
  prototype_scatter.gd     draws a few prototype scenes many times (Hairpin's background city, Swoopy's city)
  blender/glb_to_fbx.py    batch glTF -> FBX (or back) for Maya
  maya/ftf_level_import.py builds the whole level in Maya from the JSON
  maya/ftf_greybox.py      checks and exports a gray box made in Maya
  import_greybox.gd        re-runnable: that export -> asset scenes + layout
```

### Asset scenes

```
hp_frontage_L_B000          Node3D at the pivot (metadata: id, district, tier, gray box size, source nodes)
  Greybox                   the original gray box meshes, positioned relative to the pivot
```

Inside it you are free to add anything: mesh instances, lights, decals, sub-scenes. When your art is in, **hide `Greybox`** (or delete it). The exporter treats a hidden `Greybox`, or a missing one with other meshes in its place, as "has art".

Assets that came with lights have a `Lights` node next to `Greybox` (tunnels have their ceiling lights, corner signs their coloured spill light). Lights are not hidden with the gray box; keep, move or replace them.

### Conventions

| | |
|---|---|
| Units | metres. The FBX guides carry their units, so they arrive at true size in a cm or m Maya scene. |
| Up | +Y |
| Front | −Z faces the road. Over-the-road assets (sky-bridges) have +X along the direction of travel. |
| Pivot | centre of the footprint, at the lowest point |
| Rotation | yaw only, snapped to the asset's main box, so the guide is axis-aligned in Maya |
| Scale | always 1 in the layout. Size lives in the geometry. |

### IDs

`<level>_<district>_<name>`, built from the gray box node names so they stay stable. The level prefixes are `hp` (Hairpin Alley), `ut` (Utopia) and `sw` (Swoopy). Hairpin's:

* `hp_landmarks_Pin00` .. `Pin03`: the four hairpin towers
* `hp_frontage_L_B000`: left-side building 0 (podium, tower, ad screen, beacon)
* `hp_frontage_R_B012`: right side
* `hp_frontage_O_SkyBridge04`, `hp_frontage_O_Cantilever02`: oversailing floors and bridges
* `hp_tunnels_GateTunnel` .. `hp_tunnels_HomeBore`: a whole tunnel, with its bore, ribs, neon lines, portals and signs, the megablock it is cut through, and its lights
* `hp_signs_Corner03_L140`: a corner's arrow billboard, plus its approach gantry (corners over 90°) and spill light
* `hp_ground_Street`: the street plane; `hp_ground_Pylon00` ..: the deck pylons with their caps
* `hp_lights_DeckLight`: **one** scene, placed 146 times (`hp_lights_DeckLight_L000` ..)
* `hp_infill_CoreLow` .. `hp_infill_TowerTall`: the eight background city prototypes (below)

Tiers: `hero` (one-offs, modelled individually), `family` (many similar assets that will share archetypes), `prototype` (one model drawn many times) and `env` (water, ground and cloud planes, which are shaders more than models).

### Shared scenes

The deck lights and the city prototypes are scenes placed many times. Each placement has its own id in the layout and the JSON (`hp_lights_DeckLight_L012`, `hp_infill_CoreMid_0143`), and its `source` is the scene's id. Change the scene once and every placement follows.

### The background city

The 611 blocks behind the frontage are drawn by a `PrototypeScatter` (`Infill/BackgroundCity` in the layout) from eight prototype scenes. Each block is a placement that **stretches** its prototype to the block's own footprint and height, so the skyline and the clearance from the track stay exactly as they were.

| Prototype | Blocks | Size (long × high × short, m) | Stretch: footprint / height |
|---|---|---|---|
| `CoreLow` | 37 | 72 × 28 × 64 | 0.51–1.11 / 0.68–1.16 |
| `CoreMid` | 72 | 73 × 40 × 64 | 0.52–1.10 / 0.82–1.26 |
| `CoreHigh` | 101 | 73 × 74 × 65 | 0.50–1.09 / 0.68–1.59 |
| `SkylineLow` | 201 | 128 × 27 × 114 | 0.84–1.09 / 0.93–1.18 |
| `SkylineMid` | 152 | 132 × 38 × 115 | 0.84–1.06 / 0.86–1.31 |
| `SkylineHigh` | 8 | 124 × 58 × 118 | 0.90–1.08 / 0.86–1.11 |
| `TowerShort` | 14 | 45 × 36 × 43 | 0.88–1.06 / 0.57–1.60 |
| `TowerTall` | 26 | 75 × 136 × 66 | 0.45–1.07 / 0.89–1.28 |

* **Core** blocks are the dense inner grid (60–80 m), **Skyline** the outer ring (105–140 m), and **Tower** the ones with the taller night-windows-tower material. Each prototype scene stores its ranges (`ftf_stretch_min` / `ftf_stretch_max` metadata).
* The low end of the footprint stretch (about 0.5) comes from blocks the gray box shrank to fit between passes of the track.
* Model prototypes so they survive stretching: windows and floors from a world-space or tiling shader (as the gray box does), and details that tolerate ±30%.
* Every mesh inside a prototype becomes one MultiMesh per chunk. Lights inside prototypes are ignored, and per-instance shader parameters aren't available.
* To change the classes (more prototypes, different breaks), edit the `infill` classes in `art_levels.gd`. The district is already baked, so re-baking needs the old gray box scene from git history.

## Outside the repo

```
D:\03_projects\FTF_MPJ\data\level_assets\<level>\      hairpin_alley, utopia, swoopy
  <level>_assets.json                          every asset: id, tier, scene, world matrix, size, track position
  _track\<level>_track.glb|.fbx                road, walls, start posts baked from the CSG, world space
  _track\<level>_guides.glb|.fbx               the clearance envelope and an arrow every 100 m of the lap
  <district>\<id>\<id>_guide.glb|.fbx          the asset's gray box, at the origin
  <district>\<id>\<id>.ma|.mb|_art.fbx         your Maya work (optional; the level importer prefers it)
```

Guides carry one plain material per gray box material, named after it (`night_windows`, `night_windows_tower`, `night_screen`, `beacon_red`, `neon_cyan`, ...), so you can see which parts were glass, screens or neon.

Each placement in the JSON:

```json
{
  "id": "hp_frontage_O_SkyBridge00",
  "source": "hp_frontage_O_SkyBridge00",
  "district": "frontage",
  "tier": "family",
  "kind": "mesh",
  "scene": "res://scenes/tracks/hairpin_alley/assets/frontage/hp_frontage_O_SkyBridge00/hp_frontage_O_SkyBridge00.tscn",
  "matrix": [16 floats],
  "translate": [-237.95, 70.17, 38.66],
  "rotate_y_deg": -162.04,
  "scale": [1.0, 1.0, 1.0],
  "greybox_size": [12.25, 7.0, 112.0],
  "lights": 0,
  "track_d": 237.8,
  "track_lat": 0.0,
  "has_art": false,
  "guide": "frontage/hp_frontage_O_SkyBridge00/hp_frontage_O_SkyBridge00_guide.glb"
}
```

`matrix` is X axis, Y axis, Z axis, translation (four floats each), in metres. That is the order Maya's `xform -matrix` takes. Note that `xform -matrix` reads translation in Maya's internal unit (cm) whatever the scene's working unit, so multiply the last row by 100 (the level importer does). `track_d` is the distance along the lap and `track_lat` the sideways offset (+ = right of travel), so you can find the asset while driving.

`source` is the scene's id (it differs from `id` for shared scenes). `kind` is `mesh`, `light` for a light-only asset with no guide, or `assembly` (below). `scale` is 1 except for stretched city blocks. Guides are stored per source, so the 611 city blocks share eight guides.

An assembly has a guide only for what isn't a component (Hairpin's tunnel walls). It lists its components as `parts`, each with its matrix in the assembly's own space, and the file ends with a `components` summary (id, guide, size, placements). `params` holds a placement's colour, arrow direction and ad pattern where the component has them:

```json
{
	"id": "sw_piers_Monolith_0040",
	"kind": "assembly",
	"matrix": [16 floats],
	"parts": [
		{"id": "PierHead_01", "source": "sw_kit_PierHead", "district": "kit", "tier": "component",
		 "scene": "res://scenes/tracks/swoopy/assets/kit/sw_kit_PierHead/sw_kit_PierHead.tscn",
		 "matrix": [16 floats], "params": {}, "has_art": false, "guide": "kit/sw_kit_PierHead/sw_kit_PierHead_guide.glb"}
	]
}
```

## Commands

Godot must run with a window (not `--headless`): the night screens' per-instance shader parameters and the CSG track bake need a real renderer.

```
godot --path . -s res://tools/art_pass/export_level_assets.gd -- <level> [--out <dir>] [--no-track]
godot --path . -s res://tools/art_pass/bake_assets.gd -- <level> <district> [...] [--force]
godot --headless --path . -s res://tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_6_live.tscn HairpinCity
godot --headless --path . -s res://tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_3_live.tscn UtopiaCity
godot --headless --path . -s res://tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_5_live.tscn SwoopyCity
```

`<level>` is `hairpin_alley`, `utopia`, `swoopy` or `the_drop`.

* **Export** any time: after moving something in the layout, after adding art, or to refresh the JSON.
* **Bake** once per district. It refuses to overwrite an existing asset scene unless you pass `--force`, which would throw away your work in that scene. To bake a district it has to be listed in `art_levels.gd` and its gray box district scene must still exist. After baking, add the district to `FROZEN` in the level's build script and swap the district instance in `<level>_city.tscn` for the layout (done for all three levels).
* **Grouping:** under the `child` rule, each child of the district root is one asset. `split` breaks a named container into one asset per child (`"Flanks": {}`), per grandchild (`"Fabric/*": {}`), or per name stem (`"Pylons": {"by": "stem"}` with `rename` {`Cap` → `Pylon`}). Split assets are named `<Container>_<child>`, or just `<child>` with `"bare": true`. A `prototypes` district turns its plain mesh children (ground, river) into ordinary assets.
* **Clearance** must still report 0 intrusions after your art goes in: nothing within ±31 m of the centreline sideways, from −2 to +19 m above the road, measured in the banked track frame.

## Bringing art back

1. Model in Maya at the origin: in the level scene, select any placement and press **Edit** (below). Save, then press **Back**, and every placement of that asset shows your model.
2. From that same asset file, export FBX or glTF with textures into `scenes/tracks/<level>/assets/<district>/<id>/`.
3. Open `<id>.tscn`, instance your model under the root, hide `Greybox`, add lights or anything else you want.
4. Every placement of that asset in the layout updates.

Nothing is moved by hand at any step: every asset file stays at the origin, and the layout in Godot holds where each placement goes.

For families: make an archetype scene (for example `assets/frontage/_archetypes/podium_tower_a.tscn`), then replace the contents of each member's scene with an instance of it, or make the member an inherited scene. Each placement keeps its own ID and scene, so any single one can still become special.

## Hairpin Alley, converted

| District | Scenes | Placements | Notes |
|---|---|---|---|
| landmarks | 4 | 4 | hairpin towers |
| frontage | 117 | 117 | 102 buildings, 8 sky-bridges, 7 cantilevers |
| tunnels | 7 | 7 | each with its megablock and 9–11 lights (69 in all) |
| signs | 14 | 14 | 13 carry a spill light |
| ground | 141 | 141 | street plane + 140 pylons |
| lights | 1 | 146 | deck lights |
| infill | 8 | 611 | background city prototypes |

* Everything sits where it was: all 1,370 meshes and 228 lights within 1 mm, and all 611 city blocks within 0.03 mm, with the same materials, light settings and screen parameters.
* Clearance: 1,370 meshes checked, 0 intrusions.
* `build_hairpin.gd` no longer generates any district. It still rebuilds the city scene (layout + track dressing) and the lighting.
* **Tunnel walls fixed along the way:** the gray box kit named each swept mesh after its part (`wall_l`, `ceiling`, `neon_l`) but not its tunnel. All seven tunnels wrote the same five files, so only HomeBore had walls, a ceiling and neon lines, and the other tunnels drew HomeBore's, stacked seven times. The kit now includes the group names (`gen_tunnels_gate_tunnel_bore_wall_l`), and every tunnel has its own.
* The **core spire** the Hairpin README describes was never built: its placement check rejects the spot and the group is empty. It isn't in the layout.

### The component kit

The frontage, pylons, corner signs and tunnels were 278 one-off assets made of over 1,200 stretched cubes. They are now **assemblies** of 28 components, `scenes/tracks/hairpin_alley/assets/kit/hp_kit_<Name>/`, placed 641 times at scale 1. It works like [Swoopy's kit](#the-component-kit-1): an assembly's `Greybox` holds kit instances, and a component is an ordinary asset scene (tier `component`).

* **Sizes are fixed; height is taken up by sinking.** A building keeps its roof where it was and its foot goes into the street. A tower sinks into its podium, and legs and pylons into the street. So model from the top down, and put nothing that matters at the bottom or at "road level": the deck is 16–55 m above the street and every placement sinks by a different amount.
* **Buildings face the road.** Their components have +X along the street, −Z toward the road and the origin on the roof centre. Lot lengths snap to six sizes, so alleys are up to 10 m wider or narrower than before, and lots are 60 m deep (30 m where the old lot was under 45 m).
* **Megablocks are cut into even 34 m slices** (they were 26–42 m). What stands on a tunnel roof can't sink, so the roof slice comes in three heights.
* **Colour is per placement.** Components with neon or a screen carry `tools/art_pass/kit_params.gd`: `color`, `arrow` (−1 left, +1 right, 0 an ad) and `pattern_seed`, passed to the shaders as instance parameters. Neon inside a component uses `materials/neon_instance.tres`; black switches it off, which is how a tower goes without its roof line.
* **Kept as they were:** the tunnel walls, ceilings and neon lines (swept along the track, still meshes in each tunnel's `Greybox` next to the components), every `Lights` node, the street, and the four landmark towers.

| Component | Placed | Size (m) | What it is |
|---|---|---|---|
| `CornerBlock`, `CornerBlockTall` | 35, 14 | 22 × 24, 170 tall | the small blocks inside tight corners |
| `Podium30` / `45` / `60` / `75` / `100` / `120` | 8 / 9 / 5 / 15 / 5 / 4 | that long, 60 deep, 120 tall | lot podiums |
| `Podium60Shallow`, `Podium120Shallow` | 4, 3 | 30 deep | lots squeezed by another pass of the track |
| `TowerSlim`, `TowerSquare`, `TowerSlab` | 1, 14, 4 | 20 × 50, 45 × 45, 85 × 45; 140 tall | towers on the podiums, with a neon roof line |
| `BladeSign` | 10 | 1 × 20 × 4 | vertical neon sign on a facade |
| `AdScreen16`, `AdScreen28` | 4, 6 | 16 × 8, 28 × 14 | ad screens on a facade |
| `SkyBridge`, `Cantilever` | 8, 7 | 112 × 7 × 12; 24 × 28 × 30 | what oversails the road |
| `Pylon` | 140 | 44 m cap, 130 m shaft | deck pylon |
| `BillboardLarge`, `BillboardSmall` | 7, 6 | 60 × 20, 46 × 16 screens | corner arrow boards on 110 m legs |
| `ArrowGantry` | 7 | 82 wide | arrow gantry before the big corners |
| `TunnelRib` | 133 | 80 wide, 46 m columns | rib with its light strip |
| `TunnelPortal` | 14 | 110 × 20 × 5 | portal frame, neon line and sign |
| `MegaSide` | 108 | 32 × 130 × 34 | megablock slice beside a tunnel |
| `MegaRoof40` / `80` / `130` | 17 / 21 / 32 | 96 wide, 34 long | megablock slice on a tunnel roof |

`tools/hairpin/build_hairpin_kit.gd` generated all of it from `tools/hairpin/hairpin_greybox.json`, a snapshot of every gray box cube before the change. **It overwrites the kit scenes and the assembly scenes**; `--no-kit` leaves the components (your art) alone and only re-assembles.

Checks: clearance 745 meshes, 0 intrusions. From 24 points round the lap on an RTX 3080: 2,233 draw calls on average (2,035 before), the same 0.88 M triangles, 3.5 ms a frame (3.4 before).

## Utopia, converted

Utopia's districts are set pieces, so most stay whole (`hero`): the Gate, the Atrium tunnel, the hairpin Pivot, the Halo, the megastructures. Rows of similar things are split into one asset each (`family`): flanking buildings, canyon walls, sky-bridges, portals, pylons, towers, and the radial city's buildings.

| District | Scenes | Notes |
|---|---|---|
| concourse | 13 | Gate, Rings, Promenade, BayFront; 7 north facade blocks and 2 sky-bridges |
| terraces | 5 | TerraceHill, WaterArches; 3 bay towers |
| skyway | 28 | CrestFrame; 11 pylons (with their caps), 2 sky arches, 5 outer needles, 9 quay blocks |
| canyon | 18 | Atrium (the tunnel and its mass), 2 exit towers; 10 walls, 5 sky-bridges |
| corner | 7 | Dome, Stoa; 5 backdrop blocks |
| arcade | 14 | Arcade (the arches), PilotisHall; 12 flanking blocks |
| hairpin | 2 | Pivot, Circus |
| northloop | 9 | Core, Halo; 7 outer terraces |
| spirerun | 13 | 4 portals, 9 flanking blocks |
| viaduct | 11 | ThroughBuilding; 7 pylons, 3 companion towers |
| spiral | 3 | Drum, CrestBeacons, PlungePortal |
| eastsweep | 7 | Crescent, SeaColonnade, SeaRing, Lighthouse; 3 sea towers |
| base | 111 | the Spire, the Water (`env`), 102 city buildings (`ut_base_Fabric_T003`, `_C025`, `_R080`), 7 far islands |
| mega | 5 | ContinuousMonument, Arcology, TwinTowers, SeaArch, Needles |

246 scenes and placements: 32 hero, 213 family, 1 env. A further 47 `kit` scenes hold the components that 223 of them are assembled from. IDs look like `ut_concourse_Gate`, `ut_arcade_Flanks_N03`, `ut_skyway_Pylons_Pylon04`.

### The component kit

Utopia's 213 family assets and 10 of its set pieces used to be stretched unit cubes and cylinders, each scene its own thing to model. They are now **assemblies** of 47 components, `scenes/tracks/utopia/assets/kit/ut_kit_<Name>/`, placed 727 times, every placement at scale 1. Assemblies and components work as in Swoopy's kit, below.

* **Origin at the top, foot sinks.** A component has one fixed height. Its top sits where the old piece's top was and the rest goes into the water, the ground or the podium under it. Don't model anything important at the bottom of a tower, block, bar or pylon shaft.
* **Three stand on their base instead:** the facade blocks and `BayPavilion` (origin at the foot), and the arches (origin at the centre of the springing line, on the water). `PylonHead` has its origin at its centre and tilts with the banked road; the shaft under it is vertical.
* **Some pieces stay the asset's own.** `ut_northloop_Core` keeps its podium and loop bridge, `ut_spiral_CrestBeacons` its diagonal link, `ut_terraces_TerraceHill` its crown tower. They export as that asset's guide and come into Maya as `<id>_own`, next to the components.
* **Left whole (22 set pieces and the water):** Gate, Rings, Promenade, Atrium, Dome, Stoa, PilotisHall, Pivot, Halo, ThroughBuilding, Drum, PlungePortal, Crescent, SeaColonnade, SeaRing, Lighthouse, Spire and the five megastructures. Their rows of thin columns, fins and ribs are for arraying in Maya.

| Component | Placed | Size (m) | What it is |
|---|---|---|---|
| `NeedleSmall` / `Medium` / `Large` | 4 / 3 / 3 | pod 35, 48, 66 wide; 186, 245, 360 tall | tapered shaft, pod and spike |
| `RoundTower`, `RoundTowerWide` | 6, 1 | 34 and 50 across | round shaft with a band 70 m below the roof and a cap |
| `SlabTower` | 4 | 48 × 22, 364 tall | thin slab with a fin up one end and a glazing strip |
| `TieredTower`, `TieredTowerWide` | 1, 2 | 44 and 58 square | three stacked tiers; the lowest sinks |
| `CityPodium` | 10 | 74 × 40 × 74 | base of a city tower |
| `CityTowerShaft`, `Disc`, `Stepped` | 3, 3, 4 | 340, 180, 290 tall | the three towers that stand in a podium |
| `FlankBlockTall`, `FlankBlock`, `FlankBlockLow` | 6, 16, 9 | 42 × 48, and 290, 190, 90 tall | canyon walls, arcade and spire-run flanks |
| `BackdropBlock`, `QuayBlock` | 5, 9 | 50 × 220 × 60, 30 × 80 × 50 | the corner's backdrop, the skyway's inner quay |
| `TerraceBlock` | 7 | 22 × 80 × 92 | three steps, 12 m apart |
| `FacadeBlockLow` / `Mid` / `High` | 2 / 3 / 2 | 70 × 52, slab 80, 105, 135 | podium, columns, lobby, slab, cornice and crown |
| `SkyBridgeSpan` | 16 | 66 × 8 × 12 | one span; a bridge is one to three, ends inside what it joins |
| `PylonShaft`, `PylonHead` | 18, 18 | 20 × 135 × 8, 44 × 4 × 10 | skyway and viaduct pylons |
| `Portal` | 4 | 96 wide, 110 tall | two piers, lintel and glow strip |
| `SkyArch`, `WaterArch` | 2, 3 | 154 × 180, 134 × 104 | arches over the track |
| `ArcadeBay` | 5 | 134 wide | an arch on two piers; the piers sink |
| `TerraceStepHigh` / `Mid` / `Low` | 68 / 73 / 80 | 94 deep; 68, 74, 80 long | the stepped cells of the radial city |
| `CourtBar70` to `CourtBar209` | 198 in all | 18 × 80, six lengths | the bars round a courtyard cell |
| `AccentSquare`, `AccentRound` | 6, 8 | 30 square, 32 across, 200 tall | corner tower of a courtyard cell |
| `IslandBase`, `FarTowerSquare`, `Slab`, `Wide`, `Round` | 7, 14, 13, 9, 24 | base 520 across; towers 260 tall | the seven far islands |
| `BayPavilion` | 4 | 70 × 70 × 40 | pavilion, canopy and mast |
| `CircusBay` | 9 | 30 × 80 × 26 | the ring of bays round the hairpin |
| `HillTier` | 45 | 26 × 100 × 42 | one bay of TerraceHill, with its lip |

What changed in the look: towers come in the kit's widths; a round tower's band sits a fixed distance below its roof; flank blocks are all 42 × 48 m; city steps and court bars come in fixed lengths, which leaves joints of up to 6 m between some; all court cells are the light tone; north facades have three slab heights; both sky arches, the three water arches and the five arcade arches each share one size (the largest, so nothing comes closer to the road); every bay pavilion has a canopy.

`tools/utopia/build_utopia_kit.gd` generated the kit and the assemblies from `tools/utopia/utopia_greybox.json`, a snapshot of the gray box as it was. **It overwrites the kit scenes and the assembly scenes**; once art is in, run it with `-- --no-kit` to leave the components alone.

## Swoopy, converted

Every Swoopy district was one container of pieces, so each piece is its own asset, named after the piece (`bare`): `sw_piers_Trestle_2124`, `sw_overhead_Gallery_0295`, `sw_spires_Spire_Orb`. The number in a name is usually its distance along the lap.

| District | Scenes | Placements | Notes |
|---|---|---|---|
| deck | 21 | 21 | girder segments under the road |
| piers | 75 | 75 | Monolith, Split and Trestle supports; assemblies |
| webs | 81 | 81 | truss links between supports, with their hung platforms; assemblies |
| overhead | 16 | 16 | Gallery, Upperdeck, Catwalks and Towers clusters; assemblies |
| platforms | 6 | 6 | 5 service decks, the start stands; assemblies |
| needles | 11 | 11 | `hero`; assemblies |
| kit | 41 | 2,940 | the components those 189 assemblies are built from |
| spires | 8 | 8 | the megastructures, `hero` |
| clouds | 2 | 2 | the two cloud-sea planes, `env` |
| city | 17 | 11,887 | ground and river (`env`), and 15 prototypes for 11,885 blocks |

The city works like Hairpin's background city: a `PrototypeScatter` (`City/Blocks` in the layout) stretches 15 prototype scenes over the old blocks. The blocks sit on a grid of 27 m lots, so footprints barely stretch; the classes split them by footprint and height. `A_` blocks use the `city_a` material, which has the towers; `B_` blocks use `city_b`.

| Prototype | Blocks | Size (long × high × short, m) | Stretch: footprint / height |
|---|---|---|---|
| `A_LotLow` | 2,063 | 27 × 23 × 27 | 1.00 / 0.44–1.30 |
| `A_LotMid` | 1,998 | 27 × 39 × 27 | 1.00 / 0.78–1.56 |
| `A_LotTall` | 392 | 28 × 87 × 24 | 0.73–1.27 / 0.70–1.39 |
| `A_LotTower` | 155 | 28 × 142 × 24 | 0.73–1.26 / 0.85–1.62 |
| `A_BarLow` | 575 | 54 × 23 × 27 | 1.00 / 0.50–1.30 |
| `A_BarMid` | 559 | 54 × 38 × 27 | 1.00 / 0.79–1.57 |
| `A_BarTall` | 82 | 38 × 97 × 32 | 0.93–1.44 / 0.63–2.23 |
| `A_BlockLow` | 320 | 54 × 23 × 54 | 1.00 / 0.48–1.33 |
| `A_BlockMid` | 272 | 54 × 38 × 54 | 1.00 / 0.79–1.64 |
| `B_LotLow` | 1,746 | 27 × 23 × 27 | 1.00 / 0.44–1.30 |
| `B_LotMid` | 1,653 | 27 × 38 × 27 | 1.00 / 0.79–1.64 |
| `B_BarLow` | 500 | 54 × 23 × 27 | 1.00 / 0.47–1.30 |
| `B_BarMid` | 487 | 54 × 38 × 27 | 1.00 / 0.79–1.57 |
| `B_BlockLow` | 872 | 54 × 18 × 54 | 1.00 / 0.57–1.71 |
| `B_BlockMid` | 211 | 54 × 38 × 54 | 1.00 / 0.80–1.53 |

* Lot = one 27 m lot, Bar = two (54 × 27), Block = four (54 × 54). Low is up to 30 m tall, Mid up to 60 m, Tall up to 120 m, Tower above.
* Chunks are 2,000 m (Hairpin's are 600 m), so the 16 km city costs about as many draw calls as the old 118 tiles: 65 to 120 more per frame (about 5%) from the spots measured.
* Clouds are drawn by their shader, so their guides are plain planes.

### The component kit

The supports, webs, overhead clusters, platforms and needles used to be 189 one-off meshes. They are now **assemblies** of 41 components, `scenes/tracks/swoopy/assets/kit/sw_kit_<Name>/`, every placement at scale 1. Model a component once and every assembly that uses it follows.

* **An assembly's scene** (`sw_piers_Monolith_0040.tscn`) keeps its id, tier and placement in the layout. Its `Greybox` holds instances of kit scenes instead of a mesh, and it carries `ftf_assembly` metadata. To make one assembly special, hide its `Greybox` and add your own model, as for any asset.
* **A component's scene** is an ordinary asset scene (tier `component`): `Greybox` with one mesh, pivot at the point it attaches by. Bring art back the same way: instance your model, hide `Greybox`.
* **Built from the deck down.** Sections have fixed heights and hang from the road; the lowest one sinks into the street, a base or a footing, which takes up the difference in height. Don't model anything important at the bottom of a section that can be the lowest (`PierShaftC`, `LatticeSection`, `LatticeBase`, `OverheadLeg`, the needles).
* **Heads tilt, shafts don't.** `PierHead` and `TrestleHead` sit in the banked track frame and roll on a barrel 10.5 m below the girder; everything under them is vertical. The bank (up to 40°) shows only at that joint.
* **Links end inside a `WebNode`.** Spans are whole 48 m sections, so each end stops up to 12 m short of, or past, the support's axis, inside the 30 m clamp.

| Component | Placed | Size (m) | What it is |
|---|---|---|---|
| `PierHead` | 54 | 28 × 15 | bearing cap, pads and barrel for Monolith and Split supports |
| `PierShaftA` / `B` / `C` | 72 / 144 / 183 | 18 × 12, 26 × 16, 34 × 21, each 64 tall | shaft sections, slimmest at the top, with a band at the foot |
| `PierBase` | 54 | 74 × 46 × 30 | stepped plinth with a sleeve for the lowest shaft section |
| `PierFork` | 18 | 32 × 200 | two raking legs under a crosshead (Split supports) |
| `TrestleHead` | 21 | 40 × 28 | the wider head for trestles |
| `LatticeSection`, `LatticeSectionFloor` | 126, 66 | 39 × 29 × 72 | four-leg lattice level; the floor variant has a slab on top. Trestles and scaffold towers |
| `LatticeBase` | 21 | 95 × 67 × 288 | splayed foot of a trestle, four levels |
| `Footing` | 254 | 14 × 14 × 12 | pedestal wherever a leg meets the street |
| `WebTruss`, `WebGirder` | 259, 84 | 48 long | one section of a link |
| `WebNode` | 162 | 20 × 18 × 30 | clamp where a link lands on a support |
| `WebPlatformHangar`, `Yard`, `Pad` | 10 each | 54 × 78 | hung work platforms, with mast and hanger rods |
| `OverheadLeg` | 700 | 6 × 6 × 128 | outboard leg section |
| `LegTie` | 130 | 40 long | strut from a leg into the girder, under the road |
| `ScaffoldPanel16`, `28`, `40`, `52` | 15, 157, 162, 40 | 120 tall | side bracing between two legs, in four lengths |
| `GalleryPortal`, `GalleryBay` | 35, 30 | 92 wide, 36 long | cross truss over the road, and the lattice from one to the next |
| `CatwalkSpan` | 12 | 92 wide | light truss, walkway, pipes, beacons |
| `OverheadBeam` | 18 | 98 × 5 × 6 | tower gates and the upper decks' transfer girders |
| `TowerCrown`, `SkyBridge` | 10, 10 | 216 tall, 126 long | top of a scaffold tower with its floors and mast, and the bridge between two |
| `UpperDeckSlab`, `UpperDeckWorks` | 6, 2 | 122 × 43 | one bay of the upper deck, and the hangar, tanks and crane on it |
| `ServiceDeckHangar`, `Pads`, `Tanks` | 2, 2, 1 | 98 × 84 deck | service decks with their struts back to the support |
| `StandBay`, `SignalPylon` | 19, 19 | 20 m bay | the start stands, one bay at a time |
| `NeedlePodium`, `NeedleDiscs`, `Stack`, `Fork`, `Blade` | 11, 3, 3, 3, 2 | 1,000 tall | one needle per design, sunk into its podium to its own height |

What changed in the look: the supports step in three sizes where they used to taper, trestles splay only in their bottom 288 m, every support top is a tilting head, and the needles of one design are now the same shape at different heights. The girder under the road (21 segments, swept along the track) and the eight spires are as they were.

`tools/swoopy/build_swoopy_kit.gd` generated the kit and the assemblies from the gray box plan. **It overwrites the kit scenes and the assembly scenes**, so once art is in, run it only for districts you want rebuilt (`-- piers webs`), with `--no-kit` to leave the components alone.

## Utopia and Swoopy: checks

* Everything sits where it was. Utopia: all 1,234 meshes within 0.73 mm. Swoopy: all 232 meshes within 0.5 mm, and all 11,885 city blocks within 0.06 mm (both before their component kits, which change the structures on purpose). Materials, screen parameters and shadow settings are unchanged, and the track dressing (5,470 and 8,418 greebles) is untouched.
* Rendered from the same cameras, before and after differ by less than half a grey level on average (moving clouds and water).
* Clearance: Utopia 1,037 meshes, Swoopy 2,983 (both with their kits), 0 intrusions.
* Swoopy with the kit, from 24 points round the lap on an RTX 3080: 2,697 draw calls on average (2,877 before), the same 1.12 M triangles, and 4.1 ms a frame (3.9 before).
* Utopia with the kit, same 24 points: 1,346 draw calls on average (1,116 before), the same 0.66 M triangles, and 3.3 ms a frame (3.3 before).
* `build_utopia.gd` and `build_swoopy.gd` no longer generate any district. The `replacements/<district>.tscn` detail swaps in their READMEs no longer apply: model into the asset scenes instead.

## The Drop: gray boxing from the track

The Drop (`test_circuit_7_live.tscn`, 7,100 m a lap) has no scenery yet, so it goes the other way round: the track is exported, and the gray box is made in Maya.

```
godot --path . -s res://tools/art_pass/export_level_assets.gd -- the_drop
```

That writes `the_drop\_track\the_drop_track.glb`, `the_drop_guides.glb` and a `the_drop_assets.json` with no placements. Convert with Blender and press **FTF** as for any level. In Maya you get `FTF_the_drop` with:

* `track`: road, walls and start posts, on a reference layer.
* `track_guides`, in two layers you can hide:
  * `ftf_the_drop_clearance`, a wireframe tube round the road. **Nothing may come inside it**: ±31 m sideways of the centreline, from 2 m below it to 19 m above, in the banked frame of the road. It's what `check_clearance.gd` sweeps.
  * `ftf_the_drop_markers`, a yellow arrow on the road every 100 m, pointing along the lap and named for its distance (`d0000` at the start line, `d0100`, ... `d7000`).

In the repo the level has its folder, `scenes/tracks/the_drop/`, with an empty `the_drop_layout.tscn` (root `TheDrop_Layout`) inside `the_drop_city.tscn`, which the track scene instances as `DropCity`. Its prefix is `td`, so assets are `td_<district>_<name>` in `assets/<district>/<id>/`, instanced in the layout under one `Node3D` per district. From then on the export, the Maya build and the clearance check (`... test_circuit_7_live.tscn DropCity`) work as for the other levels.

### Grouping and naming in Maya

Build the gray box in a group of its own at the top of the scene. Not inside `FTF_the_drop`: the level build deletes and remakes that.

```
the_drop_greybox            <level>_greybox
  summit                    a district: lowercase letters, digits and _
    StartTower              an asset: a group, or a single mesh. Letters, digits and _
      Shaft, Cap, ...       anything below is that asset's gray box
    Pylon01
    Pylon02
```

| | |
|---|---|
| ID | `td_<district>_<Asset>`: `td_summit_StartTower` |
| Placement | the asset node's rotation and scale. Turn assets about Y only and leave scale at 1. |
| Pivot | worked out for you: the centre of the footprint at the lowest point, in the asset node's own axes. A group made with Ctrl+G needs nothing done to it. |
| Shared scenes | assets with the same geometry share one scene, whether they are instances or plain duplicates. It is named after what their names have in common: `Pylon01`, `Pylon02` → `td_summit_Pylon`, placed as `td_summit_Pylon01` and `td_summit_Pylon02`. A stretched copy shares it too, with its scale in the placement. |
| Materials | one Godot material per Maya material name, in `scenes/tracks/the_drop/materials/`. It is made plain, with the Maya colour, the first time and never overwritten. Faces on Maya's default material come in as `greybox`. |
| Tier | `family`, unless the asset or its district has an `ftf_tier` attribute (`hero`, `family` or `env`). `gb.set_tier("hero")` sets it on the selection. |
| Left out | hidden nodes, and anything that isn't a mesh (curves, lights, cameras). |

### Flight check and export: `ftf_greybox.py`

Once, in the Script Editor (the module sits next to `ftf_level_import.py`):

```python
import ftf_greybox as gb
gb.install_shelf_buttons()   # adds "chk" and "exp" to the current shelf
```

* **chk** (`gb.check()`) opens a list of what it found. Click a line to select what it is about.
  * **Errors** stop the export: a district or asset name that breaks the rules, a mesh outside a district, a sheared or mirrored asset node, an unknown tier, and anything **inside the clearance envelope** (with the nearest distance marker). The envelope test is exact against the envelope mesh, so it needs the level built in the scene.
  * **Warnings** don't: Maya default names (`pCube9`), scale other than 1, an asset tilted off vertical, hidden or empty assets, ignored node types, very heavy or suspiciously tiny assets.
  * The last line counts placements, assets, districts and triangles.
* **exp** (`gb.export()`) runs the check and, if there are no errors, writes `the_drop\_greybox\` next to `the_drop_assets.json`: `the_drop_greybox.json` (sources and placements) and one `<district>__<asset>.mesh.json` per source. `gb.export(force=True)` exports anyway and leaves out the assets with errors.

### Into Godot: `import_greybox.gd`

```
godot --path . -s res://tools/art_pass/import_greybox.gd -- the_drop [--in <dir>] [--dry-run] [--prune]
```

It writes what a bake wrote for the other levels: `assets/<district>/<id>/<id>.tscn` (the `ftf_*` metadata and `Greybox/Mesh`, one surface per material), the mesh in `meshes/gb_<district>_<asset>.res`, and the placements in `the_drop_layout.tscn` under one node per district. Then run the clearance check and the level export as usual; the gray box comes back into `FTF_the_drop` as guides, so hide `the_drop_greybox` or the level's district layers to avoid seeing double.

Maya stays the source while you gray box, and the import is safe to repeat after every export:

* An asset scene that already exists keeps everything except `Greybox/Mesh`, so art, lights and a hidden `Greybox` survive. Unchanged assets aren't rewritten.
* Placements follow Maya: moved, added, and removed if they came from Maya. Anything you add to the layout in Godot is left alone.
* Asset scenes Maya no longer has are listed, and deleted only with `--prune`.
* Renaming an asset in Maya makes a new asset and leaves the old scene as stale, so settle names before putting art into a scene.

The guides file is written for every level, so the other three have the envelope and markers in Maya too after their next export.

## Greebles

The track dressing (rails, ribs, lamps, gantries, studs on the road) is drawn from one library of 26 greebles, `scenes/tracks/utopia/greebles/gb_*.tres`, shared by every level through the dressing styles. So it is exported once, to the shared folder, not per level:

```
godot --path . -s res://tools/art_pass/export_greebles.gd [-- --out <dir>]
```

```
D:\03_projects\FTF_MPJ\data\level_assets\shared\greebles\
  greebles.json                    every greeble: size, materials, the rules that use it, placements per level
  <name>\<name>_guide.glb|.fbx     the greeble at its pivot, one plain material per surface
  <name>\<name>.ma|.mb|_art.fbx    your Maya work (optional; the library build prefers it)
```

* **Nothing is listed by hand.** The export finds the greebles, every dressing style (each level's, and the Track Builder presets in `resources/greeble_presets`) and every `<level>_track_dressing.tscn`, so new greebles, styles and levels are picked up when you run it again.
* **Pivot and axes:** the origin is the attachment point on its rail, +Y the road's normal, −Z the direction of travel, +X toward the track centre. Right-hand placements are turned 180° about Y, so a directional piece needs a right-hand variant pointing +Z (`gb_chevron_sign_r`).
* **Stretched pieces:** where a rule has `mesh_length`, the greeble is authored that long along Z and stretched to fill its slot (`gb_railing` 6 m, `gb_pipe_run` 1 m). Keep their detail tolerant of that.
* Each entry in `greebles.json` lists its `uses`: style, layer (`ground`, `wall_face`, `wall_top`, `outside`, `overhead`), side, `mesh_length`, scale range, `upright`, shadows, and right-hand variant. `placements` counts how many times each level places it: Hairpin 8,734, Swoopy 8,418, Utopia 5,470 in all. The most used are `gb_stud`, `gb_wall_dash`, `gb_railing` and `gb_rib`.
* `gb_chevron_floor` isn't used by any style yet.
* **In Maya:** press **FTF** and pick `greebles.json`. It builds `FTF_greebles`, every greeble once at true size, in a row per layer, with `ftf_id`, `ftf_styles`, `ftf_layers` and `ftf_placements` attributes. It can sit in the same scene as a level: each build only replaces its own.
* **Bringing art back:** overwrite the greeble's `.tres` with your mesh (for example, in the .glb import settings, save the mesh to that path), keeping the pivot and axes. Every level picks it up without a rebuild. To change one style only, point that rule's `mesh` at your model and press Rebuild on the TrackDresser.

---

## The whole level in Maya

### 1. glTF to FBX (Blender, batch)

Maya has no glTF import, so convert after every export:

```powershell
& "C:\Program Files\Blender Foundation\Blender 5.0\blender.exe" -b --factory-startup -P tools/art_pass/blender/glb_to_fbx.py -- D:\03_projects\FTF_MPJ\data\level_assets\hairpin_alley
```

* Writes a `.fbx` next to every `.glb` that is newer than its FBX (`--force` redoes all). The whole of Hairpin takes about 10 seconds.
* `--reverse` converts `.fbx` to `.glb` instead, if glTF imports into Godot better for some asset.
* Each piece's rotation and scale are frozen into its geometry, so the stretched unit cubes of the gray box arrive as clean meshes with identity transforms.
* **Importing a guide by hand:** Maya puts a 100x scale on the root of any Blender FBX, with the geometry correctly sized under it. The level importer freezes it for you. If you import a guide yourself, run Freeze Transformations on its root (and delete the locator shapes, which are Blender's empties).

### 2. Build the level: `ftf_level_import.py`

In Maya's Script Editor (Python tab), once:

```python
import sys
sys.path.append(r"D:/06_GitHub/Godot/full_throttle_flux/full_throttle_flux/tools/art_pass/maya")
import ftf_level_import as ftf
ftf.install_shelf_button()   # adds FTF, Edit, Back and Same buttons to the current shelf
```

Then press **FTF** and pick `hairpin_alley_assets.json`. It builds:

```
FTF_hairpin_alley
  track             the track FBX, referenced, on a reference layer (visible, not selectable)
  track_guides      the clearance envelope (wireframe) and the 100 m distance arrows, each on its own layer
  _library          hidden: one copy of each source (guide, or your art)
  landmarks         one group per district, each on its own display layer
    hp_landmarks_Pin00    an instance of its source, placed from the JSON
  frontage
    ...
```

* **Your art replaces the guide automatically:** if the asset's (or, for shared scenes, the source's) working folder has `<id>.ma`, `<id>.mb` or `<id>_art.fbx`, that file is **referenced** instead of the guide. Edit the asset file, reload the reference, and the level scene follows.
* **Assemblies** come in as a group at the asset's placement holding one instance per component, so the 2,940 component placements in Swoopy share 41 sources (Hairpin: 641 from 28). Anything an assembly has besides components, such as a tunnel's swept walls, is its own guide, instanced as `<id>_own`. A component's art goes in `kit/<component id>/<component id>.ma`; a model for one whole assembly goes in that assembly's own folder and replaces its components.
* Light-only placements (deck lights) appear as 1 m locators.
* **Instances:** each placement is its own transform, named after its game ID, so the Outliner lists every one. Only the geometry under it is shared with the hidden `_library` source. Placements with the same `ftf_source` share one model: select one and press **Same** (`ftf.select_same()`) to select them all. In Swoopy, 11,885 of the 12,107 placements are 15 city prototypes; everything else is placed once.
* Each build has its own namespaces (`ftf_<level>__...`), so several levels and the greeble library can be in one scene, and rebuilding one leaves the others alone.
* Every placed node has `ftf_id`, `ftf_source`, `ftf_district`, `ftf_tier`, `ftf_scene`, `track_d`, `track_lat` and `ftf_has_art` attributes.
* Selection sets per tier (`ftf_hairpin_alley_hero`, `ftf_hairpin_alley_family`).
* `ftf.select_near("hairpin_alley", 2400, 300)` selects everything within 300 m of track distance 2,400.
* Press the button again to rebuild. It removes only what it made (the `FTF_<level>` group, `ftf_*` namespaces and references, the level's layers and sets).
* Works in a cm or m scene. Building a whole level takes about 30 seconds for Hairpin (1,040 placements from 291 sources), 25 seconds for Utopia (246) and a minute and a half for Swoopy (12,107, most of them city blocks).
* Tested in Maya 2027 and 2025: positions match Godot to the centimetre.

Placements are instances of the library source, so once families share archetypes (an `archetype` field in the JSON), many placements will point at one file. That's where Bifrost or MASH setups can take over.

### Modelling an asset: Edit and Back

1. In the level scene, select any part of a placement and press **Edit**. The level scene is saved (it asks for a name if it has none), then the asset's file opens, at the origin. If it has no file yet, Edit makes `<id>.ma` in the asset's working folder: the guide on a reference layer (visible, not selectable) and an empty `<id>` group for your model. For a shared source (a city prototype, a greeble), that's the one file every placement uses. In an assembly, Edit opens the kit component you clicked, and Back swaps it in every assembly that uses it; **Same** selects it in all of them.
2. Model under the `<id>` group, on top of or around the guide. Its pivot is the game's pivot, so the shape lines up wherever it is placed.
3. Press **Back**. It saves the asset (or asks), reopens the level scene, and swaps the guide for your file on every placement of it, without a rebuild (`ftf.refresh()`). Art that was already in use reloads from disk when the level scene opens.

The guide stays in the asset file, tagged `ftf_guide`, and is hidden wherever the file is used. Leave it out when you export the model for Godot. Greebles work the same way: Edit on a greeble in `FTF_greebles` opens `shared/greebles/<name>/<name>.ma`.

### Later, if wanted: writing back

Placement stays authoritative in Godot. If you want to nudge assets in Maya, the script could write a small `<level>_moves.json` (id + new matrix) that a Godot tool applies to the layout scene and reports. It's left out until you actually miss it, so there's one source of truth.
