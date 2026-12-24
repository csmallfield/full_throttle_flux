# The Drop

Track: `scenes/tracks/test_circuit_7_live.tscn` (7,100 m a lap). Art pass level name `the_drop`, asset prefix `td`.

* `the_drop_city.tscn` (`DropCity`) is instanced by the track scene and holds the layout.
* `the_drop_layout.tscn` (`TheDrop_Layout`) is empty so far: one `Node3D` per district, one instance per placement.
* Asset scenes go in `assets/<district>/<id>/<id>.tscn`.

The gray box is being made in Maya against the exported track, clearance envelope and distance markers, in a `the_drop_greybox` group (district groups, then one group or mesh per asset). `tools/art_pass/maya/ftf_greybox.py` checks and exports it; `tools/art_pass/import_greybox.gd -- the_drop` turns it into the asset scenes and layout here. See "The Drop: gray boxing from the track" in `FTF_ART_PASS.md`.
