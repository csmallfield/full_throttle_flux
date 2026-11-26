"""Batch-convert a folder of glTF files to FBX (or FBX to glTF) with Blender.

    blender -b --factory-startup -P glb_to_fbx.py -- <folder> [--force] [--reverse]

Default: every *.glb under <folder> gets a .fbx next to it, written only when
the .glb is newer (or --force). --reverse converts *.fbx to *.glb instead.

Axes and units are fixed so the round trip is exact: Godot / glTF (Y-up,
metres) -> Blender (Z-up, metres) -> FBX (Y-up, metres, -Z forward). Maya
converts the FBX units into the scene's working units on import, so a guide
lands at true size in a cm or m scene alike. Textures are copied next to the
FBX when there are any.
"""

import os
import sys

import bpy


def args():
    a = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    flags = {x for x in a if x.startswith("--")}
    paths = [x for x in a if not x.startswith("--")]
    if not paths:
        raise SystemExit("usage: blender -b -P glb_to_fbx.py -- <folder> [--force] [--reverse]")
    return paths[0], "--force" in flags, "--reverse" in flags


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.unit_settings.system = "METRIC"
    bpy.context.scene.unit_settings.scale_length = 1.0


def freeze_meshes():
    """Bake rotation and scale into the geometry, so every piece arrives in
    Maya with clean transforms (the gray box is stretched unit cubes)."""
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in meshes:
        if o.data.users > 1:
            o.data = o.data.copy()
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    if meshes:
        bpy.context.view_layer.objects.active = meshes[0]
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)


def glb_to_fbx(src, dst):
    reset()
    bpy.ops.import_scene.gltf(filepath=src)
    freeze_meshes()
    bpy.ops.export_scene.fbx(
        filepath=dst,
        use_selection=False,
        axis_forward="-Z",
        axis_up="Y",
        global_scale=1.0,
        apply_unit_scale=True,
        apply_scale_options="FBX_SCALE_ALL",
        bake_space_transform=False,
        object_types={"EMPTY", "MESH"},
        use_mesh_modifiers=True,
        mesh_smooth_type="FACE",
        add_leaf_bones=False,
        bake_anim=False,
        path_mode="COPY",
        embed_textures=False,
    )


def fbx_to_glb(src, dst):
    reset()
    bpy.ops.import_scene.fbx(filepath=src, axis_forward="-Z", axis_up="Y", use_custom_normals=True)
    bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB", export_yup=True)


def main():
    root, force, reverse = args()
    src_ext, dst_ext, fn = (".fbx", ".glb", fbx_to_glb) if reverse else (".glb", ".fbx", glb_to_fbx)
    done = skipped = failed = 0
    for d, _, files in os.walk(root):
        for f in sorted(files):
            if not f.lower().endswith(src_ext):
                continue
            src = os.path.join(d, f)
            dst = os.path.splitext(src)[0] + dst_ext
            if not force and os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
                skipped += 1
                continue
            try:
                fn(src, dst)
                done += 1
            except Exception as e:  # keep going; report at the end
                failed += 1
                print("FAILED %s: %s" % (src, e))
    print("CONVERT %s -> %s: %d written, %d up to date, %d failed" % (src_ext, dst_ext, done, skipped, failed))


main()
