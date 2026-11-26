# Art pass: from gray box to finished assets

This is the pipeline for replacing the gray box scenery with modelled, textured and shaded assets. Hairpin Alley's **landmarks** and **frontage** are the pilot. Everything else is still generated gray box.

## The idea

* Every gray box asset (a building, a hairpin tower, a sky-bridge) becomes **its own scene** in the repo, with its pivot at the origin and at true size.
* A **layout scene** per level instances those scenes. It holds every transform, and it is now the source of truth for placement. The gray box builders no longer generate converted districts.
* An **export** writes everything Maya needs to `D:\03_projects\FTF_MPJ\data\level_assets\<level>\`, outside the repo: a glTF guide per asset, the track baked as a mesh, and a JSON of every placement.
* You model against the guide, bring the result back into the asset's own scene, and the level picks it up wherever that asset is placed.

## In the repo

```
scenes/tracks/hairpin_alley/
  hairpin_layout.tscn                          Landmarks/ and Frontage/ groups, one instance per asset
  assets/<district>/<id>/<id>.tscn             the asset scene
  assets/<district>/<id>/<your art>.fbx|.glb   your finished model + textures go here
tools/art_pass/
  art_levels.gd            per-level settings (which districts, how they group, output folder)
  bake_assets.gd           one-time: district -> asset scenes + layout
  export_level_assets.gd   re-runnable: layout -> guides, track mesh, JSON
  blender/glb_to_fbx.py    batch glTF -> FBX (or back) for Maya
  maya/ftf_level_import.py builds the whole level in Maya from the JSON
```

### Asset scenes

```
hp_frontage_L_B000          Node3D at the pivot (metadata: id, district, tier, gray box size, source nodes)
  Greybox                   the original gray box meshes, positioned relative to the pivot
```

Inside it you are free to add anything: mesh instances, lights, decals, sub-scenes. When your art is in, **hide `Greybox`** (or delete it). The exporter treats a hidden or missing `Greybox` as "has art".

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

`<level>_<district>_<name>`, built from the gray box node names so they stay stable:

* `hp_landmarks_Pin00` .. `Pin03`: the four hairpin towers
* `hp_frontage_L_B000`: left-side building 0 (podium, tower, ad screen, beacon)
* `hp_frontage_R_B012`: right side
* `hp_frontage_O_SkyBridge04`, `hp_frontage_O_Cantilever02`: oversailing floors and bridges

Tiers: `hero` (one-offs, modelled individually) and `family` (many similar assets that will share archetypes).

## Outside the repo

```
D:\03_projects\FTF_MPJ\data\level_assets\hairpin_alley\
  hairpin_alley_assets.json                    every asset: id, tier, scene, world matrix, size, track position
  _track\hairpin_alley_track.glb|.fbx          road, walls, start posts baked from the CSG, world space
  <district>\<id>\<id>_guide.glb|.fbx          the asset's gray box, at the origin
  <district>\<id>\<id>.ma|.mb|_art.fbx         your Maya work (optional; the level importer prefers it)
