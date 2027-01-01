"""Step 2 of The Drop's land: shapes the heights round the track.

    python make_land.py [--preview DIR] [--far-only] [--keep FILE.npz | --from FILE.npz]
        --far-only: try the mountains, saves nothing. --keep saves the land as it is before step 8, --from starts there: a
        quick way to try the rock and the shore.

Reads  track_samples.json (sample_track.gd) and land_config.json, both beside this file.
Writes res://recipes/the_drop/fields/terrain.r16 + .json   heights for the core map, 2 m apart, in the
                                                           world builder's heightmap format
       res://recipes/the_drop/fields/far_land.r16 + .json  the land beyond it, 12 m apart
       scenes/tracks/the_drop/land/textures/map_shape.png  the core map's look, 1 m a texel (LAND_MAPS below)
       scenes/tracks/the_drop/land/textures/far_shape.png  the same for the far land, 9 m a texel
       land_report.json                                    ground below the road, by lap metre
Then import (the two pictures) and run bake_land.gd. Same input, same bytes. Needs numpy, scipy, numba and Pillow.

How it works, in order:
  1. Lie of the land. The stiff-sheet surface that passes just under the road and through the hand-placed
     points of land_config.json (coasts, valleys, sea bed, summit). Because it is one smooth sheet, the ground
     between two stretches of road is a hillside, not a ribbon that follows the road. Stretches listed under
     "raised" don't pull on it, so gullies can pass under them.
  2. Far land. The far sheet is lifted while rivers cut it and steep flanks slide, on 48, 24 and then 12 m grids, so
     ridges and valleys branch as real ones do.
  3. Ridges. Warped ridge noise, nothing at the road and full from about 250 m away.
  4. Gullies. The streams of land_config.json cut their beds.
  5. Weather. Rain droplets wear channels, steep ground slumps, and snow smooths what isn't steep.
  6. Fit. What the weather moved near the road is put back by a soft correction.
  7. Clearance. A ceiling that stays below the clearance envelope (check_clearance.gd's box) everywhere, with a
     natural slope up from its edge. It is worked out from the road itself, not stamped cell by cell, so its edge is smooth.
  8. Rock. Steep ground gets gullies, thick and thin beds (ledges and faces) and jointed blocks, each in some places and
     not in others. They only ever cut down, so the faces that the ceiling cuts beside the road get them too.
  9. Shore and drifts. A low broken bluff along the sea, and wind drifts on the open snow.

LAND_MAPS: red and green the ground's normal (x and z), blue how open the ground lies to the sky (1) or how deep in a
hollow (0), alpha how bare it is: under 0.5 snow, over 0.5 rock, and the distance from 0.5 says how surely. In far_shape
blue is also darkened where mountains in front keep the sun off (SUN below).
"""
import json
import os
import sys

import numpy as np
from numba import njit
from PIL import Image
from scipy import ndimage as ndi
from scipy import sparse
from scipy.sparse.linalg import splu

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "tower"))
import summit_hill      # noqa: E402

CFG = json.load(open(os.path.join(HERE, "land_config.json"), encoding="utf-8"))
TEXTURES = os.path.normpath(os.path.join(HERE, "..", "..", "scenes", "tracks", "the_drop", "land", "textures"))
FIELDS = os.path.normpath(os.path.join(HERE, "..", "..", "recipes", "the_drop", "fields"))

SEA = CFG["sea_level_m"]
SIZE = CFG["size_m"]          # the core map's side
CELL = CFG["cell_m"]
FAR_SIZE = CFG["far_size_m"]
FAR_CELL = CFG["far_cell_m"]      # the far sheet is solved at this,
FAR_FINE = CFG["far_fine_m"]      # and shaped and saved at this
SEED = CFG["seed"]
HALF_W, H_BOT = 31.0, -2.0    # check_clearance.gd's envelope
SUN = (CFG["sun_azimuth"], CFG["sun_elevation"])      # as DropLighting's SkyController; only the far mountains' shadows use it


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


# --- 7. the ceiling under the road ---------------------------------------------------------------------------

@njit
def ceiling(n, size, cell, C, R, U, half, below, rise, reach):
    """The highest the ground may be: under the envelope's bottom plane inside `half` metres of the centreline, and
    from its edge up at `rise` (a map, metres a metre), eased in so the mesh follows the edge without teeth."""
    top = np.full((n, n), 1e6)
    for k in range(C.shape[0]):
        px, py, pz = C[k, 0] + U[k, 0] * below, C[k, 1] + U[k, 1] * below, C[k, 2] + U[k, 2] * below
        rx, rz = R[k, 0], R[k, 2]
        rl = np.hypot(rx, rz)
        rx, rz = rx / rl, rz / rl
        w = half * rl
        i0, i1 = int((px - reach + size / 2) / cell), int((px + reach + size / 2) / cell) + 1
        j0, j1 = int((pz - reach + size / 2) / cell), int((pz + reach + size / 2) / cell) + 1
        for j in range(max(j0, 0), min(j1, n)):
            for i in range(max(i0, 0), min(i1, n)):
                dx, dz = i * cell - size / 2 - px, j * cell - size / 2 - pz
                l = dx * rx + dz * rz
                a = -dx * rz + dz * rx
                lc = min(max(l, -w), w)
                ac = min(max(a, -1.0), 1.0)
                qx, qz = lc * rx - ac * rz, lc * rz + ac * rx
                y = py - (U[k, 0] * qx + U[k, 2] * qz) / U[k, 1]
                d = np.hypot(l - lc, a - ac)
                d = d * d / 8.0 if d < 4.0 else d - 2.0
                y += d * rise[j, i]
                if y < top[j, i]:
                    top[j, i] = y
    return top


