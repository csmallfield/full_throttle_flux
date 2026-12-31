"""Step 2 of The Drop's land: shapes the heights round the track.

    python make_land.py [--preview DIR]

Reads  track_samples.json (sample_track.gd) and land_config.json, both beside this file.
Writes res://recipes/the_drop/fields/terrain.r16 + .json   heights for the core map, 2 m apart, in the
                                                           world builder's heightmap format
       res://recipes/the_drop/fields/far_land.r16 + .json  the land beyond it, 32 m apart
       land_report.json                                    ground below the road, by lap metre
Then run bake_land.gd. Same input, same bytes. Needs numpy, scipy and numba.

How it works, in order:
  1. Lie of the land. The stiff-sheet surface that passes just under the road and through the hand-placed
     points of land_config.json (coasts, valleys, sea bed, summit). Because it is one smooth sheet, the ground
     between two stretches of road is a hillside, not a ribbon that follows the road. Stretches listed under
     "raised" don't pull on it, so gullies can pass under them.
  2. Ridges. Warped ridge noise, nothing at the road and full from about 250 m away.
  3. Gullies. The streams of land_config.json cut their beds.
  4. Weather. Rain droplets wear channels, steep ground slumps, and snow smooths what isn't steep.
  5. Fit. What the weather moved near the road is put back by a soft correction.
  6. Clearance. The ground is cut to stay below the clearance envelope (check_clearance.gd's box) everywhere,
     with a natural slope up from its edge.
"""
import json
import os
import sys

import numpy as np
from numba import njit
from scipy import ndimage as ndi
from scipy import sparse
from scipy.sparse.linalg import splu

HERE = os.path.dirname(os.path.abspath(__file__))
CFG = json.load(open(os.path.join(HERE, "land_config.json"), encoding="utf-8"))
FIELDS = os.path.normpath(os.path.join(HERE, "..", "..", "recipes", "the_drop", "fields"))

SEA = CFG["sea_level_m"]
SIZE = CFG["size_m"]          # the core map's side
CELL = CFG["cell_m"]
FAR_SIZE = CFG["far_size_m"]
FAR_CELL = CFG["far_cell_m"]
SEED = CFG["seed"]
HALF_W, H_BOT = 31.0, -2.0    # check_clearance.gd's envelope


# --- noise ---------------------------------------------------------------------------------------------------