```

Guides carry one plain material per gray box material, named after it (`night_windows`, `night_windows_tower`, `night_screen`, `beacon_red`, `neon_cyan`, ...), so you can see which parts were glass, screens or neon.

Each asset in the JSON:

```json
{
  "id": "hp_frontage_O_SkyBridge00",
  "district": "frontage",
  "tier": "family",
  "scene": "res://scenes/tracks/hairpin_alley/assets/frontage/hp_frontage_O_SkyBridge00/hp_frontage_O_SkyBridge00.tscn",
  "matrix": [16 floats],
  "translate": [-237.95, 70.17, 38.66],
  "rotate_y_deg": -162.04,
  "greybox_size": [12.25, 7.0, 112.0],
  "track_d": 237.8,
  "track_lat": 0.0,
  "has_art": false,
  "guide": "frontage/hp_frontage_O_SkyBridge00/hp_frontage_O_SkyBridge00_guide.glb"
}
```

`matrix` is X axis, Y axis, Z axis, translation (four floats each), in metres. That is the order Maya's `xform -matrix` takes. Note that `xform -matrix` reads translation in Maya's internal unit (cm) whatever the scene's working unit, so multiply the last row by 100 (the level importer does). `track_d` is the distance along the lap and `track_lat` the sideways offset (+ = right of travel), so you can find the asset while driving.

## Commands

Godot must run with a window (not `--headless`): the night screens' per-instance shader parameters and the CSG track bake need a real renderer.

```
godot --path . -s res://tools/art_pass/export_level_assets.gd -- hairpin_alley [--out <dir>] [--no-track]
godot --path . -s res://tools/art_pass/bake_assets.gd -- hairpin_alley <district> [...] [--force]
godot --headless --path . -s res://tools/utopia/check_clearance.gd -- res://scenes/tracks/test_circuit_6_live.tscn HairpinCity
```

* **Export** any time: after moving something in the layout, after adding art, or to refresh the JSON.
* **Bake** once per district. It refuses to overwrite an existing asset scene unless you pass `--force`, which would throw away your work in that scene. To bake a district it has to be listed in `art_levels.gd` and its gray box district scene must still exist. After baking, add the district to `FROZEN` in the level's build script and swap the district instance in `<level>_city.tscn` for the layout (the pilot did both for Hairpin).
* **Clearance** must still report 0 intrusions after your art goes in: nothing within ±31 m of the centreline sideways, from −2 to +19 m above the road, measured in the banked track frame.

## Bringing art back

1. Model in Maya against `<id>_guide.fbx`, alone or in context with the level importer (below). Save your work as `<id>.ma` in the asset's working folder, and the level scene shows it in place of the guide.
2. Export FBX or glTF with textures into `scenes/tracks/<level>/assets/<district>/<id>/`.
3. Open `<id>.tscn`, instance your model under the root, hide `Greybox`, add lights or anything else you want.
4. Every placement of that asset in the layout updates.

For families: make an archetype scene (for example `assets/frontage/_archetypes/podium_tower_a.tscn`), then replace the contents of each member's scene with an instance of it, or make the member an inherited scene. Each placement keeps its own ID and scene, so any single one can still become special.

## Pilot results (Hairpin Alley)

* 121 assets: 4 hero (landmarks), 117 family (frontage: 102 buildings, 8 sky-bridges, 7 cantilevers).
* All 206 gray box meshes sit where they were (worst difference 0.7 mm), with the same materials and screen parameters.
* Clearance: 1,370 meshes checked, 0 intrusions.
* The **core spire** the Hairpin README describes was never built: its placement check rejects the spot and the group is empty. It isn't in the layout.

## Next districts

* **Tunnels**, one scene per tunnel (`GateTunnel`, `MarketBore`, ...), with the swept walls, ceiling and neon inside it as sub-parts. The guide plus the baked track let you build bespoke tunnels that follow the road exactly.
* **Background cities and greebles** stay instanced. The plan is to export the *prototypes* (the handful of block shapes behind the MultiMesh cities, and the greeble library) rather than every instance, so you can see the library size, then swap your models into the instancing.
* Utopia and Swoopy, following the same steps.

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
ftf.install_shelf_button()   # adds an "FTF" button to the current shelf
```

Then press **FTF** and pick `hairpin_alley_assets.json`. It builds:

```
FTF_hairpin_alley
  track             the track FBX, referenced, on a reference layer (visible, not selectable)
  _library          hidden: one copy of each source (guide, or your art)
  landmarks         one group per district, each on its own display layer
    hp_landmarks_Pin00    an instance of its source, placed from the JSON
  frontage
    ...
```

* **Your art replaces the guide automatically:** if the asset's working folder has `<id>.ma`, `<id>.mb` or `<id>_art.fbx`, that file is **referenced** instead of the guide. Edit the asset file, reload the reference, and the level scene follows.
* Every placed node has `ftf_id`, `ftf_district`, `ftf_tier`, `ftf_scene`, `track_d`, `track_lat` and `ftf_has_art` attributes.
* Selection sets per tier (`ftf_hairpin_alley_hero`, `ftf_hairpin_alley_family`).
* `ftf.select_near("hairpin_alley", 2400, 300)` selects everything within 300 m of track distance 2,400.
* Press the button again to rebuild. It removes only what it made (the `FTF_<level>` group, `ftf_*` namespaces and references, the level's layers and sets).
* Works in a cm or m scene. Building Hairpin takes about 7 seconds.
* Tested in Maya 2027 and 2025: positions match Godot to the centimetre.

Placements are instances of the library source, so once families share archetypes (an `archetype` field in the JSON), many placements will point at one file. That's where Bifrost or MASH setups can take over.

### Later, if wanted: writing back

Placement stays authoritative in Godot. If you want to nudge assets in Maya, the script could write a small `<level>_moves.json` (id + new matrix) that a Godot tool applies to the layout scene and reports. It's left out until you actually miss it, so there's one source of truth.
