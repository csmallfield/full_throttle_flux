"""Changes the tower's source for this level. build_tower.sh runs it on a working copy of asset_experiments/building_03; the original stays as it is.

    python patch_model.py <copy>

  1. The package has no hill and no boulders of its own any more: the level's land has the tower's hill (summit_hill.py). The hill is still built,
     to work out what it hides, and thrown away after that. The origin stays where it was (PIVOT).
  2. Load paths. The three ties between the raking girders on the left ran through the gallery of the arm's base and through the terrace house, or ended in the air
     beside the girder. In their place a concrete beam lies in the ground between the girders' shoes. The terrace house's side gallery and that of the hall behind it were cut in half by the
     girder: now they open beside it. A stair that ended inside the girder is a caged ladder on the hall's wall.
  3. Red obstruction lights on the three roof masts and at mid height on the corners.
Each change must find its text exactly once, or this stops.
"""
import os
import sys

os.chdir(sys.argv[1])
PIVOT = (6.0, -6.232)


def change(file, *pairs):
    s = open(file, encoding="utf-8").read()
    for old, new in pairs:
        if s.count(old) != 1:
            sys.exit("%s: found %d times: %s" % (file, s.count(old), old[:90]))
        s = s.replace(old, new)
    open(file, "w", encoding="utf-8", newline="\n").write(s)


change("p_butt.py",
       ("    for s in (.3, .55, .8):                                                                   # ties between the pair, so they cannot spread\n"
        "        a, e = q(s, .75, -s_), V((1., 25.5, 74.4)).lerp(V((-44, 33, 60.5)), s) - Z * 6 - Y * 2.6; c.beam(a, e, .7, .9, \"grey\")\n",
        "    # the shoes are tied through the ground, so the pair cannot spread\n"
        "    c.beam((-53.6, -14., 33.2), (-44.2, 28.4, 51.2), 2.2, 2.6, \"concrete\"); [c.box((-54.2 + 10.8 * t, -19.3 + 52.3 * t, 34.2 + 18.6 * t - 1.1), (3.2, 2.6, 2.4), \"concrete\", None, .12) for t in (.3, .5, .7)]\n"))
change("p_terr.py",
       ('"l": [(2, 14, 41, 44.6, "gal")]}, cell=(5, 3.6), clutter=6, seed=44)', '"l": [(.8, 3.6, 41, 44.6, "gal"), (12.5, 15.2, 41.4, 44.2, "win")]}, cell=(5, 3.6), clutter=6, seed=44)'),
       ('"l": [(3, 14, 46, 49.4, "gal")]}, cell=(5, 3.8), clutter=4, seed=5', '"l": [(10.6, 14.2, 46, 49.4, "gal")]}, cell=(5, 3.8), clutter=4, seed=5'),
       ('b.stairs((-31.4, -17.2, 45.6), (-31.4, -5.2, 52.6), 1.3, "gun", "white"); b.bx((-32.2, -5.4, 52.2), (-27.8, -3.2, 52.6), "deck", 0); b.beam((-31.9, -4.2, 45.4), (-31.9, -4.2, 52.2), .3, .3, "grey"); b.beam((-31.9, -11, 45.4), (-31.9, -11, 49), .25, .25, "grey"); b.beam((-30.9, -11, 45.4), (-30.9, -11, 49), .25, .25, "grey")',
        'b.ladder((-28.15, -18.2, 45.7), 10.1, LEFT(-28.15), "yellow")'))
change("p_hill.py", ("    r = B(\"Rocks\"", "    return\n    r = B(\"Rocks\""))
s = open("p_roof.py", encoding="utf-8").read()
s = s.rstrip("\n") + '''

# red obstruction lights: a caged pair on a bracket at each mast's head, and one at mid height on three corners
_roof = build
def build():
    _roof(); b = B("Obstruction", "Roof")
    for x, y, z in ((Xp(489.5, 3), 3, 275.2), (Xp(577, 5.6), 5.6, 290.4), (Xp(647, 4), 4., 287.6)):
        b.cbeam = None; b.bx((x - .75, y - .12, z - .2), (x + .75, y + .12, z), "gun", 0)
        for s in (-.55, .55): b.cyl((x + s, y, z), (x + s, y, z + .95), .3, "beacon", seg=12); b.cyl((x + s, y, z + .95), (x + s, y, z + 1.1), .36, "gun", seg=12)
    for x, y, u in ((-.1, 3., -1), (56.1, 3., 1), (56.1, D - 3., 1)):
        for z in (165.,): b.bx((min(x - u, x + u * .9), y - .2, z - .25), (max(x - u, x + u * .9), y + .2, z), "gun", 0); b.cyl((x + u * .6, y, z), (x + u * .6, y, z + .9), .28, "beacon", seg=12); b.cyl((x + u * .6, y, z + .9), (x + u * .6, y, z + 1.05), .34, "gun", seg=12)
'''
s = s.replace("b.cbeam = None; ", "")
open("p_roof.py", "w", encoding="utf-8", newline="\n").write(s)
# the hill goes once it has hidden what lies under it
change(os.path.join("game", "g2_cull.py"),
       ('bpy.ops.wm.save_as_mainfile(filepath=os.path.join(H, "work", "g2.blend"), compress=True)',
        'import bmesh as _bm\nb_ = _bm.new(); b_.from_mesh(me); k_ = b_.faces.layers.int["part"]; hill = parts.index(next(p for p in parts if "Hill" in p)); gone = [f for f in b_.faces if f[k_] == hill]; print("hill faces dropped", len(gone)); _bm.ops.delete(b_, geom=gone, context="FACES"); b_.to_mesh(me); b_.free()\n'
        'bpy.ops.wm.save_as_mainfile(filepath=os.path.join(H, "work", "g2.blend"), compress=True)'))
change(os.path.join("game", "g5_export.py"), ("Matrix.Translation((-(mn[0] + mx[0]) / 2, -(mn[1] + mx[1]) / 2, 0))", "Matrix.Translation((%r, %r, 0))" % (-PIVOT[0], -PIVOT[1])))
with open("config.py", "a", encoding="utf-8", newline="\n") as f:         # the newer game steps ask for it
    f.write("GODOT_TEST = dict(ground=(209, 214, 222), sun=(255, 245, 230), energy=2.2)\n")
print("patched")
