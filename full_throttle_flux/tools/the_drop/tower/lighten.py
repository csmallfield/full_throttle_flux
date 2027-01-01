"""Makes the summit tower's package as light as a race needs it, in place. build_tower.sh runs it last; running it again changes nothing.

    python tools/the_drop/tower/lighten.py        then: godot --headless --path . --import

The race camera never comes closer to the tower's middle than 273 m, where a picture 1080 lines high shows at most 4.5 pixels for a metre of it, and
mostly 1.5. So: textures of 1024 (about 3 to 4 texels a metre), the glow of a few windows in 256, and without the most detailed model (LOD0, 373,000
triangles), whose place LOD1 takes. The full package is what the film model in asset_experiments/building_03 makes, and is in git before this.
"""
import json
import os
import struct

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
TOWER = os.path.join(HERE, "..", "..", "..", "scenes", "tracks", "the_drop", "assets", "summit", "td_summit_Tower")
SIDE, GLOW_SIDE = 1024, 256
DROPPED = "summit_tower_LOD0"


def smaller(path):
    side = GLOW_SIDE if "Emissive" in path else SIDE
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32) / 255
    k = a.shape[0] // side
    if k <= 1:
        return
    colour = "BaseColor" in path or "Emissive" in path
    if colour:
        a = np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)       # light adds up, sRGB doesn't
    a = a.reshape(side, k, side, k, 3).mean((1, 3))
    if "Normal" in path:
        n = a * 2 - 1
        a = n / np.maximum(np.linalg.norm(n, axis=2, keepdims=True), 1e-6) * 0.5 + 0.5
    if colour:
        a = np.where(a <= 0.0031308, a * 12.92, 1.055 * a ** (1 / 2.4) - 0.055)
    Image.fromarray((a * 255 + 0.5).clip(0, 255).astype(np.uint8)).save(path, optimize=True)
    print(os.path.basename(path), "->", side)


def without(path, name):
    data = open(path, "rb").read()
    size = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20:20 + size])
    blob = data[20 + size + 8:]
    at = next((i for i, n in enumerate(doc["nodes"]) if n.get("name") == name), None)
    if at is None:
        return
    gone = doc["nodes"][at]["mesh"]
    assert "children" not in doc["nodes"][at] and not doc.get("skins") and not doc.get("animations")
    moved = lambda i: i - (i > at)
    del doc["nodes"][at], doc["meshes"][gone]
    for n in doc["nodes"]:
        if "mesh" in n:
            n["mesh"] -= n["mesh"] > gone
        if "children" in n:
            n["children"] = [moved(c) for c in n["children"] if c != at]
    for s in doc["scenes"]:
        s["nodes"] = [moved(c) for c in s["nodes"] if c != at]
    # keep only the data that's still used
    accessors, views, out = {}, {}, bytearray()
    old_a, old_v = doc["accessors"], doc["bufferViews"]
    doc["accessors"], doc["bufferViews"] = [], []

    def keep(i):
        if i not in accessors:
            a = dict(old_a[i])
            assert "sparse" not in a
            v = a["bufferView"]
            if v not in views:
                w = dict(old_v[v])
                start = w.get("byteOffset", 0)
                out.extend(b"\0" * (-len(out) % 4))
                w["byteOffset"] = len(out)
                out.extend(blob[start:start + w["byteLength"]])
                views[v] = len(doc["bufferViews"])
                doc["bufferViews"].append(w)
            a["bufferView"] = views[v]
            accessors[i] = len(doc["accessors"])
            doc["accessors"].append(a)
        return accessors[i]

    assert not doc.get("images")
    for m in doc["meshes"]:
        for p in m["primitives"]:
            assert "targets" not in p
            p["indices"] = keep(p["indices"])
            p["attributes"] = {k: keep(i) for k, i in p["attributes"].items()}
    out.extend(b"\0" * (-len(out) % 4))
    doc["buffers"] = [{"byteLength": len(out)}]
    text = json.dumps(doc, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(out)))
        f.write(struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(out), b"BIN\0") + out)
    print(os.path.basename(path), "without", name, "%.1f MB" % (os.path.getsize(path) / 1e6))


if __name__ == "__main__":
    for each in sorted(os.listdir(os.path.join(TOWER, "textures"))):
        if each.endswith(".png"):
            smaller(os.path.join(TOWER, "textures", each))
    without(os.path.join(TOWER, "summit_tower.glb"), DROPPED)
