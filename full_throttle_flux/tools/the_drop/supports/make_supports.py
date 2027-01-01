"""Step 2 of The Drop's track supports: works out where the road needs holding up and builds every wall, girder, pier and footing.

    godot --headless --path . -s res://tools/the_drop/supports/dump_road.gd     (step 1, only when the track changes)
    python tools/the_drop/supports/make_supports.py                              (after every make_land.py)
    godot --headless --path . -s res://tools/the_drop/supports/bake_supports.gd  (step 3)

Reads the road's own meshes (its underside is measured, not assumed), track_samples.json, the land's height map and land_config.json.
Writes .godot/the_drop_supports/supports.bin for step 3, and supports_report.json beside this file.

Each edge of the road is looked at by itself, every 2 m:
  gap under TOUCH_M      nothing: it lies on the ground
  up to WALL_M           an anchored retaining wall under the edge, with a coping, pilasters, anchor plates and a snow bank at its foot
  more                   (or to the sea, where it stands in water) open: a steel edge girder on concrete piers, with abutments where it begins and ends. A pier has a column for each
                         open edge. Its crosshead runs into the hill on the other side, and tall single columns are strutted back to the rock.
Everything stays in the road's banked frame at or under TOP_M, where the outer walls' undersides are (-2.13 to -2.64 m), so
check_clearance.gd needs no exception. The slab between them is at -1.9 m: nothing touches it.
"""
import json
import os
import sys

import numpy as np
from numba import njit
from PIL import Image
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(HERE, ".."))
from make_land import CELL, SEA, SIZE, sample      # noqa: E402

WORK = os.path.join(ROOT, ".godot", "the_drop_supports")
TOP_M = -2.06
TOUCH_M, WALL_M = 0.12, 8.0
# By side, -1 left: metres from the road's middle. The track's walls end at 27.1 to 27.5 m on the left and at 28.6 m on the right.
EDGE = {-1: 26.8, 1: 28.0}                     # where a retaining wall's face stands
GIRDER = {-1: (23.5, 26.7), 1: (24.7, 27.9)}   # inner and outer side of an edge girder
SEATS = {-1: 25.1, 1: 26.3}                    # its middle
HEAD = {-1: 26.5, 1: 27.7}                     # the end of a pier's crosshead
COLUMN = 19.0
SPACING = {1: 26.0, 2: 36.0}   # between piers, by how many edges are open
CHUNK = 160.0


def lin(*c):
    return tuple(((v + 0.055) / 1.055) ** 2.4 if v > 0.04 else v / 12.92 for v in c)


CONC, CONC2 = lin(.60, .605, .61), lin(.52, .53, .54)
WHITE, GREY, GUN = lin(.86, .87, .88), lin(.47, .49, .51), lin(.20, .21, .23)
RED, SNOW, ICE = lin(.80, .23, .09), (1.0, 1.0, 1.0), lin(.86, .91, .95)
KIND = {"conc": 0.0, "plain": 0.15, "steel": 0.5, "snow": 1.0}

rows = np.array(json.load(open(os.path.join(HERE, "..", "track_samples.json")))["rows"])
N = len(rows) - (1 if np.hypot(*(rows[0, [1, 3]] - rows[-1, [1, 3]])) < 1.0 else 0)
D, C, R, U = rows[:N, 0], rows[:N, 1:4], rows[:N, 4:7], rows[:N, 7:10]
F = np.cross(R, U)
F *= np.sign(np.sum(F * (np.roll(C, -1, 0) - C), 1))[:, None]
Y = np.array([0.0, 1.0, 0.0])
FLAT = np.array([1.0, 0.0, 1.0])
_f = os.path.join(ROOT, "recipes", "the_drop", "fields")
_a = json.load(open(os.path.join(_f, "terrain.json")))
H = np.fromfile(os.path.join(_f, _a["image"]), "<u2").reshape(_a["size_px"], -1) / 65535.0 * (_a["range"][1] - _a["range"][0]) + _a["range"][0]


def ground(x, z):
    return sample(H, SIZE, CELL, np.atleast_1d(np.asarray(x, float)), np.atleast_1d(np.asarray(z, float)))


def g1(p):
    return float(ground(p[0], p[2])[0])


_shape = np.asarray(Image.open(os.path.join(ROOT, "scenes", "tracks", "the_drop", "land", "textures", "map_shape.png")))[..., 3]


def snowy(p, reach=3.0):
    """0..1: how much of the ground round a place is snow, not bare rock."""
    a = np.arange(8) * np.pi / 4
    x = np.clip(np.r_[p[0], p[0] + np.cos(a) * reach] + SIZE / 2, 0, SIZE - 1).astype(int)
    z = np.clip(np.r_[p[2], p[2] + np.sin(a) * reach] + SIZE / 2, 0, SIZE - 1).astype(int)
    return float((_shape[z, x] < 128).mean())


def flat(v):
    v = v * FLAT
    return v / np.linalg.norm(v)


# ------------------------------------------------------------------ the road's underside
road = np.concatenate([np.fromfile(os.path.join(WORK, k + ".f32"), "<f4").reshape(-1, 3, 3).astype(float) for k in ("groundGeo", "wallLeftGeo", "wallRightGeo")])
_tree = cKDTree(road.mean(1))