# --- 8. rock -------------------------------------------------------------------------------------------------

@njit
def blocks(X, Z, wave, seed):
    """Jointed blocks: (each block's own value 0..1, how far a point is from the joint: 0 on it, 1 well inside)."""
    val, edge = np.zeros(X.shape), np.zeros(X.shape)
    for j in range(X.shape[0]):
        for i in range(X.shape[1]):
            x, z = X[j, i] / wave, Z[j, i] / wave
            cx, cz = int(np.floor(x)), int(np.floor(z))
            f1, f2, v = 9.0, 9.0, 0.0
            for b in range(-1, 2):
                for a in range(-1, 2):
                    g = _grad(cx + a, cz + b, seed)
                    d = np.hypot(cx + a + 0.5 + g[0] * 0.38 - x, cz + b + 0.5 + g[1] * 0.38 - z)
                    if d < f1:
                        f2, f1 = f1, d
                        v = g[0] * 0.5 + 0.5
                    elif d < f2:
                        f2 = d
            val[j, i] = v
            edge[j, i] = min((f2 - f1) * 3.0, 1.0)
    return val, edge


def folds(X, Z):
    """How far the rock's layers are lifted or sunk at a place, metres: a dip that swings from cliff to cliff.
    drop_ground.gdshaderinc has the same sum (folds), so the texture's layers lie along the ledges."""
    return (0.10 * X - 0.05 * Z + 21.0 * np.sin(0.0071 * X + 0.0043 * Z + 0.8) + 13.0 * np.sin(-0.0052 * X + 0.0105 * Z + 2.1)
            + 2.5 * np.sin(0.0213 * X + 0.0171 * Z + 4.0))


def beds(X, Z, H, low, high, ledge, seed, faults=0.0, length=190.0):
    """Layers of rock. Most of a cliff is thick plain beds; between them lie packs of thinner ones, `low` to `high` metres.
    Returns how far the ground must come down (0 or less) for each to stand as a ledge, at most `ledge` metres high, under a
    steeper face. Few ledges are strong, and each one comes and goes along the cliff (length: over how many metres)."""
    level = H + folds(X, Z) + fbm(X, Z, 60.0, 3, 0.5, seed + 1) * 3.0
    if faults:      # the layers don't line up across a fault
        wx, wz = fbm(X, Z, 170.0, 3, 0.5, seed + 3) * 90, fbm(X, Z, 170.0, 3, 0.5, seed + 4) * 90
        level += blocks(X + wx, Z + wz, 300.0, seed + 5)[0] * faults
    random = np.random.RandomState(seed)
    edges = [-900.0]
    while edges[-1] < 1500.0:
        if random.uniform() < 0.45:
            edges.append(edges[-1] + random.uniform(1.6, 4.2) * high)
        else:
            for _ in range(random.randint(2, 6)):
                edges.append(edges[-1] + random.uniform(low, high))
    edges = np.array(edges)
    k = np.clip(np.searchsorted(edges, level.ravel()).reshape(level.shape), 1, len(edges) - 1)
    thick = edges[k] - edges[k - 1]
    f = np.clip((level - edges[k - 1]) / thick, 0, 1)
    part = np.minimum(random.uniform(0.25, 0.62, len(edges))[k], random.uniform(0.35, 1.0, len(edges))[k] * ledge / thick)
    strong = np.where(random.uniform(size=len(edges)) < 0.4, random.uniform(0.6, 1.0, len(edges)), random.uniform(0.0, 0.3, len(edges)))[k]
    tread = 0.12
    step = np.where(f < part, f * tread, part * tread + (f - part) * (1 - part * tread) / (1 - part))
    here = smoothstep(-0.16, 0.24, fbm(X + k * 131.0, Z - k * 77.0, length, 3, 0.55, seed + 2))
    return thick * (step - f) * here * strong


