"""Where the summit tower's buildings meet their hill: footprint.png beside this file, for make_land.py and make_forest.py.

    python footprint.py <pieces.npz>        (what connect_dump.py writes for the film model; build_tower.sh does both)
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage as ndi

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from summit_hill import FOOT, HERE, natural      # noqa: E402

D = np.load(sys.argv[1])
names = np.array([str(n) for n in D["names"]])
loose = np.zeros(len(names), bool)
for word in ("Hill", "Rocks", "Set", "Crew", "Cont_", "Crate", "Drum", "Shrub", "Whip"):
    loose |= np.char.find(names, word) >= 0
T = D["t"].astype(float)[~loose[D["i"]]]
# points all over the triangles, half a metre apart
a, b, c = T[:, 0], T[:, 1], T[:, 2]
area = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2
low = natural(T.mean(1)[:, 0], T.mean(1)[:, 1])
near = (T[:, :, 2].min(1) < low + 6) & (T[:, :, 2].max(1) > low - 6)
a, b, c, area = a[near], b[near], c[near], area[near]
n = np.ceil(area * 8).astype(int) + 3
k = np.repeat(np.arange(len(a)), n)
rng = np.random.default_rng(1)
r1, r2 = np.sqrt(rng.random(len(k)))[:, None], rng.random(len(k))[:, None]
p = (1 - r1) * a[k] + r1 * (1 - r2) * b[k] + r1 * r2 * c[k]
over = p[:, 2] - natural(p[:, 0], p[:, 1])
p = p[(over > -1.0) & (over < 0.9)]
x0, y0, w, h = FOOT
grid = np.zeros((h, w), int)
i, j = (p[:, 0] - x0).astype(int), (p[:, 1] - y0).astype(int)
ok = (i >= 0) & (i < w) & (j >= 0) & (j < h)
np.add.at(grid, (j[ok], i[ok]), 1)
solid = ndi.binary_fill_holes(grid > 1)
solid = ndi.binary_opening(ndi.binary_closing(np.pad(solid, 6), iterations=2), iterations=0 or 1)[6:-6, 6:-6] | (grid > 6)
solid = ndi.binary_fill_holes(solid)
Image.fromarray((solid * 255).astype(np.uint8), "L").save(os.path.join(HERE, "footprint.png"), optimize=True)
print("footprint: %d m2 of building on the ground" % solid.sum())