@njit
def _low(o, u, tris, idx):
    best = 1e9
    for q in idx:
        a = tris[q, 0]
        e1, e2 = tris[q, 1] - a, tris[q, 2] - a
        p = np.cross(u, e2)
        det = np.dot(e1, p)
        if abs(det) < 1e-12:
            continue
        t = o - a
        v = np.dot(t, p) / det
        if v < -1e-6 or v > 1 + 1e-6:
            continue
        qv = np.cross(t, e1)
        w = np.dot(u, qv) / det
        if w < -1e-6 or v + w > 1 + 1e-6:
            continue
        s = np.dot(e2, qv) / det
        if -3.6 < s < 0.5 and s < best:          # not the road on another level
            best = s
    return best


def underside(lat):
    """Height of the road's lowest face in its own frame, at every sample."""
    out = np.zeros(N)
    for i in range(N):
        o = C[i] + R[i] * lat
        out[i] = _low(o, U[i], road, np.array(_tree.query_ball_point(o, 42.0)))
    out[out > 1e8] = np.nan
    i = np.arange(N)
    ok = ~np.isnan(out)
    return np.interp(i, i[ok], out[ok])


LATS = sorted({s * v for s in (-1, 1) for v in (EDGE[s], *GIRDER[s])})
UNDER = {v: underside(v) for v in LATS}
TOPS = {v: np.minimum(UNDER[v] + 0.03, TOP_M) for v in LATS}


def P(i, lat, h):
    i %= N
    return C[i] + R[i] * lat + U[i] * h


# ------------------------------------------------------------------ meshes
class Mesh:
    """Corners with: place, normal, colour and kind, metres along and up the face, and (light left under the road, snow allowed)."""

    def __init__(self):
        self.v, self.n, self.c, self.uv, self.x, self.f, self.k = [], [], [], [], [], [], 0

    def poly(self, pts, color, kind="conc", shade=1.0, snow=1.0, uv=None, normals=None, away=None):
        """A flat face. away: a point behind it, to turn it the right way."""
        pts = np.asarray(pts, float)
        n = np.cross(pts[1] - pts[0], pts[2] - pts[0])
        if len(pts) > 3:
            n = n + np.cross(pts[2] - pts[0], pts[3] - pts[0])
        l = np.linalg.norm(n)
        if l < 1e-6:
            return
        n = n / l
        m = len(pts)
        shade = np.broadcast_to(shade, m)
        if away is not None and np.dot(n, pts.mean(0) - away) < 0:
            pts, n, shade = pts[::-1], -n, shade[::-1]
            uv = uv[::-1] if uv is not None else None
            normals = normals[::-1] if normals is not None else None
        if uv is None:
            a = np.cross(Y, n)
            a = a / np.linalg.norm(a) if np.linalg.norm(a) > 0.05 else np.array([1.0, 0, 0])
            b = np.cross(n, a)
            uv = np.c_[pts @ a, pts @ b]
        self.v += list(pts)
        self.n += list(normals) if normals is not None else [n] * m
        self.c += [(*color, KIND[kind])] * m
        self.uv += [tuple(q) for q in uv]
        self.x += [(float(s), float(snow)) for s in shade]
        self.f += [(self.k, self.k + q + 2, self.k + q + 1) for q in range(m - 2)]     # Godot's front faces turn clockwise
        self.k += m

    def loft(self, sections, color, kind="conc", caps=(True, True), shade=None, snow=1.0):
        """sections: rings of points, one after the other."""
        s = [np.asarray(q, float) for q in sections]
        shade = shade or [1.0] * len(s)
        for k in range(len(s) - 1):
            mid = (s[k].mean(0) + s[k + 1].mean(0)) / 2
            for a in range(len(s[k])):
                b = (a + 1) % len(s[k])
                self.poly([s[k][a], s[k][b], s[k + 1][b], s[k + 1][a]], color, kind, [shade[k], shade[k], shade[k + 1], shade[k + 1]], snow, away=mid)
        whole = np.concatenate(s).mean(0)
        for on, k in zip(caps, (0, -1)):
            if on:
                self.poly(s[k], color, kind, shade[k], snow, away=whole)

    def bar(self, a, b, w, h, color, kind="steel", up=Y, shade=1.0, snow=1.0, caps=False):
        a, b = np.asarray(a, float), np.asarray(b, float)
        d = b - a
        l = np.linalg.norm(d)
        if l < 0.05:
            return
        d = d / l
        s = np.cross(d, up)
        s = s / np.linalg.norm(s) if np.linalg.norm(s) > 1e-3 else np.array([1.0, 0, 0])
        t = np.cross(s, d)

        def ring(p):
            return [p + s * w / 2 + t * h / 2, p - s * w / 2 + t * h / 2, p - s * w / 2 - t * h / 2, p + s * w / 2 - t * h / 2]
        self.loft([ring(a), ring(b)], color, kind, (caps, caps), [shade, shade], snow)

    def grid(self, pts, color, kind="snow", shade=1.0):
        """pts: rows x columns x 3, smooth, facing up. Kept under the space the ships fly in."""
        p = np.asarray(pts, float)
        q = p.reshape(-1, 3)
        for _ in range(3):
            h, i = height_in(q, wide=33.5)
            up = h > -2.25
            q[up] -= U[i[up]] * (h[up] + 2.3)[:, None]
        p = q.reshape(p.shape)
        n = np.cross(np.gradient(p, axis=0), np.gradient(p, axis=1))
        n *= np.sign(n[..., 1] + 1e-9)[..., None]
        n /= np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-9)
        for j in range(p.shape[0] - 1):
            for i in range(p.shape[1] - 1):
                q = [(j, i), (j, i + 1), (j + 1, i + 1), (j + 1, i)]
                pp = np.array([p[k] for k in q])
                self.poly(pp, color, kind, shade, 1.0, pp[:, [0, 2]], np.array([n[k] for k in q]), pp.mean(0) - Y)


near, far = {}, {}


