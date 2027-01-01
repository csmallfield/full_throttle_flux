"""Where a storm blows snow off The Drop's ridges, cliffs and woods: scenes/tracks/the_drop/land/drop_plumes.tres, for drop_plumes.gd.

    python make_plumes.py [--preview DIR]      after make_land.py, make_forest.py, sample_track.gd or tower_view.gd have made something new

A place is a crest as the wind sees it: higher than the land before it and a good deal higher than the land behind it. Of all those only what a
race camera sees is kept, the best of them first, none too close to another, and none whose snow would blow through the road's own space: there
the weather's snow does that, and nobody should drive through a sheet of it. Same input, same file. Needs numpy, scipy and numba.
"""
import json
import os
import sys

import numpy as np
from numba import njit, prange
from scipy import ndimage as ndi

from make_land import CELL, CFG, FAR_FINE, FAR_SIZE, SEA, SIZE, sample
from make_sea import heights

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "scenes", "tracks", "the_drop", "land", "drop_plumes.tres")
WIND = np.array([0.643, -0.766])      # where it blows to (x, z), as the level's
TREES_M = 19.0                        # how high treetops are in closed woods
# kind: every so many metres a candidate, how far before and behind it the land is compared, how much lower it has to be there, how long its
# plume, the nearest and the furthest it may be seen from, how far from each other, and how many. wide: as in drop_plumes.gdshader
KINDS = {
    "ridge": dict(wide=0.24, step=24, reach=150.0, before=6.0, behind=34.0, long=(150.0, 330.0), near=350.0, far=3200.0, apart=70.0, most=150),
    "cliff": dict(wide=0.28, step=6, reach=34.0, before=-2.0, behind=11.0, long=(45.0, 100.0), near=60.0, far=900.0, apart=26.0, most=130),
    "woods": dict(wide=0.32, step=6, reach=22.0, before=-4.0, behind=3.0, long=(22.0, 44.0), near=45.0, far=520.0, apart=20.0, most=150),
}


@njit(parallel=True)
def seen(places, eyes, looks, core, far, core_half, core_cell, far_half, far_cell, near, most):
    """For each place how many cameras see it, and how large it is to them all together."""
    count, size = np.zeros(len(places)), np.zeros(len(places))
    for k in prange(len(places)):
        for c in range(len(eyes)):
            d = places[k] - eyes[c]
            away = np.sqrt((d ** 2).sum())
            if away < near or away > most or (d * looks[c]).sum() < 0.62 * away:
                continue
            steps = int(away / 6.0)
            clear = True
            for s in range(2, steps - 2):
                p = eyes[c] + d * (s / steps)
                if abs(p[0]) < core_half - 4 and abs(p[2]) < core_half - 4:
                    h = core[int((p[2] + core_half) / core_cell), int((p[0] + core_half) / core_cell)]
                else:
                    h = far[int((p[2] + far_half) / far_cell), int((p[0] + far_half) / far_cell)]
                if h > p[1]:
                    clear = False
                    break
            if clear:
                count[k] += 1
                size[k] += 1.0 / away
    return count, size