@njit
def _grad(ix, iz, seed):
    h = (ix * 374761393 + iz * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    h = h ^ (h >> 16)
    a = (h & 0xFFFF) / 65536.0 * 6.283185307179586
    return np.cos(a), np.sin(a)


@njit
def _perlin(x, z, seed):
    ix, iz = int(np.floor(x)), int(np.floor(z))
    fx, fz = x - ix, z - iz
    u = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
    v = fz * fz * fz * (fz * (fz * 6 - 15) + 10)
    g = _grad(ix, iz, seed)
    a = g[0] * fx + g[1] * fz
    g = _grad(ix + 1, iz, seed)
    b = g[0] * (fx - 1) + g[1] * fz
    g = _grad(ix, iz + 1, seed)
    c = g[0] * fx + g[1] * (fz - 1)
    g = _grad(ix + 1, iz + 1, seed)
    d = g[0] * (fx - 1) + g[1] * (fz - 1)
    return (a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v) * 1.4142


@njit
def fbm(X, Z, wave, octaves, gain, seed):
    out = np.zeros(X.shape)
    for j in range(X.shape[0]):
        for i in range(X.shape[1]):
            f, a, s, n = 1.0 / wave, 1.0, 0.0, 0.0
            for o in range(octaves):
                s += a * _perlin(X[j, i] * f, Z[j, i] * f, seed + o * 17)
                n += a
                a *= gain
                f *= 2.03
            out[j, i] = s / n
    return out


@njit
def ridged(X, Z, wave, octaves, gain, seed):
    """0..1, sharp crests at 1; each octave only roughens the crests of the one before."""
    out = np.zeros(X.shape)
    for j in range(X.shape[0]):
        for i in range(X.shape[1]):
            f, a, s, n, w = 1.0 / wave, 1.0, 0.0, 0.0, 1.0
            for o in range(octaves):
                r = 1.0 - abs(_perlin(X[j, i] * f, Z[j, i] * f, seed + o * 31)) * 1.6
                r = max(r, 0.0) ** 2
                s += a * r * w
                n += a
                w = min(max(r * 1.6, 0.0), 1.0)
                a *= gain
                f *= 2.07
            out[j, i] = s / n
    return out


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# --- grids ---------------------------------------------------------------------------------------------------

def grid(size, cell):
    n = int(round(size / cell)) + 1
    x = np.arange(n) * cell - size / 2
    X, Z = np.meshgrid(x, x)
    return n, X, Z


def sample(field, size, cell, x, z, order=1):
    return ndi.map_coordinates(field, [(np.asarray(z) + size / 2) / cell, (np.asarray(x) + size / 2) / cell],
                               order=order, mode="nearest")


# --- 1. the sheet --------------------------------------------------------------------------------------------

def sheet(size, cell, x, z, y, w, tension, rim=None):
    """The surface on a grid that bends least (and stretches a little: tension, 1/m^2) while passing the points
    (x, z, y) with weights w. rim: a surface whose values hold round the grid's edge."""
    n = int(round(size / cell)) + 1
    one = sparse.identity(n, format="csr")
    d2 = sparse.diags([1.0, -2.0, 1.0], [-1, 0, 1], shape=(n, n), format="lil")
    d2[0, :] = 0
    d2[-1, :] = 0
    d2 = d2.tocsr() / cell**2
    d1 = sparse.diags([-1.0, 1.0], [0, 1], shape=(n - 1, n), format="csr") / cell
    XX, ZZ = sparse.kron(one, d2), sparse.kron(d2, one)
    mid = sparse.kron(d1, d1)
    A = XX.T @ XX + ZZ.T @ ZZ + 2 * mid.T @ mid
    A = A + tension * (sparse.kron(one, d1).T @ sparse.kron(one, d1) + sparse.kron(d1, one).T @ sparse.kron(d1, one))
    fx, fz = (x + size / 2) / cell, (z + size / 2) / cell
    i, j = np.clip(fx.astype(int), 0, n - 2), np.clip(fz.astype(int), 0, n - 2)
    u, v = fx - i, fz - j
    rows = np.repeat(np.arange(len(x)), 4)
    cols = np.stack([j * n + i, j * n + i + 1, (j + 1) * n + i, (j + 1) * n + i + 1], 1).ravel()
    vals = np.stack([(1 - u) * (1 - v), u * (1 - v), (1 - u) * v, u * v], 1).ravel()
    B = sparse.csr_matrix((vals, (rows, cols)), shape=(len(x), n * n))
    W = sparse.diags(w / cell**4)
    A = A + B.T @ W @ B
    b = B.T @ (W @ y)
    if rim is not None:
        edge = np.zeros((n, n), bool)
        edge[:3] = edge[-3:] = True
        edge[:, :3] = edge[:, -3:] = True
        k = np.where(edge.ravel(), 10.0 / cell**4, 0.0)
        A = A + sparse.diags(k)
        b = b + k * rim.ravel()
    A = A + sparse.identity(n * n) * 1e-12
    return splu(A.tocsc(), permc_spec="MMD_AT_PLUS_A", options=dict(SymmetricMode=True)).solve(b).reshape(n, n)


# --- 4. weather ----------------------------------------------------------------------------------------------

@njit
def droplets(H, soft, cell, count, seed, capacity, erode, deposit, life):
    """Rain: each drop runs downhill, picks earth up where it speeds up and drops it where it slows. soft 0..1
    is how easily the ground gives."""
    np.random.seed(seed)
    n = H.shape[0]
    h = H / cell
    for _ in range(count):
        x = np.random.random() * (n - 3) + 1
        z = np.random.random() * (n - 3) + 1
        dx = dz = 0.0
        speed, water, load = 1.0, 1.0, 0.0
        for _ in range(life):
            i, j = int(x), int(z)
            u, v = x - i, z - j
            a, b, c, d = h[j, i], h[j, i + 1], h[j + 1, i], h[j + 1, i + 1]
            gx = (b - a) * (1 - v) + (d - c) * v
            gz = (c - a) * (1 - u) + (d - b) * u
            y = a * (1 - u) * (1 - v) + b * u * (1 - v) + c * (1 - u) * v + d * u * v
            dx = dx * 0.35 - gx * 0.65
            dz = dz * 0.35 - gz * 0.65
            q = np.hypot(dx, dz)
            if q < 1e-6:
                break
            dx /= q
            dz /= q
            x2, z2 = x + dx, z + dz
            if x2 < 1 or z2 < 1 or x2 >= n - 2 or z2 >= n - 2:
                break
            i2, j2 = int(x2), int(z2)
            u2, v2 = x2 - i2, z2 - j2
            y2 = (h[j2, i2] * (1 - u2) + h[j2, i2 + 1] * u2) * (1 - v2) + (h[j2 + 1, i2] * (1 - u2) + h[j2 + 1, i2 + 1] * u2) * v2
            fall = y2 - y
            carry = max(-fall, 0.01) * speed * water * capacity
            if fall > 0 or load > carry:
                put = min(fall, load, 0.12) if fall > 0 else min((load - carry) * deposit, 0.04)
                load -= put
                h[j, i] += put * (1 - u) * (1 - v)
                h[j, i + 1] += put * u * (1 - v)
                h[j + 1, i] += put * (1 - u) * v
                h[j + 1, i + 1] += put * u * v
            else:
                take = min((carry - load) * erode * soft[j, i], -fall * 0.5, 0.06)
                load += take
                # a wide brush, or the channels come out as one-cell scratches
                for dj in range(-1, 3):
                    for di in range(-1, 3):
                        jj, ii = j + dj, i + di
                        if 0 <= jj < n and 0 <= ii < n:
                            r = 1.0 - np.hypot(ii - x, jj - z) / 2.2
                            if r > 0:
                                h[jj, ii] -= take * r / 5.07
            speed = np.sqrt(max(speed * speed - fall * 1.2, 0.05))
            speed = min(speed, 4.0)
            water *= 0.985
            x, z = x2, z2
    return h * cell


@njit
def slump(H, cell, steepest, rounds):
    """Ground steeper than `steepest` (rise per metre, per cell) slides down."""
    n = H.shape[0]
    for _ in range(rounds):
        D = np.zeros_like(H)
        for j in range(1, n - 1):
            for i in range(1, n - 1):
                for dj, di, l in ((0, 1, 1.0), (1, 0, 1.0), (1, 1, 1.41421356), (1, -1, 1.41421356)):
                    e = H[j, i] - H[j + dj, i + di]
                    t = min(steepest[j, i], steepest[j + dj, i + di]) * cell * l
                    if abs(e) > t:
                        m = (abs(e) - t) * 0.15 * (1 if e > 0 else -1)
                        D[j, i] -= m
                        D[j + dj, i + di] += m
        H = H + D
    return H


@njit
def cone(C, rise):
    """C(p) = min over q of C(q) + rise x distance, near enough (16 neighbours, swept until it settles)."""
    n = C.shape[0]
    moves = [(0, -1, 1.0), (-1, 0, 1.0), (-1, -1, 1.41421356), (-1, 1, 1.41421356),
             (-1, -2, 2.23606798), (-1, 2, 2.23606798), (-2, -1, 2.23606798), (-2, 1, 2.23606798)]
    for _ in range(4):
        for way in (1, -1):
            for jj in range(n):
                j = jj if way == 1 else n - 1 - jj
                for ii in range(n):
                    i = ii if way == 1 else n - 1 - ii
                    best = C[j, i]
                    for dj, di, l in moves:
                        a, b = j + dj * way, i + di * way
                        if 0 <= a < n and 0 <= b < n:
                            c = C[a, b] + rise[j, i] * l
                            if c < best:
                                best = c
                    C[j, i] = best
    return C


# --- the track -----------------------------------------------------------------------------------------------

class Track:
    def __init__(self):
        data = json.load(open(os.path.join(HERE, "track_samples.json"), encoding="utf-8"))
        R = np.array(data["rows"])
        self.length = data["length_m"]
        self.lowest = data["lowest"]
        self.d, self.c, self.r, self.u = R[:, 0], R[:, 1:4], R[:, 4:7], R[:, 7:10]

    def fine(self, step):
        """Centre, right and up every `step` metres."""
        d = np.arange(0, self.length, step)
        D = np.append(self.d, self.length)
        out = [np.stack([np.interp(d, D, np.append(a[:, k], a[0, k])) for k in range(3)], 1) for a in (self.c, self.r, self.u)]
        for a in out[1:]:
            a /= np.linalg.norm(a, axis=1)[:, None]
        return d, *out

    def share(self, d, spans, ease):
        """1 inside any [from, to] of spans, easing to 0 over `ease` metres outside."""
        s = np.zeros(len(d))
        for a, b in spans:
            mid, half = (a + b) / 2, (b - a) / 2
            off = np.abs((d - mid + self.length / 2) % self.length - self.length / 2)
            s = np.maximum(s, 1 - smoothstep(half, half + ease, off))
        return s


def polyline(points, step):
    p = np.array(points, float)
    s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(p[:, :2], axis=0).T))])
    t = np.arange(0, s[-1], step)
    # smooth through the points
    from scipy.interpolate import PchipInterpolator
    return np.stack([PchipInterpolator(s, p[:, k])(t) for k in range(p.shape[1])], 1)