@njit
def down_the_slope(F, gx, gz, cell, reach):
    """F averaged along the line water would take, `reach` metres each way: marks that run down a face, not across it."""
    n = F.shape[0]
    out = np.zeros(F.shape)
    steps = int(reach / cell / 1.5)
    for j in range(n):
        for i in range(n):
            s, w = F[j, i], 1.0
            for way in (-1.0, 1.0):
                x, z = float(i), float(j)
                for k in range(steps):
                    a, b = int(x + 0.5), int(z + 0.5)
                    x += gx[b, a] * way * 1.5
                    z += gz[b, a] * way * 1.5
                    if x < 1 or z < 1 or x > n - 2 or z > n - 2:
                        break
                    q = 1.0 - (k + 1.0) / (steps + 1.0)
                    s += F[int(z + 0.5), int(x + 0.5)] * q
                    w += q
            out[j, i] = s / w
    return out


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


def slope_of(H, cell, blur=0.0):
    gz, gx = np.gradient(ndi.gaussian_filter(H, blur) if blur else H, cell)
    return np.hypot(gx, gz)


@njit
def rivers(H, held, rise, talus, cell, step, rounds):
    """Lifts the land and lets its rivers cut it (stream power, solved implicitly): valleys that branch, and crests where two meet.
    held: ground that stays as it is (the sea, the core map). Flanks steeper than `talus` crumble."""
    n = H.shape[0]
    h = H.copy().ravel()
    keep, up, tal = held.ravel(), rise.ravel(), talus.ravel()
    to = np.zeros(n * n, np.int64)
    far = np.ones(n * n)
    for _ in range(rounds):
        order = np.argsort(h)
        area = np.full(n * n, cell * cell)
        for p in range(n * n):
            j, i = p // n, p % n
            best, to[p] = 0.0, p
            for dj in (-1, 0, 1):
                for di in (-1, 0, 1):
                    if (dj or di) and 0 <= j + dj < n and 0 <= i + di < n:
                        l = cell * (1.41421356 if dj and di else 1.0)
                        s = (h[p] - h[p + dj * n + di]) / l
                        if s > best:
                            best, to[p], far[p] = s, p + dj * n + di, l
        for k in range(n * n - 1, -1, -1):
            p = order[k]
            if to[p] != p:
                area[to[p]] += area[p]
        for k in range(n * n):
            p = order[k]
            if keep[p]:
                continue
            q = to[p]
            if q == p:
                h[p] += up[p] * step
                continue
            f = step * np.sqrt(area[p]) / far[p]
            h[p] = min((h[p] + up[p] * step + f * h[q]) / (1 + f), h[q] + tal[p] * far[p])
    return h.reshape(n, n)


def far_land(far, ridges):
    """The land beyond the core map: mountains that rivers have cut out of rising ground, smoothed by snow."""
    mc = CFG["mountains"]
    H = None
    for cell, years, step in zip((FAR_CELL, FAR_FINE * 2, FAR_FINE), mc["years"], (0.25, 0.1, 0.05)):
        n, X, Z = grid(FAR_SIZE, cell)
        base = sample(far, FAR_SIZE, FAR_CELL, X, Z, 3)
        away = np.hypot(np.maximum(np.abs(X) - SIZE / 2, 0), np.maximum(np.abs(Z) - SIZE / 2, 0))
        massif = fbm(X, Z, 4300.0, 3, 0.5, SEED + 44)         # some groups of peaks stand higher than others
        rise = (mc["rise"][0] + (mc["rise"][1] - mc["rise"][0]) * smoothstep(*mc["from_m"], away)) * np.clip(1 + 2.6 * massif, 0.3, 2.3)
        rise *= 0.12 + 0.88 * smoothstep(SEA + 10, SEA + 330, base)
        rise *= 1 + 0.5 * fbm(X, Z, 700.0, 3, 0.5, SEED + 45)
        talus = mc["talus"][0] + (mc["talus"][1] - mc["talus"][0]) * np.clip(0.5 + fbm(X, Z, 1100.0, 4, 0.55, SEED + 46), 0, 1)
        start = np.minimum(base, 60) * 0.3 + 40 + fbm(X, Z, 900.0, 5, 0.6, SEED + 48) * 60 if H is None else sample(H, FAR_SIZE, last, X, Z, 1) + fbm(X, Z, cell * 5, 3, 0.6, SEED + 49) * cell * 0.25
        sea = base < SEA + 2
        held = sea | (away <= 0)
        H = rivers(np.where(held, np.where(sea, np.minimum(base, SEA), base), np.maximum(start, SEA + 1)), held, rise, talus, cell, step, int(years / step))
        last = cell
    # crags on the flanks, snow on what isn't steep
    steep = slope_of(H, FAR_FINE, 1.5)
    H += (ridged(X, Z, 210.0, 4, 0.55, SEED + 43) - 0.5) * 34 * smoothstep(0.55, 1.0, steep)
    H = H * 0.6 + ndi.gaussian_filter(H, 0.8) * 0.4
    snow = 1 - smoothstep(0.45, 0.8, slope_of(H, FAR_FINE, 1.0))
    H = H * (1 - snow * 0.8) + ndi.gaussian_filter(H, 3.0) * snow * 0.8
    joined = smoothstep(0, mc["joins_m"], away) * smoothstep(SEA - 6, SEA + 60, base)
    near = base + ridges(X, Z, base)          # the core's own ridges, so the two maps meet on the same ground
    near = droplets(near, smoothstep(SEA - 10, SEA + 40, near), FAR_FINE, 250000, SEED + 1, 2.0, 0.35, 0.2, 60)
    print("far land: %.0f m at the highest" % H.max())
    return near + (H - near) * joined