def main():
    core, far = heights("terrain"), heights("far_land")
    about = json.load(open(os.path.join(ROOT, "recipes", "the_drop_forest", "fields", "cover.json"), encoding="utf-8"))
    n = about["size_px"]
    low, high = about.get("range", [0.0, 1.0])
    cover = np.fromfile(os.path.join(ROOT, "recipes", "the_drop_forest", "fields", "cover.r16"), "<u2").reshape(n, n) / 65535.0 * (high - low) + low
    views = np.array([r[1:7] for r in json.load(open(os.path.join(HERE, "view_samples.json"), encoding="utf-8"))["rows"]][::3], float)
    road = np.array([r[1:4] for r in json.load(open(os.path.join(HERE, "track_samples.json"), encoding="utf-8"))["rows"]][::2], float)
    X, Z = [np.linspace(-SIZE / 2, SIZE / 2, core.shape[0])] * 2
    X, Z = np.meshgrid(X, Z)
    trees = ndi.map_coordinates(cover, [(Z - about["origin_m"][1]) / about["m_per_px"] - 0.5, (X - about["origin_m"][0]) / about["m_per_px"] - 0.5], order=1, mode="nearest")
    wooded = core + TREES_M * np.clip(trees * 1.4 - 0.2, 0, 1)
    rng = np.random.default_rng(20)
    rows, report = [], []
    for number, (name, k) in enumerate(KINDS.items()):
        size = FAR_SIZE if name == "ridge" else SIZE
        cell = FAR_FINE if name == "ridge" else CELL
        field = {"ridge": far, "cliff": core, "woods": wooded}[name]
        if name == "ridge":       # within the core map the far sheet lies lower
            fx = np.linspace(-size / 2, size / 2, field.shape[0])
            FX, FZ = np.meshgrid(fx, fx)
            inside = np.maximum(np.abs(FX), np.abs(FZ)) < SIZE / 2 - 20
            field = np.where(inside, sample(core, SIZE, CELL, FX, FZ, 1), field)
        reach_most = min(size / 2 - 200, 4200.0)
        side = np.arange(-reach_most, reach_most, k["step"])
        x, z = [v.ravel() for v in np.meshgrid(side, side)]
        x = x + rng.uniform(-0.5, 0.5, x.size) * k["step"]
        z = z + rng.uniform(-0.5, 0.5, z.size) * k["step"]
        at = lambda px, pz: sample(field, size, cell, px, pz, 1)
        # onto the highest spot along the wind nearby
        best, moved = at(x, z), np.zeros_like(x)
        for m in np.linspace(-0.5, 0.5, 9) * k["reach"]:
            h = at(x + WIND[0] * m, z + WIND[1] * m)
            moved = np.where(h > best, m, moved)
            best = np.maximum(best, h)
        x, z = x + WIND[0] * moved, z + WIND[1] * moved
        before = best - at(x - WIND[0] * k["reach"], z - WIND[1] * k["reach"])
        behind = best - at(x + WIND[0] * k["reach"], z + WIND[1] * k["reach"])
        good = (before > k["before"]) & (behind > k["behind"]) & (best > SEA + 12.0)
        if name == "woods":
            good &= sample(wooded - core, size, cell, x, z, 1) > TREES_M * 0.7
        else:
            bare = sample(wooded - core, SIZE, CELL, x, z, 1) < 3.0
            good &= bare | (np.maximum(np.abs(x), np.abs(z)) > SIZE / 2)
        p = np.stack([x, best, z], 1)[good]
        behind = behind[good]
        long = np.clip(behind / k["behind"] - 1.0, 0, 1) * (k["long"][1] - k["long"][0]) + k["long"][0]
        long *= rng.uniform(0.8, 1.2, len(long))
        # none of its snow through the road's own space: 9 m over it and below, 26 m to each side
        through = np.zeros(len(p), bool)
        for share in np.linspace(0.0, 1.0, 18):       # the way it flies, as in the shader
            flies = 1.1 * long
            wide = k["wide"] * flies * (0.10 + 0.90 * share ** 0.7)
            rise = wide * 0.55 + flies * 0.16 * (share - 1.1 * share ** 2)
            q = p + np.stack([WIND[0] * flies * share, rise, WIND[1] * flies * share], 1)
            d = q[:, None] - road[None]
            through |= ((np.hypot(d[..., 0], d[..., 2]) < 26.0 + wide[:, None]) & (d[..., 1] < 9.0 + wide[:, None]) & (d[..., 1] > -14.0 - wide[:, None])).any(1)
        p, long, behind = p[~through], long[~through], behind[~through]
        count, large = seen(p + np.array([0.0, 2.0, 0.0]), views[:, :3].copy(), views[:, 3:6].copy(), core, far, SIZE / 2, float(CELL), FAR_SIZE / 2, float(FAR_FINE), k["near"], k["far"])
        worth = large * long
        kept = []
        for i in np.argsort(-worth, kind="stable"):
            if worth[i] <= 0 or len(kept) >= k["most"]:
                break
            if all(np.hypot(*(p[i] - p[j])[[0, 2]]) > k["apart"] for j in kept):
                kept.append(i)
        for i in kept:
            rows.append((*p[i], long[i], number))
        report.append("%s: %d crests, %d clear of the road, %d seen, %d kept" % (name, good.sum(), len(p), (count > 0).sum(), len(kept)))
    print("\n".join(report))
    rows = np.array(rows)
    numbers = ", ".join("%.1f, %.1f, %.1f, %.1f" % tuple(r[:4]) for r in rows)
    kinds = ", ".join("%d" % r[4] for r in rows)
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write('[gd_resource type="Resource" load_steps=2 format=3]\n\n[ext_resource type="Script" path="res://scenes/tracks/the_drop/land/drop_plumes_map.gd" id="1_map"]\n\n'
                '[resource]\nscript = ExtResource("1_map")\nplaces = PackedVector4Array(%s)\nkinds = PackedByteArray(%s)\n' % (numbers, kinds))
    if "--preview" in sys.argv:
        from PIL import Image, ImageDraw
        half = 2600.0
        gx = np.linspace(-half, half, 1300)
        GX, GZ = np.meshgrid(gx, gx)
        H = np.where(np.maximum(np.abs(GX), np.abs(GZ)) < SIZE / 2 - 20, sample(core, SIZE, CELL, GX, GZ, 1), sample(far, FAR_SIZE, FAR_FINE, GX, GZ, 1))
        gz, gxx = np.gradient(H, gx[1] - gx[0])
        im = Image.fromarray(np.clip(130 + 60 * (gxx - gz), 0, 255).astype(np.uint8)).convert("RGB")
        draw = ImageDraw.Draw(im)
        to = lambda a, b: ((a + half) / half * 650, (b + half) / half * 650)
        draw.line([to(r[0], r[2]) for r in road], fill=(40, 40, 40), width=3)
        for r in rows:
            draw.line([to(r[0], r[2]), to(r[0] + WIND[0] * r[3], r[2] + WIND[1] * r[3])], fill=[(255, 60, 60), (255, 190, 0), (0, 200, 255)][int(r[4])], width=2)
        im.save(os.path.join(sys.argv[sys.argv.index("--preview") + 1], "plumes.png"))


if __name__ == "__main__":
    main()