def at(i):
    k = int(D[i % N] // CHUNK)
    return near.setdefault(k, Mesh()), far.setdefault(k, Mesh())


rng = np.random.default_rng(7)
_n1 = np.convolve(rng.normal(size=N + 40), np.hanning(13), "same")[20:20 + N]
_n1 = (_n1 - _n1.min()) / np.ptp(_n1)


def ring4(c, f, r, a, b, cut=0.0):
    """A rectangle a along f, b along r, with its corners cut."""
    if cut <= 0:
        return [c + f * x * a / 2 + r * y * b / 2 for x, y in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
    out = []
    for x, y in ((1, 1), (-1, 1), (-1, -1), (1, -1)):
        q = [c + f * x * (a / 2 - cut) + r * y * b / 2, c + f * x * a / 2 + r * y * (b / 2 - cut)]
        out += q[::-1] if x * y > 0 else q
    return out


def level(p, y):
    return np.array([p[0], y, p[2]])


# ------------------------------------------------------------------ where what stands
gap = {}
for side in (-1, 1):
    e = C + R * (side * EDGE[side]) + U * UNDER[side * EDGE[side]][:, None]
    gap[side] = e[:, 1] - np.maximum(ground(e[:, 0], e[:, 2]), SEA)      # a road low over the water gets a sea wall


def runs(on):
    out, k = [], 0
    on = np.r_[on, False]
    while k < N:
        if on[k]:
            j = k
            while on[j]:
                j += 1
            out.append((k, j - 1))
            k = j
        k += 1
    return out


open_, wall_ = {}, {}
for side in (-1, 1):
    on = gap[side] > WALL_M
    for a, b in runs(~on):
        if 0 < a and b < N - 1 and (b - a) < 10 and gap[side][a:b + 1].min() > 3.0:      # a short knoll doesn't break a viaduct
            on[a:b + 1] = True
    for a, b in runs(on):
        if b - a < 9:                                                                    # under 18 m: a wall does it
            on[a:b + 1] = False
    open_[side] = on
    wall_[side] = ~on & (gap[side] > TOUCH_M)
    for a, b in runs(~wall_[side] & ~on):
        if b - a < 3:
            wall_[side][a:b + 1] = True

report = {"piers": 0, "columns": 0, "struts": 0, "in_water": 0, "wall_m": 0, "girder_m": 0, "dropped": [], "tallest_m": 0.0, "list": []}
SEAT = {}         # bottom of a girder in the frame, by (side, sample)
piers = []        # samples


def near_other_road(p0, p1, reach, i):
    """Whether something between two points comes into the space of another part of the lap."""
    q = p0 - C
    off = np.abs(np.arange(N) - i % N)
    close = np.flatnonzero((np.hypot(q[:, 0], q[:, 2]) < 60) & (np.minimum(off, N - off) * 2.0 > 90))
    for j in close:
        for t in np.linspace(0, 1, 40):
            o = p0 + (p1 - p0) * t - C[j]
            if abs(o @ F[j]) < 3.5 + reach and abs(o @ R[j]) < 31.5 + reach and -2.6 - reach < o @ U[j] < 19.5:
                return True
    return False


for a, b in runs(open_[-1] | open_[1]):
    apart = SPACING[2] if (open_[-1] & open_[1])[a:b + 1].mean() > 0.4 else SPACING[1]
    k = max(1, round((b - a) * 2.0 / apart))
    piers += [int(round(a + (b - a) * (q + 0.5) / k)) for q in range(k)]


def height_in(p, far_from=None, wide=31.3):
    """Highest the points come in the frame of any sample they are beside (-99: beside none), and that sample. far_from: leave out the lap round it."""
    p = np.atleast_2d(p)
    best, where = np.full(len(p), -99.0), np.full(len(p), -1)
    for i in np.flatnonzero(np.min(np.linalg.norm(C[:, None, [0, 2]] - p[None, :: max(1, len(p) // 400)][:, :, [0, 2]], axis=2), 1) < 60):
        if far_from is not None and min(abs(i - far_from), N - abs(i - far_from)) < 45:
            continue
        q = p - C[i]
        h = np.where((np.abs(q @ F[i]) < 1.7) & (np.abs(q @ R[i]) < wide), q @ U[i], -99.0)
        h[h > 19.3] = -99.0
        where = np.where(h > best, i, where)
        best = np.maximum(best, h)
    return best, where


def girder_depth(i):
    d = min([min(abs(i - p), N - abs(i - p)) * 2.0 for p in piers] or [99])
    return 1.9 + 1.0 * max(0.0, 1 - d / 9.0) ** 1.6      # deeper over the piers


depth = np.array([girder_depth(i) for i in range(N)])


# ------------------------------------------------------------------ edge girders
def girder(s, a, b):
    report["girder_m"] += (b - a) * 2
    a0, b0 = a - 1, b + 1            # its ends lie in the abutments
    inn, out, mid_, zo = s * GIRDER[s][0], s * GIRDER[s][1], s * SEATS[s], 0.35
    top, low = {}, {}
    for i in range(a0, b0 + 1):
        t0, t1 = TOPS[inn][i % N], TOPS[out][i % N]
        low[i] = SEAT[(s, i % N)] = min(t0, t1) - depth[i % N]
        top[i] = (P(i, inn + s * zo, t0), P(i, out - s * zo, t1))
    for lod in (0, 1):
        ks = list(range(a0, b0, 1 if lod == 0 else 3)) + [b0]
        for i, j in zip(ks, ks[1:]):
            m = at(i)[lod]
            mid = (P(i, mid_, low[i] + 0.8) + P(j, mid_, low[j] + 0.8)) / 2
            uv = [(i * 2.0, 0), (j * 2.0, 0), (j * 2.0, 2.4), (i * 2.0, 2.4)]
            # webs, standing back between the flanges
            m.poly([P(i, out - s * zo, low[i]), P(j, out - s * zo, low[j]), top[j][1], top[i][1]], WHITE, "steel", [.95, .95, .6, .6], 0.0, uv, away=mid)
            m.poly([P(i, inn + s * zo, low[i]), P(j, inn + s * zo, low[j]), top[j][0], top[i][0]], WHITE, "steel", [.7, .7, .35, .35], 0.0, uv, away=mid)
            m.poly([P(i, inn, low[i]), P(i, out, low[i]), P(j, out, low[j]), P(j, inn, low[j])], GREY, "steel", .8, 0.0, away=mid)
            for lat, sh in ((out, .9), (inn, .6)):          # the bottom flange's lip, 0.3 m thick, and the ledge on it
                k = lat - np.sign(lat - mid_) * zo
                m.poly([P(i, lat, low[i]), P(j, lat, low[j]), P(j, lat, low[j] + .3), P(i, lat, low[i] + .3)], GREY, "steel", sh, 0.0, away=mid)
                m.poly([P(i, lat, low[i] + .3), P(j, lat, low[j] + .3), P(j, k, low[j] + .3), P(i, k, low[i] + .3)], GREY, "steel", sh, 1.0, away=mid - U[i % N] * 30)
            if lod == 0 and (i - a0) % 2 == 0:              # stiffeners
                m.bar(P(i, out - s * .17, low[i] + .3), P(i, out - s * .17, TOPS[out][i % N] - .02), .12, .34, WHITE, up=R[i % N], shade=.8, snow=0.0)
    # floor beams from the girder to the other side, or into the hill, and the two pipes they carry
    for i in range(a, b + 1, 3):
        q, end = i % N, -GIRDER[-s][0]
        for v in np.arange(GIRDER[s][0] - 2, -GIRDER[-s][0], -1.0):
            o = P(i, s * v, -2.95)
            if g1(o) > o[1] + .3:
                end = v
                break
        if end == -GIRDER[-s][0] and open_[-s][q] and s > 0:
            continue                                        # the left edge has made this one
        at(i)[0].bar(P(i, s * GIRDER[s][0], TOP_M - .46), P(i, s * end, TOP_M - .46), .5, .9, GREY, up=U[q], shade=.5, snow=0.0)
    for lat, col, r in ((GIRDER[s][0] - 1.3, GUN, .28), (GIRDER[s][0] - 2.1, WHITE, .2)):
        line = [(i, P(i, s * lat, TOP_M - .95 - r)) for i in range(a, b + 1, 2)]
        for (i, p), (_, q) in zip(line, line[1:]):
            if g1(p) < p[1] - 1:
                at(i)[0].bar(p, q, r * 2, r * 2, col, shade=.6, snow=0.0)


# ------------------------------------------------------------------ piers
def foot_heights(c, f, r, a, b):
    return np.array([g1(c + f * x * a / 2 + r * y * b / 2) for x in (-1, 0, 1) for y in (-1, 0, 1)])


def mound(ms, c, f, r, a, b, high, wide):
    """Snow lying round a block on the ground."""
    n = 14
    t = np.arange(n + 1) * 2 * np.pi / n
    wob = np.random.default_rng(int(abs(c[0] * 7 + c[2] * 13))).uniform(.6, 1.25, n)
    wob = np.r_[wob, wob[0]]
    ring = []
    for q, up in ((-0.35, 1.0), (.35, .55), (1.0, -1)):
        row = []
        for k in range(n + 1):
            edge = 1 / max(abs(np.cos(t[k])) / (a / 2), abs(np.sin(t[k])) / (b / 2))
            p = c + (f * np.cos(t[k]) + r * np.sin(t[k])) * (edge * .96 + wide * wob[k] * max(q, 0) + min(q, 0))
            row.append(level(p, g1(p) + (high * wob[k] * up if up > 0 else -.35)))
        ring.append(row)
    for m in ms:
        m.grid(ring, SNOW)


def collar(ms, c, radius, tall):
    """Ice frozen round a pier in the sea: a lumpy shelf the waves run up."""
    n = 22
    w = np.random.default_rng(int(abs(c[0] * 3 + c[2] * 5))).uniform(0, 1, n)
    w = np.convolve(np.tile(w, 3), [.25, .5, .25], "same")[n:2 * n]
    w = np.r_[w, w[0]]
    t = np.arange(n + 1) * 2 * np.pi / n
    ring = []
    for q, up in ((-.5, 1.55), (.28, 1.25), (.62, .75), (.86, .05), (1.0, -3.2)):
        row = []
        for a, v in zip(t, w):
            d = radius + q * (2.2 + 3.4 * v)
            row.append([c[0] + np.cos(a) * d, SEA + (up * (.8 + .5 * v) * tall if up > .5 else up), c[2] + np.sin(a) * d])
        ring.append(row)
    for m in ms:
        m.grid(ring, ICE)


def pier(i):
    q = i % N
    f = flat(F[q])
    r = np.cross(f, Y)
    r = r * np.sign(r @ R[q])
    ms = at(i)
    sides = [s for s in (-1, 1) if open_[s][q]]
    seat = {s: SEAT[(s, q)] - .38 for s in sides}

    def line(lat):                  # top of the crosshead
        return np.interp(lat, [-SEATS[-1], SEATS[1]], [seat[-1], seat[1]]) if len(sides) == 2 else seat[sides[0]]
    cols = []
    for s in sides:
        top = P(i, s * COLUMN, line(s * COLUMN) - 2.6)
        if near_other_road(top, level(top, g1(top)), 1.9, i):
            report["dropped"].append([round(float(D[q])), s])
        else:
            cols.append((s, top))
    if not cols:
        return False
    # the crosshead: from the outer end of each open edge; on a closed one until it's well into the hill
    lo, hi = -HEAD[-1], HEAD[1]
    if len(sides) == 1:
        s, end = sides[0], -HEAD[-sides[0]]
        for v in np.arange(16.0, -27.0, -1.0):
            o = P(i, s * v, line(0) - .5)
            if g1(o) > o[1] + 1.2:
                end = v - 2.0
                break
        lo, hi = sorted((s * HEAD[s], s * max(end, -HEAD[-s])))
    stations = sorted({v for v in (lo, -23.0, -COLUMN - 1.6, -COLUMN + 1.6, -8.0, 8.0, COLUMN - 1.6, COLUMN + 1.6, 23.0, hi) if lo <= v <= hi})

    def thick(v):
        return np.interp(abs(v), [0, 8, 17, 21, 27], [2.3, 2.4, 3.3, 3.3, 1.5])

    def section(v, w=3.2, cut=.18):
        t, b, a, k = line(v), line(v) - thick(v), F[q] * w / 2, F[q] * cut
        return [P(i, v, t) + a - k, P(i, v, t - cut) + a, P(i, v, b + cut) + a, P(i, v, b) + a - k, P(i, v, b) - a + k, P(i, v, b + cut) - a, P(i, v, t - cut) - a, P(i, v, t) - a + k]
    for m in ms:
        m.loft([section(v) for v in stations], CONC, "plain", shade=[.8 if abs(v) > 20 else .5 for v in stations], snow=.8)
    for s in sides:
        v = s * HEAD[s]
        t, b, a, e = line(v), line(v) - thick(v), F[q] * 1.35, R[q] * s * .14
        plate = [P(i, v, t - .15) + a, P(i, v, b + .15) + a, P(i, v, b + .15) - a, P(i, v, t - .15) - a]
        for m in ms:                 # a red plate on the end
            m.loft([plate, [p + e for p in plate]], RED, "steel", (False, True), snow=0.0)
        c = P(i, s * SEATS[s], seat[s] - .03)
        for w in (-.85, .85):        # bearings under the girder
            o = c + F[q] * w
            ms[0].loft([ring4(o, F[q], R[q], 1.24, 1.24), ring4(o + U[q] * .2, F[q], R[q], 1.24, 1.24)], GREY, "steel", (False, True), snow=0.0)
            ms[0].loft([ring4(o + U[q] * .2, F[q], R[q], .96, .96), ring4(o + U[q] * .43, F[q], R[q], .96, .96)], GUN, "steel", (False, False), snow=0.0)
        ms[1].loft([ring4(c, F[q], R[q], 2.8, 1.2), ring4(c + U[q] * .43, F[q], R[q], 2.8, 1.2)], GUN, "steel", (False, False), snow=0.0)
    # columns with their footings
    feet = {}
    for s, top in cols:
        top[1] += .6

        def wide(y):
            return 2.9 + (top[1] - y) / 40

        def deep(y):
            return 2.3 + (top[1] - y) / 34
        fh = foot_heights(top, f, r, 5.4, 5.0)
        wet = fh.min() < SEA + 1.0
        tall = top[1] - (SEA if wet else fh.min())
        cap = min(SEA + 2.7, top[1] - .5)          # the top of a caisson: lower where the road runs right over the water
        floor = cap - .1 if wet else fh.min() - 1.5
        ys = [top[1]] + list(np.arange(top[1] - 6, floor + 2, -12.0)) + [floor]
        for lod, m in enumerate(ms):
            use = ys if lod == 0 else [ys[0], ys[-1]]
            m.loft([ring4(level(top, y), f, r, wide(y), deep(y), .0 if lod else .28) for y in use], CONC, "conc", (False, False), [.62 if y > top[1] - 1 else 1.0 for y in use], snow=0.0)
        report["columns"] += 1
        report["tallest_m"] = max(report["tallest_m"], round(float(tall), 1))
        if tall > 9:                 # a red band near its head, a ladder on the inner side
            for lod, m in enumerate(ms):
                m.loft([ring4(level(top, y), f, r, wide(y) + .1, deep(y) + .1, .0 if lod else .28) for y in (top[1] - 3.4, top[1] - 4.6)], RED, "steel", (False, False), snow=0.0)
            for w in (-.24, .24):
                e = [level(top, y) - r * s * (deep(y) / 2 + .16) + f * w for y in (top[1] - .4, max(fh.max(), floor))]
                ms[0].bar(e[0], e[1], .07, .07, GUN, up=f, snow=0.0)
        c = level(top, 0)
        if wet:
            report["in_water"] += 1

            def oct_(y, rad):
                return [c + Y * y + (f * np.cos(t) + r * np.sin(t)) * rad for t in np.arange(8) * np.pi / 4 + np.pi / 8]
            for m in ms:
                m.loft([oct_(fh.min() - 1.5, 5.0), oct_(cap - .8, 4.7)], CONC2, "plain", (False, False), snow=0.0)
                m.loft([oct_(cap - .8, 5.1), oct_(cap, 5.1)], CONC, "conc", (True, True))
            collar(ms, c, 4.7, min(1.0, (cap - SEA - .7) / 1.9))
            feet[s] = cap
            print("in the sea at %d: cap %.1f m over it, deck %.1f" % (D[q], cap - SEA, top[1] - SEA))
        else:
            fa, fb = wide(fh.mean()) + 2.4, deep(fh.mean()) + 2.4
            h = foot_heights(top, f, r, fa, fb)
            up = min(np.percentile(h, 70) + .7, top[1] - 1.5)
            for m in ms:
                m.loft([ring4(c + Y * (h.min() - 1.8), f, r, fa, fb), ring4(c + Y * up, f, r, fa, fb)], CONC2, "plain", (False, True))
            if np.ptp(h) < 5.0 and snowy(c, 5.0) > .7:
                mound(ms, c, f, r, fa, fb, .9, 2.6)
            feet[s] = up
    at_ = dict(cols)
    if len(at_) == 2:                # cross beams and steel crosses between two columns
        l, rr = at_[-1], at_[1]
        head = min(l[1], rr[1])
        room = head - max(feet.values())
        k = int(np.ceil(room / 15.0)) if room > 9 else 0
        levels = [head - .3] + [head - room * (z + 1) / k + (1.6 if z == k - 1 else 0) for z in range(k)] if k else []
        for y in levels[1:]:
            for m in ms:
                m.bar(level(l, y) + r, level(rr, y) - r, 1.5, 1.7, CONC, "conc")
        for y0, y1 in zip(levels, levels[1:]):
            y0, y1 = y0 - .8, y1 + .8
            a_, d_ = level(l, y0) + r * 1.05, level(l, y1) + r * 1.05
            c_, b_ = level(rr, y0) - r * 1.05, level(rr, y1) - r * 1.05
            for lod, m in enumerate(ms):
                m.bar(a_, b_, .55, .6, WHITE, up=f, snow=.6)
                m.bar(c_ + f * .02, d_ + f * .02, .5, .55, WHITE, up=f, snow=.6)
                mid = (a_ + b_) / 2
                m.loft([ring4(mid - f * .36, r, Y, 2.0, 1.5), ring4(mid + f * .36, r, Y, 2.0, 1.5)], GREY, "steel", snow=0.0)
                if lod == 0:
                    for e, x in ((a_, 1), (b_, -1), (c_, -1), (d_, 1)):
                        m.loft([ring4(e + r * x * .1 - f * .34, r, Y, 1.1, 1.7), ring4(e + r * x * .1 + f * .34, r, Y, 1.1, 1.7)], GREY, "steel", snow=0.0)
    else:                            # one column alone is held back to the hill
        s, top = cols[0]
        y = top[1] - 9.0
        while y > feet[s] + 5:
            hit = None
            for t in np.arange(1.0, 30.0, .5):
                o = level(top, y) - r * s * t
                if g1(o) > y + .3:
                    hit = o
                    break
            if hit is not None and not near_other_road(level(top, y), hit, 1.2, i):
                a = level(top, y) - r * s * 1.1
                for lod, m in enumerate(ms):
                    m.bar(a, hit, .9, 1.1, WHITE)
                    m.loft([ring4(hit - Y * 1.4 + r * s * .3, f, r, 2.6, 1.8), ring4(hit + Y * 1.2 + r * s * .3, f, r, 2.6, 1.8)], CONC2, "plain")
                    if lod == 0:
                        m.loft([ring4(a - Y * .9 - r * s * .05, f, r, 1.7, .5), ring4(a + Y * .9 - r * s * .05, f, r, 1.7, .5)], GREY, "steel")
                report["struts"] += 1
            y -= 13.0
    report["piers"] += 1
    report["list"].append([round(float(D[q])), sides, len(cols), round(float(max(t[1] - g1(t) for _, t in cols)), 1)])
    return True


# ------------------------------------------------------------------ walls
def wall(s, a, b):
    report["wall_m"] += (b - a) * 2
    ks = list(range(a, b + 1))
    if len(ks) < 2:
        return
    face = {}
    for i in ks:
        o = flat(R[i % N]) * s
        t = P(i, s * EDGE[s], TOPS[s * EDGE[s]][i % N])
        low = g1(t)
        for _ in range(2):
            p = t + o * (t[1] - low) / 12
            low = min(g1(p), g1(p + o * .8), low)
        low = min(max(low, SEA - 6) - 1.2, t[1] - .5)
        lean = 12.0
        if height_in(np.array([level(t + o * (k / lean + 1.2), t[1] - k) for k in np.linspace(0, t[1] - low, 9)]), i)[0].max() > -2.2:
            lean = 1e6                            # upright where another stretch of road passes its foot
        face[i] = (t, level(t + o * (t[1] - low) / lean, low), o)
    for lod in (0, 1):
        kk = list(range(a, b, 1 if lod == 0 else 2)) + [b]
        for i, j in zip(kk, kk[1:]):
            m = at(i)[lod]
            (t0, l0, o0), (t1, l1, o1) = face[i], face[j]
            back = (t0 + l1) / 2 - o0 * 3
            m.poly([l0, l1, t1, t0], CONC, "conc", [1, 1, .72, .72], 0.0, [(i * 2.0, l0[1] - t0[1]), (j * 2.0, l1[1] - t1[1]), (j * 2.0, 0), (i * 2.0, 0)], away=back)
            w, z = .42, Y * .75       # coping
            u0, u1 = t0 + (R[i % N] * s - U[i % N] * .1) * w, t1 + (R[j % N] * s - U[j % N] * .1) * w
            m.poly([u0 - z, u1 - z, u1, u0], WHITE, "steel", .95, 0.0, [(i * 2.0, 0), (j * 2.0, 0), (j * 2.0, .75), (i * 2.0, .75)], away=back)
            m.poly([t0, t1, u1, u0], WHITE, "steel", .8, 1.0, away=back - Y * 20)
            m.poly([t0 - z, t1 - z, u1 - z, u0 - z], CONC, "conc", .5, 0.0, away=back + Y * 40)
    for i in ks[2:-2]:
        t, l, o = face[i]
        h, along = t[1] - g1(l), np.cross(o, Y)
        if i % 6 == 0 and h > 2.2:                # a pilaster every 12 m
            for m in at(i):
                m.loft([ring4(t - Y * .75 + o * .1, along, o, 1.1, .5), ring4(l + o * .45, along, o, 1.5, 1.3)], CONC2, "plain", (False, False), snow=0.0)
        elif i % 3 == 0 and h > 4.2:              # anchor plates between
            for y in np.arange(2.3, h - 1.2, 2.6):
                c = t + (l - t) * y / (t[1] - l[1])
                m = at(i)[0]
                m.loft([ring4(c - o * .05, along, Y, 1.05, 1.05), ring4(c + o * .16, along, Y, 1.05, 1.05)], CONC2, "plain", (False, True))
                m.loft([ring4(c + o * .16, along, Y, .46, .46), ring4(c + o * .3, along, Y, .34, .34)], RED, "steel", (False, True), snow=0.0)
    # snow against the foot
    row = []
    for i in ks:
        t, l, o = face[i]
        g = g1(l)
        steep = abs(g1(l + o * 4) - g) / 4
        high = min(.35 + 1.9 * _n1[i % N], max(t[1] - g, 0) * .5) * np.clip(1.5 - steep * 1.7, 0, 1) * (g > SEA + .5) * max(0, snowy(l + o * 2) * 1.6 - .6) * min(1, (i - a) / 2, (b - i) / 2)
        wide = 1.6 + high * 1.6
        c = []
        if g < SEA + .3:             # in the sea: an ice foot instead
            tall, out = min(1.5, (t[1] - SEA) * .5) * (.7 + .5 * _n1[i % N]), 2.0 + 3.6 * _n1[i % N]
            row.append([level(l + o * k * out, SEA + up) for k, up in ((-.3, tall), (.45, tall * .75), (.85, .05), (1.0, -3.2))])
            continue
        for k, up in ((-.4, 1.0), (.3 * wide, .62), (.65 * wide, .22), (wide, 0)):
            p = l + o * k
            c.append(level(p, g1(p) + high * up - (.3 if up == 0 or high < .05 else 0)))
        row.append(c)
    for lod in (0, 1):
        for k0 in range(0, len(ks) - 1, 40):
            if len(row[k0:k0 + 41]) > 1:
                at(ks[k0])[lod].grid(np.array(row[k0:k0 + 41]), SNOW)


def abutment(i, s, way):
    """Closes the end of an open stretch with a wall across it, until the ground comes up to the road. way: along the lap, to the open side."""
    q = i % N
    pts = []
    for v in np.arange(EDGE[s], -EDGE[-s] - .1, -2.0):
        t = P(i, s * v, TOPS[s * EDGE[s]][q] if v > 23 else TOP_M - .1)
        low = min(g1(t), g1(t + F[q] * way * 1.5), g1(t - F[q] * way)) - 1.5
        pts.append((t, level(t, min(low, t[1] - .2))))
        if t[1] - low < 1.6 or (open_[-s][q] and len(pts) == 4):      # with the other edge still open: only under this one
            break
    e = F[q] * way * 1.2
    for (t0, l0), (t1, l1) in zip(pts, pts[1:]):
        for m in at(i):
            m.poly([l0 + e * FLAT, l1 + e * FLAT, t1 + e, t0 + e], CONC, "conc", [.9, .8, .4, .5], 0.0, away=(t0 + l1) / 2 - e)
    t, l = pts[0]
    o, f = flat(R[q]) * s, flat(F[q])
    for m in at(i):              # its outer end, as a pilaster
        m.loft([ring4(t - U[q] * .1 + R[q] * s * .1, F[q], R[q] * s, 2.6, 1.2), ring4(l + o * .1, f, o, 2.6, 1.6)], CONC2, "plain", (False, False), snow=0.0)
    if g1(l) < SEA + .3:         # it stands in the sea
        c = level(t + (l - t) * (t[1] - SEA) / (t[1] - l[1]), SEA)
        collar(at(i), c, 1.5, float(np.clip((t[1] - SEA - .7) / 1.9, .25, 1)))
        print("a wall ends in the sea at %d, side %d: deck %.1f m over it" % (D[q], s, t[1] - SEA))


for side in (-1, 1):
    for a, b in runs(open_[side]):
        girder(side, a, b)
        abutment(a - 1, side, 1)
        abutment(b + 1, side, -1)
for i in piers:
    if not pier(i):
        print("NO PIER at %d" % D[i % N])
for side in (-1, 1):
    for a, b in runs(wall_[side]):
        wall(side, max(a - 1, 0), min(b + 1, N - 1))

# ------------------------------------------------------------------ checks and output
def all_over(v, faces, step=0.6):
    """Points all over the triangles, at most `step` apart, and the triangle each is on."""
    a, b, c = v[faces[:, 0]], v[faces[:, 1]], v[faces[:, 2]]
    side = np.max([np.linalg.norm(a - b, axis=1), np.linalg.norm(b - c, axis=1), np.linalg.norm(c - a, axis=1)], 0)
    n = np.maximum(np.ceil(side / step), 1).astype(int)
    out, tri = [], []
    for k in np.unique(n):
        i, j = np.meshgrid(np.arange(k + 1), np.arange(k + 1))
        ok = i + j <= k
        u, w = (i[ok] / k)[None, :, None], (j[ok] / k)[None, :, None]
        m = np.flatnonzero(n == k)
        out.append((a[m, None] * (1 - u - w) + b[m, None] * u + c[m, None] * w).reshape(-1, 3))
        tri.append(np.repeat(m, ok.sum()))
    return np.concatenate(out), np.concatenate(tri)


worst, inside, tris = -9.0, 0, [0, 0]
os.makedirs(WORK, exist_ok=True)
blob, index, size = [], [], 0
moved = {"down": 0, "most_down_m": 0.0, "aside": 0, "most_aside_m": 0.0}
for lod, group in enumerate((near, far)):
    for k in sorted(group):
        m = group[k]
        if not m.k:
            continue
        v = np.array(m.v)
        # where the road bends, a corner can stand a few centimetres higher in the next sample's frame: put it back under
        for _ in range(3):
            h, i = height_in(v)
            low = (h > -2.04) & (h < -0.2)
            v[low] -= U[i[low]] * (h[low] + 2.05)[:, None]
            moved["most_down_m"] = max(moved["most_down_m"], float((h[low] + 2.05).max()) if low.any() else 0.0)
            moved["down"] += int(low.sum())
            for z in np.flatnonzero(h >= -0.2):         # beside another stretch of the lap: out of its way
                side = (v[z] - C[i[z]]) @ R[i[z]]
                v[z] += R[i[z]] * np.sign(side) * (31.35 - abs(side))
                moved["aside"] += 1
                moved["most_aside_m"] = max(moved["most_aside_m"], float(31.35 - abs(side)))
        # faces that stand beside another stretch of the lap: wholly out of its way, not only where they have corners
        for i in range(N):
            if min(abs(D[i] - (k + .5) * CHUNK), D[-1] - abs(D[i] - (k + .5) * CHUNK)) < CHUNK * .5 + 90 or np.abs(C[i] - v).sum(1).min() > 50:
                continue
            q = v - C[i]
            side, h = q @ R[i], q @ U[i]
            z = (np.abs(q @ F[i]) < 3.5) & (np.abs(side) > 28.5) & (np.abs(side) < 31.3) & (h > -14) & (h < 21)
            v[z] += R[i] * (np.sign(side[z]) * (31.4 - np.abs(side[z])))[:, None]
            moved["aside"] += int(z.sum())
            moved["most_aside_m"] = max(moved["most_aside_m"], float((31.4 - np.abs(side[z])).max()) if z.any() else 0.0)
        mid = (v.min(0) + v.max(0)) / 2
        # the whole of every face, not only its corners, against the space the ships fly in, in the frame of every sample near it
        p, tri = all_over(v, np.array(m.f))
        for i in np.flatnonzero(np.linalg.norm(C - mid, axis=1) < np.linalg.norm(v.max(0) - mid) + 45):
            q = p - C[i]
            on = (np.abs(q @ F[i]) < 1.2) & (np.abs(q @ R[i]) < 31.0) & (q @ U[i] < 19)
            if not on.any():
                continue
            h = q[on] @ U[i]
            worst = max(worst, h.max())
            inside += int((h > -2.0).sum())
            if os.environ.get("WHERE") and (h > -2.0).any():
                z = np.flatnonzero(on)[h > -2.0]
                first = m.f[tri[z[0]]][0]
                print("lod", lod, "chunk d", k * CHUNK, "in frame", D[i], len(z), "kind", m.c[first], "lat", (q[z] @ R[i]).min().round(1), (q[z] @ R[i]).max().round(1), "h", h.max().round(2),
                      "face", [[round(float((v[w] - C[i]) @ e), 1) for e in (F[i], R[i], U[i])] for w in m.f[tri[z[0]]]])
        points = np.c_[v - mid, np.array(m.n), np.array(m.c), np.array(m.uv), np.array(m.x)].astype("<f4").tobytes()
        faces = np.array(m.f, "<i4")
        tris[lod] += len(faces)
        index.append({"chunk": k, "lod": lod, "middle": [round(float(x), 3) for x in mid], "points": m.k, "triangles": len(faces), "at": size})
        blob += [points, faces.tobytes()]
        size += len(points) + faces.nbytes
with open(os.path.join(WORK, "supports.bin"), "wb") as out_file:
    out_file.write(b"".join(blob))
json.dump({"meshes": index}, open(os.path.join(WORK, "supports.json"), "w"))
report["triangles"] = {"near": tris[0], "far": tris[1]}
report["moved_out_of_the_driving_space"] = {k: round(v, 3) for k, v in moved.items()}
report["highest_point_in_the_frame_m"] = round(float(worst), 3)
report["points_in_the_driving_space"] = inside
touch = np.concatenate([(UNDER[s * EDGE[s]] - TOPS[s * EDGE[s]])[wall_[s] | open_[s]] for s in (-1, 1)])
report["top_to_underside_m"] = {"median": round(float(np.median(touch)), 3), "most": round(float(touch.max()), 3)}
report["wall_m"], report["girder_m"] = int(report["wall_m"]), int(report["girder_m"])
json.dump(report, open(os.path.join(HERE, "supports_report.json"), "w"), indent="\t")
print({k: v for k, v in report.items() if k != "list"})
if os.environ.get("WHERE"):
    for s in (-1, 1):
        t = np.where(wall_[s] | open_[s], UNDER[s * EDGE[s]] - TOPS[s * EDGE[s]], 0)
        for a, b in runs(t > .12):
            print("side", s, "d", D[a], D[b], "short by", t[a:b + 1].max().round(2), "under", UNDER[s * EDGE[s]][a:b + 1].round(2)[:8])
