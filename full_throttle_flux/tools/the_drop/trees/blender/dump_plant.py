# The raw mesh of Plant Factory exports, for make_trees.py, which needs scipy (Blender has none):
#   blender -b --factory-startup -P dump_plant.py -- <out folder> <plant.fbx> [<plant.fbx> ...]
# Writes <out>/<folder name>.npz: co (vertices, metres, z up), tri (triangle corners' vertices), uv and normal (per
# corner), mat (per triangle), names (the materials').
import bpy, sys, os, traceback
import numpy as np


def dump(path, out):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=path)
    obj = next(o for o in bpy.data.objects if o.type == "MESH")
    me = obj.data
    me.calc_loop_triangles()
    co = np.empty(len(me.vertices) * 3, np.float32); me.vertices.foreach_get("co", co)
    m = np.array(obj.matrix_world)
    co = co.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3]
    n = len(me.loop_triangles)
    loops = np.empty(n * 3, np.int32); me.loop_triangles.foreach_get("loops", loops)
    mat = np.empty(n, np.int32); me.loop_triangles.foreach_get("material_index", mat)
    of = np.empty(len(me.loops), np.int32); me.loops.foreach_get("vertex_index", of)
    uv = np.empty(len(me.loops) * 2, np.float32); me.uv_layers.active.data.foreach_get("uv", uv)
    normal = np.empty(len(me.loops) * 3, np.float32); me.corner_normals.foreach_get("vector", normal)
    turn = m[:3, :3] / np.cbrt(np.linalg.det(m[:3, :3]))
    name = os.path.basename(os.path.dirname(path))
    np.savez(os.path.join(out, name + ".npz"), co=co.astype(np.float32), tri=of[loops].reshape(-1, 3), uv=uv.reshape(-1, 2)[loops].reshape(-1, 3, 2),
             normal=(normal.reshape(-1, 3)[loops] @ turn.T).reshape(-1, 3, 3).astype(np.float32), mat=mat, names=np.array([x.name for x in me.materials]))
    print("DUMP", name, n, "triangles", {x.name: int((mat == i).sum()) for i, x in enumerate(me.materials)}, co.min(0), co.max(0))


try:
    args = sys.argv[sys.argv.index("--") + 1:]
    os.makedirs(args[0], exist_ok=True)
    for path in args[1:]:
        dump(os.path.abspath(path), args[0])
    code = 0
except Exception:
    traceback.print_exc()
    code = 1
sys.stdout.flush(); sys.stderr.flush()
os._exit(code)  # headless Blender can hang on a normal exit