def rock_forms(X, Z, H, where):
    """Buttresses, gullies, ledges and jointed blocks on steep ground. Only ever lowers it. No size or spacing is the same
    all over: plain faces, deep gullies and layered stretches take turns along a cliff."""
    rc = CFG["rock"]
    steep = slope_of(H, CELL, 5.0)
    bare = smoothstep(rc["from_slope"], rc["full_slope"], steep + 0.22 * fbm(X, Z, 75.0, 3, 0.5, SEED + 47)) * where * smoothstep(SEA - 12, SEA + 4, H)
    # which way is down, from a face's broad shape
    gz, gx = np.gradient(ndi.gaussian_filter(H, 9.0), CELL)
    g = np.maximum(np.hypot(gx, gz), 1e-6)
    gx, gz = gx / g, gz / g
    plain = smoothstep(-0.22, 0.18, fbm(X, Z, 330.0, 3, 0.5, SEED + 53))            # 0: a plain face
    layered = smoothstep(-0.15, 0.25, fbm(X, Z, 420.0, 3, 0.5, SEED + 57))
    warp = fbm(X, Z, 130.0, 3, 0.5, SEED + 59) * 40
    def cuts(wave, seed, reach, sharp):
        """1 in the bed of a gully, 0 on the ribs between."""
        f = down_the_slope(fbm(X + warp, Z - warp, wave, 3, 0.5, seed), gx, gz, CELL, reach)
        return np.clip(1 - np.abs(f) * sharp / np.maximum(np.std(f), 1e-6), 0, 1) ** 1.4
    deep = cuts(300.0, SEED + 61, 90.0, 1.5) * np.clip(0.55 + 1.3 * fbm(X, Z, 380.0, 2, 0.5, SEED + 63), 0.1, 1.0)
    fine = cuts(95.0, SEED + 67, 45.0, 1.7) * plain * np.clip(0.5 + 1.5 * fbm(X, Z, 210.0, 2, 0.5, SEED + 69), 0.0, 1.0)
    broad = down_the_slope(fbm(X, Z, 170.0, 3, 0.5, SEED + 71), gx, gz, CELL, 60.0)       # swells and bays between them
    down = -deep * rc["gully_m"] * 2.0 - fine * rc["gully_m"] * 0.75 - np.clip(0.35 - broad * 1.4, 0, 1) * rc["gully_m"] * 0.9
    bend = fbm(X, Z, 34.0, 3, 0.5, SEED + 73) * 12.0
    big, big_joint = blocks(X * 0.8 + bend, Z - bend, 47.0, SEED + 77)
    small, joint = blocks(X - bend * 0.7, Z * 0.75 + bend * 0.7, 17.0, SEED + 79)
    down -= (big ** 2 * rc["block_m"] * np.minimum(big_joint * 1.2, 1.0) * plain
             + small ** 2 * rc["block_m"] * 0.4 * np.minimum(joint * 1.3, 1.0) * layered * plain)
    H1 = H + down * bare
    H1 = droplets(H1, bare * 0.8 * (0.25 + 0.75 * plain) + 0.02, CELL, rc["drops"], SEED + 81, 2.0, 0.3, 0.15, 60)
    H1 = np.minimum(H1, H + 1.5)
    H1 += beds(X, Z, H1, rc["bed_m"][0], rc["bed_m"][1], rc["ledge_m"], SEED + 83, 34.0) * bare * (0.35 + 0.65 * layered)
    H1 += beds(X, Z, H1, rc["bed_m"][0] * 0.4, rc["bed_m"][1] * 0.35, 2.4, SEED + 85, 34.0, 90.0) * bare * layered * 0.7
    H1 = slump(H1, CELL, np.full(H.shape, rc["steepest"]), 3)
    H1 = np.minimum(H1, ndi.rank_filter(H1, -3, 3) + 0.5)       # no single points standing up as spikes
    return np.where(where > 0, np.where(bare > 0, H1, np.minimum(H1, H)), H)


