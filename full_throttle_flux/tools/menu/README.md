# Menu data

**Track outlines and lengths** (after changing or adding a track):

    godot --headless --path . -s res://tools/menu/bake_track_info.gd

**Background pictures** in `ui/menu/` come from `tools/dev/render_shots.gd` at
4K with `FTF_SCALE=0`, saved as JPEG (quality 88). Import them as VRAM
compressed, high quality, with mipmaps.

    godot --path . --resolution 3840x2160 -s res://tools/dev/render_shots.gd -- shots.json <outdir> res://scenes/tracks/<track>.tscn

| Picture | Track | Shot |
|---|---|---|
| `main` | test_circuit_3_live | `{"name":"main","d":600,"settle":40,"back":7,"height":1.3,"fov":58,"h_offset":-3.1}` |
| `utopia` | test_circuit_3_live | `{"name":"utopia","d":600,"settle":40}` |
| `swoopy` | test_circuit_5_live | `{"name":"swoopy","d":1300,"settle":40}` |
| `hairpin_alley` | test_circuit_6_live | `{"name":"hairpin_alley","d":2000,"settle":40}` |
| `the_drop` | test_circuit_7_live | `{"name":"the_drop","d":2000,"settle":40}` |

A track shows its picture through `menu_picture` in its TrackProfile.