def main():
    preview = sys.argv[sys.argv.index("--preview") + 1] if "--preview" in sys.argv else None
    track = Track()
    d, c, r, u = track.fine(4.0)
    raised = track.share(d, [s["span"] for s in CFG["raised"]], 60.0)
    under = H_BOT - CFG["ground_gap_m"]
    pull = c + u * under
    keep = raised < 0.02

    # 1. the lie of the land: the far map first, then the core inside it
    pts = np.array([p[:3] for p in CFG["points"]], float)
    pw = np.array([p[3] if len(p) > 3 else 1.0 for p in CFG["points"]], float)
    streams = [(g, polyline(g["bed"], 8.0)) for g in CFG["streams"]]
    beds = np.concatenate([b[:, :3] for _, b in streams]) if streams else np.zeros((0, 3))
    x = np.concatenate([pts[:, 0], pull[keep, 0], beds[:, 0]])
    z = np.concatenate([pts[:, 1], pull[keep, 2], beds[:, 1]])
    y = np.concatenate([pts[:, 2], pull[keep, 1], beds[:, 2]])
    w = np.concatenate([pw * 0.5, np.full(keep.sum(), 0.6), np.full(len(beds), 0.05)])
    nf, XF, ZF = grid(FAR_SIZE, FAR_CELL)
    far = sheet(FAR_SIZE, FAR_CELL, x, z, y, w, CFG["tension_far"])
    base_cell = 8.0
    nb, XB, ZB = grid(SIZE, base_cell)
    rim = sample(far, FAR_SIZE, FAR_CELL, XB, ZB, 3)
    inside = (np.abs(x) < SIZE / 2 - 1) & (np.abs(z) < SIZE / 2 - 1)
    core = sheet(SIZE, base_cell, x[inside], z[inside], y[inside], w[inside] * np.where(np.arange(len(x))[inside] < len(pts), 0.4, 1.0),
                 CFG["tension"], rim)
    print("sheet: far %.0f..%.0f, core %.0f..%.0f" % (far.min(), far.max(), core.min(), core.max()))

    # 2. ridges. The same field on both maps, so they meet
    rc = CFG["ridges"]

    def ridges(X, Z, base, wave=rc["wave_m"], amplitude=rc["amplitude_m"]):
        wx = fbm(X, Z, rc["warp_wave_m"], 3, 0.5, SEED + 1) * rc["warp_m"]
        wz = fbm(X, Z, rc["warp_wave_m"], 3, 0.5, SEED + 2) * rc["warp_m"]
        big = ridged(X + wx, Z + wz, wave, 5, 0.5, SEED + 3)
        mid = ridged(X + wx * 0.4, Z + wz * 0.4, wave * 0.36, 4, 0.5, SEED + 5)
        height = np.clip((base - SEA) / rc["full_at_m"], 0.0, 1.0)
        amp = amplitude * height
        return (big - rc["middle"]) * amp + (mid - rc["middle"]) * amp * 0.35

    work = 4.0
    n, X, Z = grid(SIZE, work)
    H = sample(core, SIZE, base_cell, X, Z, 3)
    # distance to the road and to the raised stretches
    mark = np.ones((n, n), bool)
    df, cf, _, _ = track.fine(1.0)
    ci = np.clip(np.round((cf[:, 0] + SIZE / 2) / work).astype(int), 0, n - 1)
    cj = np.clip(np.round((cf[:, 2] + SIZE / 2) / work).astype(int), 0, n - 1)
    mark[cj, ci] = False
    road = ndi.distance_transform_edt(mark, sampling=work)
    quiet = smoothstep(*rc["road_m"], road)
    tower = CFG["tower"]
    near_tower = np.hypot(X - tower["x"], Z - tower["z"])
    quiet *= smoothstep(tower["quiet_m"][0], tower["quiet_m"][1], near_tower)
    base0 = H.copy()
    H = H + ridges(X, Z, base0) * quiet
    far_h = far + ridges(XF, ZF, far, rc["far_wave_m"], rc["far_amplitude_m"]) * smoothstep(150, 700, np.hypot(np.maximum(np.abs(XF - 284) - 800, 0), np.maximum(np.abs(ZF - 608) - 680, 0)) + 150)

    # buttresses: ribs and bays on steep faces, starting closer to the road than the ridges do
    gz, gx = np.gradient(ndi.gaussian_filter(H, 6), work)
    face = smoothstep(0.45, 1.0, np.hypot(gx, gz)) * smoothstep(*CFG["buttress"]["road_m"], road)
    bend = fbm(X, Z, 240.0, 3, 0.5, SEED + 23) * 70
    ribs = ridged(X + bend, Z - bend, CFG["buttress"]["wave_m"], 5, 0.55, SEED + 29) - 0.4
    H += ribs * CFG["buttress"]["amplitude_m"] * face * smoothstep(SEA - 15, SEA + 40, H)

    # smaller lumps everywhere on land, a little even near the road
    lumps = fbm(X, Z, 170.0, 4, 0.5, SEED + 7)
    H += lumps * CFG["lumps_m"] * (0.12 + 0.88 * smoothstep(40, 160, road)) * smoothstep(SEA - 20, SEA + 60, H)

    # 3. streams
    for g, bed in streams:
        near = np.full((n, n), np.inf)
        level = np.zeros((n, n))
        for px, pz, py in bed[:, :3]:
            i0, i1 = [int(np.clip((px + s * g["reach_m"] + SIZE / 2) / work, 0, n - 1)) for s in (-1, 1)]
            j0, j1 = [int(np.clip((pz + s * g["reach_m"] + SIZE / 2) / work, 0, n - 1)) for s in (-1, 1)]
            sub = np.s_[j0:j1 + 1, i0:i1 + 1]
            q = np.hypot(X[sub] - px, Z[sub] - pz)
            hit = q < near[sub]
            near[sub] = np.where(hit, q, near[sub])
            level[sub] = np.where(hit, py, level[sub])
        ok = np.isfinite(near)
        near = np.where(ok, near, g["reach_m"] * 2.0)
        level = ndi.gaussian_filter(np.where(ok, level, 0), 4) / np.maximum(ndi.gaussian_filter(ok.astype(float), 4), 1e-6)
        wob = 1 + 0.35 * fbm(X, Z, 90.0, 3, 0.5, SEED + 11)
        side = level + np.maximum(near - g["half_width_m"], 0) * g["side"] * wob
        k = 10.0
        t = np.clip(0.5 + 0.5 * (side - H) / k, 0, 1)
        cut = side * (1 - t) + H * t - k * t * (1 - t)
        H = np.where(ok, np.minimum(H, cut), H)

    # 4. weather
    wc = CFG["weather"]
    soft = 0.15 + 0.85 * smoothstep(30, 140, road)
    soft *= 0.25 + 0.75 * smoothstep(tower["quiet_m"][0], tower["quiet_m"][1], near_tower)
    soft *= smoothstep(SEA - 25, SEA + 5, H)
    before = H.copy()
    H = droplets(H, soft, work, wc["drops"], SEED, wc["capacity"], wc["erode"], wc["deposit"], wc["life"])
    print("weather moved %.1f m at most, %.2f m on average" % (np.abs(H - before).max(), np.abs(H - before).mean()))
    H = H * 0.4 + ndi.gaussian_filter(H, 2.2) * 0.6     # takes the comb of rills off even slopes, keeps the gullies
    crag = ridged(X, Z * 1.0, 70.0, 4, 0.55, SEED + 13)
    gz, gx = np.gradient(ndi.gaussian_filter(H, 4), work)
    steep = np.hypot(gx, gz)
    H += (crag - 0.35) * wc["crag_m"] * smoothstep(0.62, 1.05, steep) * smoothstep(45, 110, road) * smoothstep(SEA - 10, SEA + 20, H)
    H = slump(H, work, np.where(steep > 0.7, wc["steepest_rock"], wc["steepest_snow"]).astype(float), 30)
    gz, gx = np.gradient(ndi.gaussian_filter(H, 2), work)
    steep = np.hypot(gx, gz)
    snow = 1 - smoothstep(0.55, 0.95, steep)
    H = H * (1 - snow * 0.85) + ndi.gaussian_filter(H, wc["snow_smooth_m"] / work) * snow * 0.85

    # join the far land at the rim
    edge = np.minimum(SIZE / 2 - np.abs(X), SIZE / 2 - np.abs(Z))
    H = H + (sample(far_h, FAR_SIZE, FAR_CELL, X, Z, 3) - H) * (1 - smoothstep(0, CFG["rim_m"], edge))

    # 5. fit to the road again
    for spread in (90.0, 45.0, 22.0, 14.0):
        now = sample(H, SIZE, work, pull[:, 0], pull[:, 2])
        res = (pull[:, 1] - now) * (1 - raised)
        num, den = np.zeros((n, n)), np.zeros((n, n))
        pi = np.clip(np.round((pull[:, 0] + SIZE / 2) / work).astype(int), 0, n - 1)
        pj = np.clip(np.round((pull[:, 2] + SIZE / 2) / work).astype(int), 0, n - 1)
        np.add.at(num, (pj, pi), res)
        np.add.at(den, (pj, pi), 1 - raised)
        s = spread / work
        num, den = ndi.gaussian_filter(num, s), ndi.gaussian_filter(den, s)
        floor = 0.25 / (np.sqrt(2 * np.pi) * s)     # about a quarter of what one straight stretch gives on its line
        H += num / np.maximum(den, floor)

    # the tower stands on its own oval of snowy hill: the ground laps a little over the oval's rim and stays under it inside
    a = np.radians(tower["yaw_degrees"])
    ox, oz = X - tower["x"], Z - tower["z"]
    lx, lz = ox * np.cos(a) - oz * np.sin(a), ox * np.sin(a) + oz * np.cos(a)
    oval = np.hypot(lx / tower["half_m"][0], lz / tower["half_m"][1])
    want = tower["y"] - 3.2 + 4.6 * smoothstep(0.88, 1.03, oval)
    H += (want - H) * (1 - smoothstep(1.02, tower["blend"], oval))

    # up to full size
    n2, X2, Z2 = grid(SIZE, CELL)
    H = sample(H, SIZE, work, X2, Z2, 3)
    road2 = sample(road, SIZE, work, X2, Z2)
    H += fbm(X2, Z2, 26.0, 3, 0.5, SEED + 17) * CFG["bumps_m"] * smoothstep(30, 80, road2)

    # 6. clearance
    _, cf, rf, uf = track.fine(1.0)
    top = np.full((n2, n2), 1e6)
    for lat in np.arange(-HALF_W - 1.0, HALF_W + 1.01, 1.0):
        p = cf + rf * lat + uf * (H_BOT - CFG["clear_margin_m"])
        i = np.round((p[:, 0] + SIZE / 2) / CELL).astype(int)
        j = np.round((p[:, 2] + SIZE / 2) / CELL).astype(int)
        np.minimum.at(top, (j, i), p[:, 1])
    top = ndi.minimum_filter(top, 5)      # 5: the 4 m mesh the pieces along the road use far off stays clear too
    rise = np.full((n2, n2), float(CFG["cut_slope"]))
    for x0, z0, reach, slope in CFG["cliffs"]:
        rise = np.maximum(rise, CFG["cut_slope"] + (slope - CFG["cut_slope"]) * (1 - smoothstep(reach * 0.6, reach, np.hypot(X2 - x0, Z2 - z0))))
    rise *= 1 + 0.3 * fbm(X2, Z2, 120.0, 3, 0.5, SEED + 19) + 0.35 * fbm(X2, Z2, 38.0, 3, 0.5, SEED + 37)
    top = cone(top, rise * CELL)
    k = 5.0
    t = np.clip(0.5 + 0.5 * (top - H) / k, 0, 1)
    soft_min = top * (1 - t) + H * t - k * t * (1 - t)
    H = np.where(top < 1e5, np.minimum(np.minimum(H, top), np.where(road2 > 34, soft_min, np.minimum(H, top))), H)
    H = np.maximum(H, CFG["sea_bed_m"])
    # no specks of land out at sea
    parts, count = ndi.label(far_h > SEA - 3)
    small = np.isin(parts, 1 + np.flatnonzero(ndi.sum_labels(np.ones_like(far_h), parts, np.arange(1, count + 1)) < 900))
    far_h = np.where(small, SEA - 20, far_h)
    far_h = np.maximum(far_h, CFG["sea_bed_m"])

    save("terrain", H, SIZE, CELL, "The Drop's ground, made by tools/the_drop/make_land.py.")
    save("far_land", far_h, FAR_SIZE, FAR_CELL, "The land beyond The Drop's core map, made by tools/the_drop/make_land.py. bake_land.gd makes it a mesh; no height term reads it.")
    report(track, H)
    if preview:
        pictures(preview, track, H, far_h)