def summit(X, Z, H):
    """The hill the tower's footings were made for (tower/summit_hill.py), run out into the mountain round it, with crags on its flanks."""
    tower = CFG["tower"]
    x, y = summit_hill.model_axes(tower, X, Z)
    rim = summit_hill.rim(x, y)
    near = rim < tower["blend"] + 0.05
    x, y, r = x[near], y[near], rim[near]
    k = np.minimum(1.0, tower["true_to"] / np.maximum(r, 1e-6))      # further out the edge's height carries on, falling slowly
    hill = tower["y"] + summit_hill.natural(6 + (x - 6) * k, -12 + (y + 12) * k) - np.maximum(r - tower["true_to"], 0) * tower["falls_m"]
    out = H.copy()
    out[near] += (hill - out[near]) * (1 - smoothstep(tower["true_to"] - 0.25, tower["blend"], r))
    away, _, _ = summit_hill.away_from_walls(tower, X[near], Z[near])
    crag = np.zeros(len(r))
    for cx, cy, reach, high in tower["crags"]:
        crag = np.maximum(crag, high * np.exp(-((x - cx) ** 2 + (y - cy) ** 2) / (reach * reach)))
    XN, ZN = X[near][None], Z[near][None]
    lumps = ridged(XN, ZN, 34.0, 4, 0.55, SEED + 211)[0] * 1.5 + 0.35 * fbm(XN, ZN, 11.0, 2, 0.5, SEED + 213)[0]
    out[near] += crag * smoothstep(0.42, 0.66, lumps * np.minimum(crag / 3.0, 1.0)) * smoothstep(3.0, 9.0, away)
    return out


def wall_drifts(X, Z, H):
    """Snow banked against the tower's buildings: long on the side away from the wind, a scoured hollow and a low bank on the other."""
    tower = CFG["tower"]
    near = np.hypot(X - tower["x"], Z - tower["z"]) < 230
    away, dx, dz = summit_hill.away_from_walls(tower, X[near], Z[near])
    x, y = summit_hill.model_axes(tower, X[near], Z[near])
    a = np.radians(CFG["drifts"]["wind_degrees"])
    lee = dx * np.sin(a) - dz * np.cos(a)
    uneven = np.clip(0.8 + 1.3 * fbm(X[near][None], Z[near][None], 19.0, 3, 0.5, SEED + 217)[0], 0.1, 1.6)
    reach = 3.4 + 3.6 * np.clip(lee, 0, 1)
    bank = tower["bank_m"] * (0.55 + 0.45 * lee) * np.exp(-(away / reach) ** 2) * uneven
    bank -= 0.45 * np.clip(-lee, 0, 1) * np.exp(-((away - 5.5) / 2.2) ** 2)
    # kept clear: the quay and its yard, and the ground before the rear gate
    clear = np.maximum(smoothstep(-58, -66, y) * smoothstep(90, 78, x) * smoothstep(-40, -30, x), smoothstep(42, 50, y) * smoothstep(24, 18, np.abs(x - 28)))
    out = H.copy()
    out[near] += bank * (1 - clear) * (away > 0)
    return out


def shore(X, Z, H, where):
    """A low bluff of rock and ice along the sea, broken into points and coves. Rounded: the mesh has a point every 2 m, and
    a joint or a step narrower than that shows as a crease."""
    sc = CFG["shore"]
    H = H + fbm(X, Z, 62.0, 4, 0.5, SEED + 87) * sc["coves_m"] * where * smoothstep(SEA - 14, SEA - 3, H) * (1 - smoothstep(SEA + 6, SEA + 26, H))
    broken = np.clip(0.5 + 1.5 * fbm(X, Z, 120.0, 3, 0.5, SEED + 89), 0.0, 1.0)
    up = smoothstep(SEA - 0.8, SEA + 1.8, H) * (1 - smoothstep(SEA + 2, SEA + 16, H))
    H = H + up * broken * where * sc["bluff_m"] * np.clip(0.75 + 1.1 * fbm(X, Z, 24.0, 2, 0.45, SEED + 97), 0.2, 1.3)
    low = (1 - smoothstep(SEA + 9, SEA + 20, H)) * where
    soft = slump(H, CELL, np.full(H.shape, sc["steepest"]), 14)
    soft = soft * 0.4 + ndi.gaussian_filter(soft, 0.9) * 0.6
    return H + (np.minimum(soft, H + 1.0) - H) * low


def drifts(X, Z, H, where):
    """What the wind leaves on open snow: long low drifts lying along it, and scoured hollows between."""
    dc = CFG["drifts"]
    a = np.radians(dc["wind_degrees"])
    along, over = X * np.sin(a) - Z * np.cos(a), X * np.cos(a) + Z * np.sin(a)
    sway = fbm(X, Z, 160.0, 3, 0.5, SEED + 103) * 30
    big = fbm(along / 3.2, over + sway, 46.0, 3, 0.5, SEED + 107)
    small = fbm(along / 3.0, over + sway, 15.0, 2, 0.5, SEED + 109)
    lying = 1 - smoothstep(0.55, 0.85, slope_of(H, CELL, 2.0))
    lying = ndi.gaussian_filter(lying, 1.5) * smoothstep(SEA + 1, SEA + 14, H)
    return H + (big * dc["big_m"] + small * dc["small_m"]) * lying * where


