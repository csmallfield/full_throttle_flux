"""How high can the sea come under the road? Second half (sea_clearance.gd is the first, and says how to run them).

The sea's open waves come a whole number of times in 4,096 s and then start again, so that every height it ever has at a place is one
Fourier series: here it's worked out for the whole loop, an eighth of a second at a time, at a point every metre under the road and the walls.
The coast's waves keep another time, so they're added at the highest they can ever be. Waves move water sideways too: a point of water is held
against the lowest thing within a metre and a half of where it's carried.
Every wind direction (16) at the strongest the level lets the sea be, and the usual weather's. Fails below LEAST metres.

    python tools/the_drop/sea_clearance.py storm      the same for a storm's sea
"""
import json
import os
import sys

import numpy as np
from scipy import fft, ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
IN = os.path.join(HERE, "..", "..", ".godot", "the_drop_sea")
N, LOOP = 32768, 4096.0
LEAST = 0.15


WILD = "storm" in sys.argv[1:]
NAME = "storm_clear" if WILD else "clear"


def undersides(tri, x0, z0, w, h):
    """The lowest point of the meshes over each metre, on a grid four times as fine."""
    f = 4
    low = np.full((h * f, w * f), np.inf)
    for t in tri:
        a, b, c = t[:, [0, 2]]
        i0, j0 = np.floor((t[:, [0, 2]].min(0) - (x0 - 0.5, z0 - 0.5)) * f).astype(int)
        i1, j1 = np.ceil((t[:, [0, 2]].max(0) - (x0 - 0.5, z0 - 0.5)) * f).astype(int)
        X, Z = np.meshgrid((np.arange(i0, i1 + 1) + 0.5) / f + x0 - 0.5, (np.arange(j0, j1 + 1) + 0.5) / f + z0 - 0.5)
        det = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])
        ids = np.clip(np.floor((t[:, [0, 2]] - (x0 - 0.5, z0 - 0.5)) * f).astype(int), 0, (w * f - 1, h * f - 1))
        np.minimum.at(low, (ids[:, 1], ids[:, 0]), t[:, 1])          # the corners themselves
        if abs(det) < 1e-9:
            continue
        u = ((X - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (Z - a[1])) / det
        v = ((b[0] - a[0]) * (Z - a[1]) - (X - a[0]) * (b[1] - a[1])) / det
        inside = (u >= -0.02) & (v >= -0.02) & (u + v <= 1.02)
        y = t[0, 1] + u * (t[1, 1] - t[0, 1]) + v * (t[2, 1] - t[0, 1])
        J, I = np.meshgrid(np.arange(j0, j1 + 1), np.arange(i0, i1 + 1), indexing="ij")
        ok = inside & (I >= 0) & (J >= 0) & (I < w * f) & (J < h * f)
        np.minimum.at(low, (J[ok], I[ok]), y[ok])
    return low.reshape(h, f, w, f).min((1, 3))


def series(case, X, Z, shares):
    """x, y, z of the open sea's lift for each point and each of N times."""
    g = case["numbers"]
    table = np.array(g["table"]).reshape(-1, 6)
    kx, kz, tall, lean = (np.array(g[k]) for k in ("kx", "kz", "tall", "lean"))
    turns = np.round(table[:, 3]).astype(int)
    crowd, way = g["crowd"], g["way"]
    each = len(table) // 4
    sums = np.zeros((3, len(X), N), np.float32)
    for tile in range(4):
        part = range(tile * each, (tile + 1) * each)
        bins = np.zeros((3, len(X), N // 2 + 1), np.complex64)
        for i in part:
            if tall[i] <= 0.0004:
                continue
            at = np.exp(-1j * (kx[i] * X + kz[i] * Z + 2 * np.pi * table[i, 2])) * tall[i] * N / 2
            side = at * 1j * lean[i]                 # sin(a) is cos(a - 90 degrees)
            bins[1, :, turns[i]] += at
            bins[0, :, turns[i]] -= kx[i] * side
            bins[2, :, turns[i]] -= kz[i] * side
        one = fft.irfft(bins, N, axis=2, workers=-1) * shares[:, tile][None, :, None]
        if tile > 1:
            q = np.clip(sums[1] * crowd[0 if tile == 2 else 1], -2.5, 1.7)
            one *= np.exp(crowd[2] * (q - 0.5 * crowd[2]))[None]
        sums += one
    over = crowd[3] * np.clip(sums[1] * crowd[1], 0, 4) ** 2
    sums[0] += way[0] * over
    sums[2] += way[1] * over
    return sums


def highest(case, shares):
    """More than the open sea can ever rise at each of some points."""
    g = case["numbers"]
    tall = np.array(g["tall"]).reshape(4, -1).sum(1)
    grown = np.exp(g["crowd"][2] * 1.7)
    return shares @ (tall * (1, 1, grown, grown))


def main():
    about = json.load(open(os.path.join(IN, NAME + ".json"), encoding="utf-8"))
    x0, z0 = about["from"]
    w, h = about["size"]
    level = about["level"]
    tri = np.fromfile(os.path.join(IN, NAME + "_triangles.f32"), "<f4").reshape(-1, 3, 3).astype(float)
    low = undersides(tri, x0, z0, w, h) - level
    print("lowest point of the road and walls: %.3f m over the sea's level; %d m2 lower than 2 m" % (low.min(), (low < 2).sum()))
    near = ndi.minimum_filter(np.where(np.isfinite(low), low, 99.0), footprint=np.hypot(*np.mgrid[-2:3, -2:3]) <= 2.3)
    worst = []
    off = 0.0
    for k, case in enumerate(about["cases"]):
        rows = np.fromfile(os.path.join(IN, NAME + "_%02d.f32" % k), "<f4").reshape(h, w, -1)
        # this copy against the game's own numbers
        c = np.array(case["checks"])
        i, j, n = c[:, 0].astype(int), c[:, 1].astype(int), c[:, 2].astype(int)
        mine = series(case, x0 + i.astype(float), z0 + j.astype(float), rows[j, i, :4])
        off = max(off, np.abs(mine[:, np.arange(len(c)), n].T - c[:, 3:6])[rows[j, i, 5] > 0].max(initial=0))      # on land the sea is only a rest
        gap, top, spot = np.inf, -np.inf, (0, 0, 0, 0, 0)
        J, I = np.nonzero((near < 2.2) & (rows[..., 5] > 0))
        if WILD:       # big waves reach higher and carry water further: every point whose water could come to something low
            reach = ndi.minimum_filter(near, footprint=np.hypot(*np.mgrid[-16:17, -16:17]) <= 16)
            if (rows[..., 5] > 0).any():       # where it lies still
                gap = near[rows[..., 5] > 0].min()
            J, I = np.nonzero((reach < highest(case, rows[..., :4]) + rows[..., 4] + LEAST) & (rows[..., 5] > 0))
        for a in range(0, len(J), 64):
            jj, ii = J[a:a + 64], I[a:a + 64]
            lift = series(case, x0 + ii.astype(float), z0 + jj.astype(float), rows[jj, ii, :4])
            coast = rows[jj, ii, 4]
            up = lift[1] + coast[:, None]
            tx = np.clip(np.round(ii[:, None] + lift[0]).astype(int), 0, w - 1)
            tz = np.clip(np.round(jj[:, None] + lift[2]).astype(int), 0, h - 1)
            here = near[tz, tx] - up
            if WILD:       # the coast's crests are carried ahead too, by up to 0.27 of their height
                ahead = rows[jj, ii, 6:8] * coast[:, None] * 0.27
                tx2 = np.clip(np.round(ii[:, None] + lift[0] + ahead[:, :1]).astype(int), 0, w - 1)
                tz2 = np.clip(np.round(jj[:, None] + lift[2] + ahead[:, 1:]).astype(int), 0, h - 1)
                here = np.minimum(here, near[tz2, tx2] - up)
            top = max(top, up[near[tz, tx] < 2].max(initial=-np.inf))
            q = np.unravel_index(np.argmin(here), here.shape)
            if here[q] < gap:
                gap = here[q]
                spot = (x0 + ii[q[0]], z0 + jj[q[0]], q[1] * LOOP / N, up[q], coast[q[0]])
        worst.append(gap)
        print("wind to %5.1f deg, strength %.2f: least gap %.3f m at (%d, %d), %.1f s, water %.3f m up there (coast's share %.3f); highest under the road %.3f m"
              % (case["way_deg"], case["strength"], gap, spot[0], spot[1], spot[2], spot[3], spot[4], top))
    print("this copy of the waves is within %.4f m of the game's (%d checks, those in the water count)" % (off, sum(len(c["checks"]) for c in about["cases"])))
    good = min(worst) >= LEAST and off < 0.01
    print("SEA CLEARANCE" + (", STORM" if WILD else "") + ": %s, least gap %.3f m" % ("PASS" if good else "FAIL", min(worst)))
    sys.exit(0 if good else 1)


if __name__ == "__main__":
    main()