def save(name, H, size, cell, about):
    os.makedirs(FIELDS, exist_ok=True)
    low, high = float(np.floor(H.min())), float(np.ceil(H.max()))
    unit = np.round((H - low) / (high - low) * 65535).astype("<u2")
    unit.tofile(os.path.join(FIELDS, name + ".r16"))
    json.dump({"about": about, "generator": {"backend": "image", "source": "tools/the_drop/make_land.py"},
               "size_px": int(H.shape[0]), "m_per_px": cell, "origin_m": [-size / 2 - cell / 2] * 2, "units": "m",
               "range": [low, high], "edge": "clamp", "filter": "bilinear", "image": name + ".r16"},
              open(os.path.join(FIELDS, name + ".json"), "w", encoding="utf-8", newline="\n"), indent=1)
    print("%s: %d px, %.1f..%.1f m" % (name, H.shape[0], H.min(), H.max()))


def report(track, H):
    d, c, r, u = track.fine(10.0)
    rows = []
    for k in range(len(d)):
        gaps = []
        for lat in (-31, -15, 0, 15, 31):
            p = c[k] + r[k] * lat + u[k] * H_BOT
            ground = float(sample(H, SIZE, CELL, [p[0]], [p[2]])[0])
            gaps.append(round(p[1] - max(ground, SEA), 1))
        rows.append([float(d[k]), round(float(c[k, 1]), 1)] + gaps)
    json.dump({"about": "Metres from the clearance envelope's underside down to the ground (or the sea) at 31 and 15 m left, the centre, and 15 and 31 m right.",
               "columns": ["lap_m", "road_y", "left31", "left15", "centre", "right15", "right31"], "rows": rows},
              open(os.path.join(HERE, "land_report.json"), "w", encoding="utf-8", newline="\n"))
    a = np.array(rows)
    mid = a[:, 4]
    print("gap under the centre: median %.1f, under 4 m on %.0f%% of the lap, under 10 m on %.0f%%, most %.1f at %d; smallest anywhere %.2f" % (
        np.median(mid), 100 * np.mean(mid < 4), 100 * np.mean(mid < 10), mid.max(), a[mid.argmax(), 0], a[:, 2:].min()))
    start = None
    for k in range(len(a) + 1):
        up = k < len(a) and mid[k] > 6
        if up and start is None:
            start = k
        if not up and start is not None:
            print("  raised %d..%d, up to %.0f m" % (a[start, 0], a[k - 1, 0], mid[start:k].max()))
            start = None