def hollows(H, cell, scales):
    """1 on open ground, toward 0 the deeper a point lies in a hollow, over several sizes of hollow."""
    deep = np.zeros_like(H)
    for metres, share in scales:
        deep += np.clip((ndi.gaussian_filter(H, metres / cell) - H) / (metres * 0.55), -0.25, 1.0) * share
    return np.clip(1.0 - deep * 1.8, 0.0, 1.0)


def picture(name, *planes):
    os.makedirs(TEXTURES, exist_ok=True)
    a = np.round(np.clip(np.stack(planes, -1), 0, 1) * 255).astype(np.uint8)
    Image.fromarray(a, "RGBA").save(os.path.join(TEXTURES, name + ".png"), optimize=False, compress_level=9)
    print("%s: %d px" % (name, a.shape[0]))


def bareness(X, Z, H, cell, near, wide, seed):
    """0..1, 0.5 where rock and snow meet: rock on steep ground and on crests the wind scours, snow in hollows and gullies.
    near, wide: the sizes (m) the slope is looked at."""
    steep = np.degrees(np.arctan(slope_of(H, cell, near / cell))) * 0.6 + np.degrees(np.arctan(slope_of(H, cell, wide / cell))) * 0.4
    crest = np.clip((H - ndi.gaussian_filter(H, wide * 1.5 / cell)) / wide, -1, 1)
    rc = CFG["rock"]
    x = (steep - rc["bare_degrees"]) / 24.0 + crest * 0.55 + 0.20 * fbm(X, Z, wide * 6, 4, 0.55, seed) + 0.10 * fbm(X, Z, wide * 0.9, 3, 0.55, seed + 1)
    x += 0.10 * np.clip((H - 250) / 300, -1, 1)      # the summit is blown barer than the coast
    return np.clip(0.5 + x * 0.5, 0, 1)


def core_map(H, lone):
    """map_shape.png: see LAND_MAPS above."""
    size = int(SIZE)
    x = np.arange(size) + 0.5 - SIZE / 2
    X, Z = np.meshgrid(x, x)
    F = sample(H, SIZE, CELL, X, Z, 3)
    lone = sample(lone, SIZE, CELL, X, Z)
    bare = bareness(X, Z, F, 1.0, 1.5, 10.0, SEED + 113) * lone
    rock = smoothstep(0.42, 0.62, bare)
    # finer than the mesh: thin beds and joints on rock, sastrugi on snow
    plain = smoothstep(-0.22, 0.18, fbm(X, Z, 330.0, 3, 0.5, SEED + 53))       # as rock_forms
    layered = smoothstep(-0.15, 0.25, fbm(X, Z, 420.0, 3, 0.5, SEED + 57))
    inland = smoothstep(SEA + 2, SEA + 12, F)
    fine = beds(X, Z, F, 1.4, 4.0, 1.6, SEED + 127, 34.0, 60.0) * (0.3 + 0.6 * layered)
    bend = fbm(X, Z, 14.0, 3, 0.5, SEED + 131) * 4.0
    val, joint = blocks(X + bend, Z - bend, 7.5, SEED + 137)
    fine -= (val ** 2 * 1.0 * np.minimum(joint * 1.3, 1.0) + (1 - smoothstep(0.0, 0.35, joint)) * 0.35) * (0.25 + 0.75 * plain) * (0.3 + 0.7 * inland)
    a = np.radians(CFG["drifts"]["wind_degrees"])
    along, over = X * np.sin(a) - Z * np.cos(a), X * np.cos(a) + Z * np.sin(a)
    where = np.clip(0.5 + 1.6 * fbm(X, Z, 210.0, 3, 0.5, SEED + 139), 0, 1)
    ripples = np.clip(ridged(along / 4.0 + bend, over + bend, 7.0, 2, 0.5, SEED + 149) - 0.35, 0, 1) * 0.34 * where
    F = F + fine * rock + ripples * (1 - rock)
    gz, gx = np.gradient(F, 1.0)
    k = np.minimum(1.0, 3.0 / np.maximum(np.hypot(gx, gz), 1e-6))
    l = 1.0 / np.sqrt((gx * k)**2 + (gz * k)**2 + 1)
    picture("map_shape", 0.5 - 0.5 * gx * k * l, 0.5 - 0.5 * gz * k * l, hollows(F, 1.0, ((3, 0.35), (12, 0.35), (45, 0.3))), bare)


@njit
def sunlit(H, cell, azimuth, elevation, reach):
    """0..1: whether the sun reaches each point past the land up to `reach` metres in front of it."""
    n = H.shape[0]
    a, e = np.radians(azimuth), np.tan(np.radians(elevation))
    sx, sz = np.sin(a), -np.cos(a)
    out = np.ones(H.shape)
    steps = int(reach / cell)
    for j in range(n):
        for i in range(n):
            worst = -1e9
            for k in range(1, steps):
                x, z = i + sx * k, j + sz * k
                if x < 0 or z < 0 or x >= n - 1 or z >= n - 1:
                    break
                ii, jj = int(x), int(z)
                u, v = x - ii, z - jj
                h = (H[jj, ii] * (1 - u) + H[jj, ii + 1] * u) * (1 - v) + (H[jj + 1, ii] * (1 - u) + H[jj + 1, ii + 1] * u) * v
                over = h - H[j, i] - k * cell * e
                worst = max(worst, over / (4.0 + k * cell * 0.02))
            out[j, i] = min(max(0.5 - worst, 0.0), 1.0)
    return out


