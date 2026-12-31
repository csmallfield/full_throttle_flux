# The Drop's trees

Five snowy conifers from Plant Factory, in `scenes/tracks/the_drop/assets/forest/`. How they are used, their numbers and known faults:
"Phase 2: trees" in `scenes/tracks/the_drop/ENVIRONMENT_PLAN.md`.

## Rebuilding

Each step only needs the ones before it. To change a tree's shape, size or snow, steps 3 and 4 are enough. Keep the working folders outside the
project: the raw exports are about 460 MB.

1. **Export** from Plant Factory (it must not be open already). `export_trees.py` lists the presets and seeds. It reads the list of export options
   from `D:\05_eon\exports\godot_trial\tools\export_options_full.txt`.

       $env:PF_OUT = "<exports>"; $env:PF_ONLY = ""      # or names, comma between
       powershell -NoProfile -ExecutionPolicy Bypass -File tools/the_drop/trees/plantfactory/run_pf.ps1 -Script <full path>\export_trees.py -TimeoutSec 3000

   `render_presets.py` only draws presets, for choosing.
2. **Read the meshes** with Blender 5: `blender -b --factory-startup -P tools/the_drop/trees/blender/dump_plant.py -- <npz> <exports>/norway/plant.fbx ...`
3. **Reduce:** `python tools/the_drop/trees/make_trees.py <npz> <exports> <work> [id ...]`. A minute or two a tree. Needs numpy, scipy, Pillow, numba.
   The table `TREES` at the top of its settings holds source, scale and tint. Same input gives the same bytes.
4. **Build:** `godot --headless --path . -s res://tools/the_drop/trees/build_trees.gd --quit-after 3000 -- <work> [id ...]`. Switching distances, coverage and
   each kind's snow are constants at the top. Nothing goes through Godot's importer.

## Looking and timing

`test_trees.tscn` shows the line-up in the level's own light and light snow. With arguments it takes pictures or times itself:

    godot --path . --resolution 1920x1080 res://tools/the_drop/trees/test_trees.tscn --quit-after 40000 -- <what> <folder> [key=value ...]

`lineup`, `alone`, `versions`, `clump`, `bench`, `wind`, `match`; `motion` and `pop` need `--fixed-fps 60` before the scene. Keys: `snow=0.8`, `only=<id>`, `weather=0`, `wind=0`.
Send stdout to a file when timing.

`match` (with `weather=0`) pictures each tree's last mesh and its flat picture at the distance where one follows the other. Then
`python tools/the_drop/trees/match_far.py <folder>` prints colour, contrast, layering, snow and size of both. If they drift apart: `far_less` (snow) and
`FAR_RELIEF` (contrast) in `make_trees.py`, `CUTS` (size) and `ALL_ROUND` (sun behind) in `build_trees.gd`, `straight` in `td_forest_far.gdshader`.