def pictures(out, track, H, far):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.colors import LightSource
    os.makedirs(out, exist_ok=True)
    for name, F, size, cell in (("core", H, SIZE, CELL), ("far", far, FAR_SIZE, FAR_CELL)):
        ls = LightSource(azdeg=300, altdeg=35)
        shade = ls.hillshade(F, dx=cell, dy=cell)
        gz, gx = np.gradient(F, cell)
        rock = smoothstep(0.75, 1.0, np.hypot(gx, gz))[..., None]
        rgb = (np.array([0.93, 0.95, 1.0]) * (1 - rock) + np.array([0.35, 0.36, 0.4]) * rock) * (0.35 + 0.65 * shade[..., None])
        rgb = np.where((F < SEA)[..., None], [0.1, 0.22, 0.3], rgb)
        fig = plt.figure(figsize=(14, 14))
        e = [-size / 2, size / 2, size / 2, -size / 2]
        plt.imshow(np.clip(rgb, 0, 1), extent=e)
        plt.contour(np.linspace(-size / 2, size / 2, F.shape[0]), np.linspace(-size / 2, size / 2, F.shape[0]), F,
                    levels=np.arange(-50, 900, 50), colors="k", linewidths=0.35, alpha=0.6)
        plt.plot(track.c[:, 0], track.c[:, 2], "r-", lw=2)
        for m in range(0, 7100, 500):
            q = track.c[m // 2]
            plt.text(q[0], q[2], str(m), color="b", fontsize=9)
        plt.plot(CFG["tower"]["x"], CFG["tower"]["z"], "m^", ms=12)
        plt.tight_layout()
        plt.savefig(os.path.join(out, "map_%s.png" % name), dpi=80)
        plt.close(fig)


if __name__ == "__main__":
    main()