def far_map(far_h, H):
    """far_shape.png: see LAND_MAPS above."""
    size = CFG["far_map_px"]
    cell = FAR_SIZE / size
    x = (np.arange(size) + 0.5) * cell - FAR_SIZE / 2
    X, Z = np.meshgrid(x, x)
    F = sample(far_h, FAR_SIZE, FAR_FINE, X, Z, 3)
    core = np.maximum(np.abs(X), np.abs(Z)) < SIZE / 2 - 20
    F = np.where(core, sample(H, SIZE, CELL, X, Z, 1), F)
    bare = bareness(X, Z, F, cell, 10.0, 45.0, SEED + 113)
    rock = smoothstep(0.42, 0.62, bare)
    bend = fbm(X, Z, 160.0, 3, 0.5, SEED + 151) * 50
    val, joint = blocks(X + bend, Z - bend, 140.0, SEED + 157)
    layered = smoothstep(-0.05, 0.35, fbm(X, Z, 1500.0, 3, 0.5, SEED + 159))
    F2 = F + (beds(X, Z, F, 30.0, 80.0, 24.0, SEED + 163, 60.0, 700.0) * layered - val ** 2 * 12 * np.minimum(joint, 1.0)) * rock
    gz, gx = np.gradient(F2, cell)
    l = 1.0 / np.sqrt(gx * gx + gz * gz + 1)
    sun = ndi.gaussian_filter(sunlit(F, cell, SUN[0], SUN[1], 3500.0), 0.6)
    open_sky = hollows(F2, cell, ((25, 0.4), (110, 0.35), (350, 0.25)))
    picture("far_shape", 0.5 - 0.5 * gx * l, 0.5 - 0.5 * gz * l, open_sky * (0.35 + 0.65 * sun), bare)


def main():
    if "--from" in sys.argv:      # to try the rock and the shore: what --keep saved
        kept = np.load(sys.argv[sys.argv.index("--from") + 1])
        return finish(Track(), kept["H"], kept["far_h"], kept["road2"], kept["top"])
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
    stream_beds = np.concatenate([b[:, :3] for _, b in streams]) if streams else np.zeros((0, 3))
    x = np.concatenate([pts[:, 0], pull[keep, 0], stream_beds[:, 0]])
    z = np.concatenate([pts[:, 1], pull[keep, 2], stream_beds[:, 1]])
    y = np.concatenate([pts[:, 2], pull[keep, 1], stream_beds[:, 2]])
    w = np.concatenate([pw * 0.5, np.full(keep.sum(), 0.6), np.full(len(stream_beds), 0.05)])
    nf, XF, ZF = grid(FAR_SIZE, FAR_CELL)
    far = sheet(FAR_SIZE, FAR_CELL, x, z, y, w, CFG["tension_far"])
    base_cell = 8.0
    nb, XB, ZB = grid(SIZE, base_cell)
    rim = sample(far, FAR_SIZE, FAR_CELL, XB, ZB, 3)
    inside = (np.abs(x) < SIZE / 2 - 1) & (np.abs(z) < SIZE / 2 - 1)
    core = sheet(SIZE, base_cell, x[inside], z[inside], y[inside], w[inside] * np.where(np.arange(len(x))[inside] < len(pts), 0.4, 1.0),
                 CFG["tension"], rim)
    print("sheet: far %.0f..%.0f, core %.0f..%.0f" % (far.min(), far.max(), core.min(), core.max()))

    # 2, 3. ridges. The same field on both maps, so they meet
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
    far_h = far_land(far, ridges)

    if "--far-only" in sys.argv:      # to try the mountains: nothing is saved
        far_h = np.maximum(far_h, CFG["sea_bed_m"])
        pictures(preview, track, sample(core, SIZE, base_cell, *grid(SIZE, CELL)[1:]), far_h)
        return

    # buttresses: ribs and bays on steep faces, starting closer to the road than the ridges do
    gz, gx = np.gradient(ndi.gaussian_filter(H, 6), work)
    face = smoothstep(0.45, 1.0, np.hypot(gx, gz)) * smoothstep(*CFG["buttress"]["road_m"], road)
    bend = fbm(X, Z, 240.0, 3, 0.5, SEED + 23) * 70
    ribs = ridged(X + bend, Z - bend, CFG["buttress"]["wave_m"], 5, 0.5, SEED + 29) - 0.4
    bold = np.clip(0.75 + 1.3 * fbm(X, Z, 520.0, 2, 0.5, SEED + 31), 0.2, 1.35)      # some stand far out, some hardly
    H += ribs * bold * CFG["buttress"]["amplitude_m"] * face * smoothstep(SEA - 15, SEA + 40, H)

    # smaller lumps everywhere on land, a little even near the road
    lumps = fbm(X, Z, 170.0, 4, 0.5, SEED + 7)
    H += lumps * CFG["lumps_m"] * (0.12 + 0.88 * smoothstep(40, 160, road)) * smoothstep(SEA - 20, SEA + 60, H)

    # 4. streams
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

    # 5. weather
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
    H = H + (sample(far_h, FAR_SIZE, FAR_FINE, X, Z, 3) - H) * (1 - smoothstep(0, CFG["rim_m"], edge))

    # 6. fit to the road again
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

    # up to full size
    n2, X2, Z2 = grid(SIZE, CELL)
    H = sample(H, SIZE, work, X2, Z2, 3)
    road2 = sample(road, SIZE, work, X2, Z2)
    H += fbm(X2, Z2, 26.0, 3, 0.5, SEED + 17) * CFG["bumps_m"] * smoothstep(30, 80, road2)
    H = summit(X2, Z2, H)

    # 7. clearance. The ceiling starts 5 m outside the envelope: the pieces along the road are drawn 4 m apart from afar
    _, cf, rf, uf = track.fine(1.0)
    rise = np.full((n2, n2), float(CFG["cut_slope"]))
    for x0, z0, reach, slope in CFG["cliffs"]:
        rise = np.maximum(rise, CFG["cut_slope"] + (slope - CFG["cut_slope"]) * (1 - smoothstep(reach * 0.6, reach, np.hypot(X2 - x0, Z2 - z0))))
    rise *= 1 + 0.45 * fbm(X2, Z2, 260.0, 3, 0.5, SEED + 19) + 0.3 * fbm(X2, Z2, 85.0, 3, 0.5, SEED + 37)
    top = ceiling(n2, SIZE, CELL, cf, rf, uf, HALF_W + 5.0, H_BOT - CFG["clear_margin_m"], rise, 74.0)
    top = np.minimum(top, cone(top.copy(), rise * CELL))

    def under_top(H):
        k = 5.0
        t = np.clip(0.5 + 0.5 * (top - H) / k, 0, 1)
        soft_min = top * (1 - t) + H * t - k * t * (1 - t)
        return np.where(top < 1e5, np.minimum(np.minimum(H, top), np.where(road2 > 34, soft_min, np.minimum(H, top))), H)

    H = under_top(H)
    if "--keep" in sys.argv:
        np.savez(sys.argv[sys.argv.index("--keep") + 1], H=H, far_h=far_h, road2=road2, top=top)
    finish(track, H, far_h, road2, top)


def finish(track, H, far_h, road2, top):
    """Steps 8 and 9, and everything that is written."""
    preview = sys.argv[sys.argv.index("--preview") + 1] if "--preview" in sys.argv else None
    tower = CFG["tower"]
    _, X2, Z2 = grid(SIZE, CELL)

    # 8. rock
    away, _, _ = summit_hill.away_from_walls(tower, X2, Z2)      # nothing is cut away under the tower's footings
    lone = smoothstep(9, 42, away)
    inland = smoothstep(8, 130, np.minimum(SIZE / 2 - np.abs(X2), SIZE / 2 - np.abs(Z2)))     # the rim stays as the far land has it
    # from 34 m off the centreline: the ground right under the road stays, so no gap opens there
    H = rock_forms(X2, Z2, H, smoothstep(33, 38, road2) * lone * inland)

    # 9. shore and drifts
    H = shore(X2, Z2, H, smoothstep(36, 70, road2) * inland)
    H = drifts(X2, Z2, H, smoothstep(38, 90, road2) * (0.15 + 0.85 * lone) * inland)
    H = wall_drifts(X2, Z2, H)
    H = np.minimum(H, top)
    H = np.maximum(H, CFG["sea_bed_m"])
    # no specks of land out at sea
    parts, count = ndi.label(far_h > SEA - 3)
    small = np.isin(parts, 1 + np.flatnonzero(ndi.sum_labels(np.ones_like(far_h), parts, np.arange(1, count + 1)) < 14000))
    far_h = np.where(small, SEA - 20, far_h)
    far_h = np.maximum(far_h, CFG["sea_bed_m"])

    save("terrain", H, SIZE, CELL, "The Drop's ground, made by tools/the_drop/make_land.py.")
    save("far_land", far_h, FAR_SIZE, FAR_FINE, "The land beyond The Drop's core map, made by tools/the_drop/make_land.py. bake_land.gd makes it a mesh; no height term reads it.")
    core_map(H, smoothstep(0.5, 4.0, away))
    far_map(far_h, H)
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
    for name, F, size, cell in (("core", H, SIZE, CELL), ("far", far, FAR_SIZE, FAR_FINE)):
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
