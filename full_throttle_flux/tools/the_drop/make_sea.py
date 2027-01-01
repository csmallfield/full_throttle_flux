"""Step 4 of The Drop's land: what the sea has to know of the land, and the ice along it.

    python make_sea.py [--preview DIR]

Reads  track_samples.json, land_config.json ("sea", "ice"), and the heights make_land.py wrote.
Writes res://.godot/the_drop_sea/ (not kept in the repo: bake_sea.gd turns it into scenes/tracks/the_drop/land/sea/ right after)
Same input, same bytes. Needs numpy, scipy, numba, contourpy, shapely and Pillow.

  places    a "place" for each point of the core map (sea_waves.gdshaderinc of the world builder's water): how deep it is, how many
            seconds a wave still needs to the shore, and the way there. The world builder's own bake (WaterMap) also solves rivers and
            lakes, which this level doesn't have, and knows nothing of an ice foot. Here the sea's edge is where ice or land meets it.
  shelter   open water upwind for eight winds, 32 m apart. Less among packed floes (they damp short waves) and round the road
            where it runs over the sea ("calm" in the config).
  land      the whole land from above, coarse, with the light on it: what the sea mirrors.
  deck      how high the road hangs over the water at the foot of the drop, for its mirror image and its shade there.
  ice foot  the shelf of ice that grows along an arctic shore: a strip that follows the waterline, smoothed, and hides the
            land's 2 m grid there. It's broken by gaps where the waves reach the rock.
  floes     broken plates: packed in some of the bays, scattered further out, and a few large ones. One mesh for each square of the
            map, with each floe's middle in its vertices, so that the shader can rock each one by itself.
Nothing of the ice comes into the clearance envelope (check_clearance.gd), nor near the road's stretch over the sea.
"""
import json
import os
import sys

import contourpy
import numpy as np
from numba import njit
from PIL import Image, ImageDraw
from scipy import ndimage as ndi
from scipy.spatial import Voronoi, cKDTree
from shapely.geometry import Polygon
from shapely.ops import unary_union

import make_land as land
from make_land import CELL, CFG, FAR_FINE, FAR_SIZE, FIELDS, SEA, SEED, SIZE, fbm, grid, sample, smoothstep

OUT = os.path.normpath(os.path.join(land.HERE, "..", "..", ".godot", "the_drop_sea"))
SC, IC = CFG["sea"], CFG["ice"]
STEP = SC["step_m"]
DECK_M = 16.0
RIM_M = 420.0
SHELTER_M, OPEN_MOST, ARRIVE_MOST, RUN_UP_MPS = 32.0, 4000.0, 32.0, 3.5      # as SeaWaves and WaterMap have them


def heights(name):
    about = json.load(open(os.path.join(FIELDS, name + ".json"), encoding="utf-8"))
    n = about["size_px"]
    low, high = about["range"]
    return np.fromfile(os.path.join(FIELDS, name + ".r16"), "<u2").reshape(n, n) / 65535.0 * (high - low) + low


def line_noise(s, wave, seed, octaves=3):
    """Noise along a line, about -1..1."""
    return fbm(np.asarray(s, float)[None, :], np.full((1, len(s)), seed * 7.31), wave, octaves, 0.5, SEED + seed)[0] * 1.6


def speed(depth):
    """As sea_speed in the shader."""
    return 13.2706 * np.tanh((np.maximum(depth, 0.3) * 0.05570) ** 0.75) ** 0.666667


# --- the ice foot --------------------------------------------------------------------------------------------

def ice_foot(H, top, exposed):
    """Strips along the waterline. Returns (vertices, normals, indices) and the outlines the sea ends at."""
    n = H.shape[0]
    x = np.arange(n) * CELL - SIZE / 2
    soft = ndi.gaussian_filter(H, 0.8)
    gz, gx = np.gradient(ndi.gaussian_filter(H, 2.0), CELL)
    lines = contourpy.contour_generator(x, x, soft).lines(SEA)
    vertices, faces, outlines = [], [], []
    count = 0
    for k, line in enumerate(sorted(lines, key=lambda l: (-len(l), l[0][0], l[0][1]))):
        closed = np.hypot(*(line[0] - line[-1])) < 1e-6
        s = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(line, axis=0).T))])
        if s[-1] < 40.0:
            continue
        m = int(s[-1] / IC["foot_step_m"])
        t = np.arange(m) * (s[-1] / m)
        p = np.stack([np.interp(t, s, line[:, c]) for c in range(2)], 1)
        p = ndi.gaussian_filter1d(p, 2.6 / IC["foot_step_m"], axis=0, mode="wrap" if closed else "nearest")
        along = np.roll(p, -1, 0) - np.roll(p, 1, 0) if closed else np.gradient(p, axis=0)
        out = np.stack([along[:, 1], -along[:, 0]], 1) / np.maximum(np.hypot(*along.T), 1e-6)[:, None]
        down = np.stack([sample(-gx, SIZE, CELL, p[:, 0], p[:, 1]), sample(-gz, SIZE, CELL, p[:, 0], p[:, 1])], 1)
        if np.mean(np.sum(out * down, 1)) < 0:
            out = -out
        ground = lambda u: sample(H, SIZE, CELL, p[:, 0] + out[:, 0] * u, p[:, 1] + out[:, 1] * u) - SEA
        # where there is ice at all: less where the sea comes in from far, none on sheer rock
        steep = np.clip((ground(-6.0) - 2.0) / 9.0, 0, 1)
        open_here = sample(exposed, SIZE, SHELTER_M, p[:, 0], p[:, 1])
        there = line_noise(t + k * 977, 75.0, 11) + 0.55 - 0.5 * steep - 0.35 * open_here
        ice = smoothstep(-0.03, 0.03, there)      # it ends broken off, not thinned out
        # its height and how far it reaches out, in blocks as it breaks
        block = np.floor((t + line_noise(t, 9.0, 13) * 3.0) / 4.7)
        dice = np.modf(np.sin(block * 12.9898 + k * 78.233) * 43758.5453)[0]
        big = np.floor((t + line_noise(t, 17.0, 14) * 5.0) / 13.0)
        lift = np.modf(np.sin(big * 39.346 + k * 11.135) * 24634.6345)[0]
        shelf = np.clip(0.80 + 0.38 * line_noise(t + k * 977, 34.0, 17) + 0.16 * dice + 0.22 * lift, 0.30, 1.6)
        reach = np.clip(2.4 + 1.7 * line_noise(t + k * 977, 24.0, 19) + 0.8 * dice + 0.9 * lift + 0.35 * line_noise(t, 2.6, 23), 1.0, 5.5)
        reach = ndi.gaussian_filter1d(reach, 0.45)
        inland = np.clip(4.0 + 2.5 * line_noise(t + k * 977, 28.0, 29), 2.0, 7.0)
        for _ in range(12):       # not up a steep bank
            inland = np.where(ground(-inland) > shelf + 1.3, np.maximum(inland * 0.85, 0.8), inland)
        inland = ndi.gaussian_filter1d(inland, 2.5)
        shelf_in = shelf * 1.12 + 0.12
        lump = 0.10 * line_noise(t, 3.1, 31)
        rows = [(-inland, ground(-inland) - 0.35), (-inland * 0.55, np.maximum(ground(-inland * 0.55) + 0.10, shelf_in)),
                (-0.1 * inland, np.maximum(ground(-0.1 * inland) + 0.10, shelf_in * 0.97 + lump)), (reach * 0.55, shelf + lump * 1.4),
                (reach - 0.35, shelf * 0.93 + lump * 0.5), (reach, shelf * 0.93 - 0.16), (reach, shelf * 0.93 - 0.16),
                (reach - 0.10 - 0.12 * dice, shelf * 0.45), (reach - 0.42, np.full(m, 0.10)), (reach - 0.30, np.full(m, -1.2))]
        strip = []
        for u, y in rows:
            q = p + out * np.asarray(u)[:, None]
            y = np.minimum(np.where(ice < 1, y * ice - 1.6 * (1 - ice), y) + SEA, sample(top, SIZE, CELL, q[:, 0], q[:, 1]) - 0.3)
            strip.append(np.stack([q[:, 0], y, q[:, 1]], 1))
        V = np.stack(strip, 1)                      # along, across
        across = V.shape[1]
        turns = m if closed else m - 1
        a = (np.arange(turns)[:, None] * across + np.arange(across - 1)[None, :]).ravel()
        a = a[(a % across) != 5]                    # the rim: two rows in one place, so that the edge is sharp
        b = (a + across) % (m * across)
        shown = np.maximum(ice[a // across], ice[b // across]) > 0.02
        a, b = a[shown], b[shown]
        tri = np.concatenate([np.stack([a, b, a + 1], 1), np.stack([b, b + 1, a + 1], 1)])
        # clockwise from outside is Godot's front
        flat = V.reshape(-1, 3)
        one = np.cross(flat[tri[:, 1]] - flat[tri[:, 0]], flat[tri[:, 2]] - flat[tri[:, 0]])
        tops = (tri[:, 0] % across) < 4
        if np.sum(one[tops, 1]) > 0:
            tri = tri[:, ::-1]
        vertices.append(flat)
        faces.append(tri + count)
        count += len(flat)
        edge = p + out * np.where(ice > 0.5, reach - 0.3, -1.0)[:, None]
        outlines.append((edge, p, closed))
    V, F = np.concatenate(vertices), np.concatenate(faces)
    N = np.zeros_like(V)
    side = np.cross(V[F[:, 2]] - V[F[:, 0]], V[F[:, 1]] - V[F[:, 0]])
    for c in range(3):
        np.add.at(N, F[:, c], side)
    N /= np.maximum(np.linalg.norm(N, axis=1), 1e-9)[:, None]
    used = np.unique(F)
    back = np.zeros(len(V), int)
    back[used] = np.arange(len(used))
    print("ice foot: %.1f km of shore, %d vertices" % (sum(len(o[1]) for o in outlines) * IC["foot_step_m"] / 1000, len(used)))
    return V[used], N[used], back[F], outlines


# --- the sea's places ----------------------------------------------------------------------------------------

@njit
def arrival(T, slow, step, rounds):
    """Seconds to the shore: T is known near it, and each metre further costs `slow` seconds (swept until it settles)."""
    n = T.shape[0]
    for _ in range(rounds):
        for sj, si in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
            for jj in range(n):
                j = jj if sj > 0 else n - 1 - jj
                for ii in range(n):
                    i = ii if si > 0 else n - 1 - ii
                    a = min(T[j, i - 1] if i > 0 else 1e9, T[j, i + 1] if i < n - 1 else 1e9)
                    b = min(T[j - 1, i] if j > 0 else 1e9, T[j + 1, i] if j < n - 1 else 1e9)
                    f = slow[j, i] * step
                    t = min(a, b) + f if abs(a - b) >= f else 0.5 * (a + b + np.sqrt(2 * f * f - (a - b) ** 2))
                    if t < T[j, i]:
                        T[j, i] = t
    return T


def places(H, outlines):
    """The four numbers for each point, and how far each point is from the sea's edge (metres, below 0 inside)."""
    fine = 1.0
    size = int(SIZE / fine)
    x = (np.arange(size) + 0.5) * fine - SIZE / 2
    dry = sample(H, SIZE, CELL, *np.meshgrid(x, x), 1) > SEA
    image = Image.fromarray(dry.astype(np.uint8))
    draw = ImageDraw.Draw(image)
    for edge, line, closed in outlines:
        m = len(edge)
        for k in range(m if closed else m - 1):
            q = (k + 1) % m
            quad = [edge[k], edge[q], line[q], line[k]]
            draw.polygon([tuple((v + SIZE / 2) / fine) for v in quad], fill=1)
    dry = np.asarray(image) > 0
    off = np.where(dry, 0.5 - ndi.distance_transform_edt(dry), ndi.distance_transform_edt(~dry) - 0.5) * fine
    off = ndi.gaussian_filter(off, 1.0)
    n = int(SIZE / STEP) + 1
    g = np.arange(n) * STEP - SIZE / 2
    X, Z = np.meshgrid(g, g)
    away = ndi.map_coordinates(off, [(Z + SIZE / 2) / fine - 0.5, (X + SIZE / 2) / fine - 0.5], order=1, mode="nearest")
    # under an ice foot it's deep enough at once, on a bare shore it grows from nothing
    depth = np.maximum(SEA - sample(ndi.gaussian_filter(H, 1.0), SIZE, CELL, X, Z), away * 0.3)
    depth = np.where(away > 0, np.minimum(depth, 0.35 + away * 1.2), np.maximum(away * 0.3, -3.0))
    depth = np.maximum(depth, np.minimum(away * 0.2, 45.0))       # deep soon, or the map's edge would show: beyond it the sea is as deep as at its rim
    slow = 1.0 / speed(depth)
    T = arrival(np.where(away < STEP * 1.5, np.maximum(away, 0) * slow, 1e9), slow, STEP, 3)
    T = np.where(away < 0, away / RUN_UP_MPS, np.minimum(T, ARRIVE_MOST))
    # rounder the further out it is: crests keep to every stone at the shore and run straight further off
    blurred = T
    for sigma in (4.0, 8.0, 16.0, 32.0, 64.0):
        w = smoothstep(sigma * 1.5, sigma * 4.0, away)
        blurred = blurred * (1 - w) + ndi.gaussian_filter(T, sigma / STEP) * w
    T = np.minimum(blurred, ARRIVE_MOST)
    gz, gx = np.gradient(ndi.gaussian_filter(T, 1.0), STEP)
    l = np.maximum(np.hypot(gx, gz), 1e-9)
    straight = np.clip((l * speed(depth) - 0.35) / 0.4, 0, 1)          # 1 where one shore's waves come in, less where two meet
    much = 1 - (1 - straight) * smoothstep(3.0, 6.0, T)
    much = np.where((T >= ARRIVE_MOST - 0.01) | (away < -30), 0, much)
    out = np.stack([depth, T, -gx / l * much, -gz / l * much], -1).astype(np.float32)
    # the map's rim is what the sea has beyond it, so no land there
    for rim in (np.s_[:2, :], np.s_[-2:, :], np.s_[:, :2], np.s_[:, -2:]):
        out[rim] = (45.0, ARRIVE_MOST, 0.0, 0.0)
    return out, away


def shelter(H, far):
    """Open water upwind (0..1, the root of its share of OPEN_MOST) for eight winds, SHELTER_M apart. Land has its neighbours'."""
    n = int(SIZE / SHELTER_M) + 1
    g = np.arange(n) * SHELTER_M - SIZE / 2
    X, Z = np.meshgrid(g, g)
    wide = sample(H, SIZE, CELL, *grid(FAR_SIZE, FAR_FINE)[1:], 1)
    _, XF, ZF = grid(FAR_SIZE, FAR_FINE)
    whole = np.where(np.maximum(np.abs(XF), np.abs(ZF)) < SIZE / 2 - 12, wide, far)
    here = sample(ndi.uniform_filter((H < SEA).astype(float), 9), SIZE, CELL, X, Z)
    out = np.zeros((n, n, 8))
    for wind in range(8):
        a = wind * np.pi / 4
        way = -np.array([np.cos(a), np.sin(a)])
        going, metres = np.ones((n, n)), np.zeros((n, n))
        for k in range(int(OPEN_MOST / 24)):
            t = 40.0 + k * 24.0
            going *= sample(whole, FAR_SIZE, FAR_FINE, X + way[0] * t, Z + way[1] * t, 1) < SEA + 1
            metres += going * 24.0
        out[..., wind] = np.sqrt(np.clip(metres / OPEN_MOST, 0, 1))
    w = np.maximum(here, 1e-4)
    for _ in range(3):
        num = np.stack([ndi.gaussian_filter(out[..., k] * w, 1.0) for k in range(8)], -1)
        den = ndi.gaussian_filter(w, 1.0)
        out = num / den[..., None]
        w = np.maximum(den, 1e-6)
    # beyond the map the sea goes on as at its rim: open water all round, or a sheltered place there would draw a straight line to the horizon
    rim = smoothstep(RIM_M, 0.0, SIZE / 2 - np.maximum(np.abs(X), np.abs(Z)))[..., None]
    return out * (1 - rim) + 0.95 * rim


# --- floes ---------------------------------------------------------------------------------------------------

def outline(poly, rough, random):
    """A broken plate's edge: straight breaks between corners that are chipped, and small dents all along. None if too little is left."""
    if poly.is_empty:
        return None
    if poly.geom_type != "Polygon":
        poly = max(poly.geoms, key=lambda q: q.area)
    size = np.sqrt(poly.area)
    poly = poly.simplify(size * 0.03)
    chip = min(size * 0.07, 0.5)
    p = poly.buffer(-chip, join_style="mitre").buffer(chip * 0.9, join_style="bevel")
    if p.is_empty:
        return None
    if p.geom_type != "Polygon":
        p = max(p.geoms, key=lambda q: q.area)
    line = p.exterior
    pts = np.asarray(line.coords)[:-1]
    each = float(np.clip(size * 0.24, 0.45, 2.6))
    out = []
    for k in range(len(pts)):           # each side in steps, its corners kept
        q = pts[(k + 1) % len(pts)]
        l = np.hypot(*(q - pts[k]))
        if l < each * 0.35:
            continue
        m = max(int(round(l / each)), 1)
        across = np.array([-(q - pts[k])[1], (q - pts[k])[0]]) / l
        for j in range(m):
            t = (j + (0.3 * random.uniform(-1, 1) if j else 0)) / m
            out.append(pts[k] + (q - pts[k]) * t + across * (rough * min(l, 6.0 * each) * random.uniform(-1, 1) if j else 0))
    out = np.array(out)
    return out if len(out) >= 4 and Polygon(out).is_valid else None


def shard(middle, size, random):
    """A small broken piece: a few corners round a middle, longer than wide."""
    m = random.randint(4, 8)
    turn = np.sort((np.arange(m) + random.uniform(-0.32, 0.32, m)) / m * 2 * np.pi)
    r = size * random.uniform(0.75, 1.15, m)
    q = np.stack([np.cos(turn) * r, np.sin(turn) * r * random.uniform(0.5, 1.0)], 1)
    a = random.uniform(0, 2 * np.pi)
    return middle + q @ np.array([[np.cos(a), np.sin(a)], [-np.sin(a), np.cos(a)]])


def floes(away, calm_open, road_keep, random):
    """Plates as (outline, freeboard, kind, radius). kind 0: brash and plates, 1: a large floe."""
    far_off = lambda x, z: ndi.map_coordinates(away, [(np.asarray(z) + SIZE / 2) / STEP, (np.asarray(x) + SIZE / 2) / STEP], order=1, mode="nearest")
    noise = lambda x, z, wave, seed: fbm(np.asarray(x)[None, :], np.asarray(z)[None, :], wave, 3, 0.5, SEED + seed)[0]
    bays = lambda x, z: noise(x, z, 430.0, 201)
    patches = lambda x, z: noise(x, z, 95.0, 203)
    half = SIZE / 2 - 60
    out, large = [], []
    taken = {}          # squares of 16 m: middles and radii of what's there, for the ones laid down later

    def free(mid, wide, gap):
        n = int(np.ceil((wide + 14) / 16))
        i, j = (mid // 16).astype(int)
        for jj in range(j - n, j + n + 1):
            for ii in range(i - n, i + n + 1):
                for x, z, r in taken.get((ii, jj), ()):
                    if np.hypot(x - mid[0], z - mid[1]) < r * 0.92 + wide + gap:
                        return False
        return True

    def lay(pts, kind, touching=False, gap=0.1):
        if pts is None:
            return False
        mid = np.asarray(Polygon(pts).centroid.coords[0])
        wide = np.hypot(*(pts - mid).T).max()
        if Polygon(pts).area < wide * wide * 0.75:      # a splinter
            return False
        if far_off(pts[:, 0], pts[:, 1]).min() < 0.2 or road_keep(pts[:, 0], pts[:, 1]).min() < 0:
            return False
        if any(np.hypot(*(mid - m)) < r + wide + 0.5 for m, r in large) or (not touching and not free(mid, wide, gap)):
            return False
        taken.setdefault(tuple((mid // 16).astype(int)), []).append((mid[0], mid[1], wide))
        if kind == 1:
            large.append((mid, wide))
        board = (0.07 + 0.05 * np.sqrt(wide) + 0.10 * random.uniform() ** 2) * (1.5 if kind == 1 else 1.0)
        out.append((pts, board, kind, wide))
        return True

    # a few large ones, far apart
    x, z = random.uniform(-half, half, (2, 420))
    a = far_off(x, z)
    want = smoothstep(-0.1, 0.4, bays(x, z) + 0.12) * smoothstep(55, 110, a) * (1 - smoothstep(850, 1300, a))
    for k in np.flatnonzero(random.uniform(0, 1, len(x)) < want * 0.8):
        if len(large) and min(np.hypot(*(m - (x[k], z[k]))) for m, _ in large) < 120:
            continue
        size = np.clip(11.0 * np.exp(random.normal(0, 0.55)), 6, 34)
        m = random.randint(6, 10)
        turn = (np.arange(m) + random.uniform(-0.4, 0.4, m)) / m * 2 * np.pi
        r = size * random.uniform(0.6, 1.1, m)
        lean = random.uniform(0, np.pi)
        q = np.stack([np.cos(turn) * r, np.sin(turn) * r * random.uniform(0.55, 0.95)], 1) @ np.array([[np.cos(lean), np.sin(lean)], [-np.sin(lean), np.cos(lean)]])
        poly = Polygon(q + (x[k], z[k]))
        lay(outline(poly.buffer(0), 0.05, random), 1)
    print("floes: %d large" % len(large))

    # packed: one sheet of ice along the shore of some bays, broken up small where the waves come in, whole plates between
    x, z = random.uniform(-half, half, (2, 1500000))
    a = far_off(x, z)
    keep = (a > -3) & (a < IC["pack_m"] * 1.6)
    x, z, a = x[keep], z[keep], a[keep]
    blown = sample(calm_open, SIZE, SHELTER_M, x, z)
    ragged = noise(x, z, 38.0, 207)
    pack = smoothstep(0.0, 0.30, bays(x, z) * 1.5 + 0.16 - 0.30 * blown + 0.45 * patches(x, z) + 0.30 * ragged - a / IC["pack_m"])
    keep = pack > 0
    x, z, a, pack, ragged = x[keep], z[keep], a[keep], pack[keep], ragged[keep]
    fine = np.clip(1.15 + 2.6 * np.clip(0.45 + 1.7 * noise(x, z, 31.0, 205), 0, 1) ** 1.4, 1.0, 3.6) * random.uniform(0.45, 1.0, len(x))
    tree = cKDTree(np.stack([x, z], 1))
    dead = np.zeros(len(x), bool)
    for k in range(len(x)):
        if not dead[k]:
            for q in tree.query_ball_point((x[k], z[k]), fine[k]):
                dead[q] |= q != k
    live = np.flatnonzero(~dead)
    pts = np.stack([x[live], z[live]], 1)
    pack, a = pack[live], a[live]
    cells = Voronoi(pts)
    joins = [[] for _ in live]
    for p, q in cells.ridge_points:
        joins[p].append(q)
        joins[q].append(p)
    group = np.full(len(live), -1)
    groups = []
    for k in random.permutation(len(live)):       # plates of several cells here and there, the rest are left single
        if group[k] >= 0:
            continue
        many = 1 if random.uniform() < 0.62 else int(np.clip(2 + random.exponential(4.0), 2, 22))
        mine, rim = [k], [k]
        group[k] = len(groups)
        while rim and len(mine) < many:
            near = [q for q in joins[rim[0]] if group[q] < 0 and np.hypot(*(pts[q] - pts[k])) < 1.6 * np.sqrt(many) + 1.5]
            if not near:
                rim.pop(0)
                continue
            q = near[random.randint(len(near))]
            group[q] = len(groups)
            mine.append(q)
            rim.append(q)
        groups.append(mine)
    for mine in groups:
        c = pack[mine].mean()
        polys = []
        for k in mine:
            region = cells.regions[cells.point_region[k]]
            if -1 in region or len(region) < 3:
                continue
            q = Polygon(cells.vertices[region])
            if q.area < 60:
                polys.append(q)
        if not polys:
            continue
        poly = unary_union(polys)
        size = np.sqrt(poly.area)
        if random.uniform() < 0.10 + 0.55 * (1 - c):
            # open water, with rubble in it
            for _ in range(random.poisson(min(poly.area * 0.16, 5))):
                spot = pts[mine[random.randint(len(mine))]] + random.uniform(-0.8, 0.8, 2)
                lay(shard(spot, np.clip(0.28 * np.exp(random.normal(0.2, 0.45)), 0.2, 0.9), random), 0, gap=0.02)
            continue
        gap = (0.05 + 0.16 * random.uniform() ** 2 + 0.55 * (1 - c) * random.uniform()) * min(size * 0.5, 1.0)
        made = outline(poly.buffer(-gap, join_style="mitre"), 0.035, random)
        if made is None:
            continue
        if c < 0.9:
            mid = made.mean(0)
            t = random.uniform(-1, 1) * 0.35 * (1 - c)
            made = mid + (made - mid) @ np.array([[np.cos(t), np.sin(t)], [-np.sin(t), np.cos(t)]]) * (1 - 0.12 * (1 - c))
        lay(made, 0, touching=True)
    print("floes: %d with the packed ones" % len(out))

    # strings and clusters further out: mostly rubble, a plate here and there
    x, z = random.uniform(-half, half, (2, 260000))
    a = far_off(x, z)
    c = patches(x, z) * 1.3 + 0.8 * bays(x, z) + 0.5 * noise(x, z, 27.0, 209) - 0.42
    chance = np.where((a > 5) & (a < 900), smoothstep(0.0, 0.5, c) * (1 - smoothstep(350, 900, a)), 0)
    for k in np.flatnonzero(random.uniform(0, 1, len(x)) < chance * 0.42):
        size = np.clip(0.75 * np.exp(random.normal(0, 0.85)), 0.3, 7.5)
        q = shard(np.array([x[k], z[k]]), size, random)
        lay(outline(Polygon(q).buffer(0), 0.05, random) if size > 1.5 else q, 0, gap=0.15)
    print("floes: %d in all" % len(out))
    return out


def floe_mesh(plates, random):
    """Vertices (12 numbers: x y z, normal, middle x z, radius, dice, snow, edge) and indices of some plates."""
    V, F, count = [], [], 0
    for pts, board, kind, wide in plates:
        m = len(pts)
        mid = pts.mean(0)
        area = 0.5 * np.sum(pts[:, 0] * np.roll(pts[:, 1], -1) - np.roll(pts[:, 0], -1) * pts[:, 1])
        if area < 0:
            pts = pts[::-1]
        out = pts - mid
        l = np.maximum(np.hypot(*out.T), 1e-6)[:, None]
        side = out / l
        dice = random.uniform()
        snow = np.clip(random.uniform(-0.2, 1.3), 0, 1)
        inset = min(0.03 + 0.045 * wide, 0.35)
        rings = [(pts - side * inset, board, np.array([0.12, 0.99]), 0.0), (pts, board * 0.72, np.array([0.6, 0.8]), 1.0),
                 (pts, board * 0.72, np.array([1.0, 0.05]), 1.0), (pts - side * 0.05, -0.45, np.array([1.0, -0.05]), 1.0)]
        middle_rings = []
        if kind == 1:          # a large one isn't flat: old ridges where plates were pushed over each other
            for q in (0.72, 0.42):
                r = mid + out * q
                lift = board * (1 + 0.6 * np.clip(fbm(r[:, 0][None, :], r[:, 1][None, :], 9.0, 2, 0.5, SEED + 211)[0], -0.3, 1))
                middle_rings.append((r, lift, np.array([0.0, 1.0]), 0.0))
        start = count
        rows = [np.concatenate([[mid[0], board * (1.05 if kind != 1 else 1.2), mid[1], 0, 1, 0, mid[0], mid[1], wide, dice, snow, 0]])[None]]
        order = middle_rings[::-1] + rings
        for r, y, nn, e in order:
            y = np.broadcast_to(np.asarray(y, float), (m,))
            rows.append(np.stack([r[:, 0], y, r[:, 1], side[:, 0] * nn[0], np.full(m, nn[1]), side[:, 1] * nn[0], np.full(m, mid[0]), np.full(m, mid[1]),
                                  np.full(m, wide), np.full(m, dice), np.full(m, snow), np.full(m, e)], 1))
        block = np.concatenate(rows)
        V.append(block)
        k = np.arange(m)
        q = (k + 1) % m
        tris = [np.stack([np.full(m, start), start + 1 + k, start + 1 + q], 1)]
        for ring in range(len(order) - 1):
            if ring == len(order) - 3:
                continue       # the rim's two rows lie in one place
            a, b = start + 1 + ring * m, start + 1 + (ring + 1) * m
            tris += [np.stack([a + k, b + k, a + q], 1), np.stack([a + q, b + k, b + q], 1)]
        F.append(np.concatenate(tris))
        count += len(block)
    return np.concatenate(V).astype(np.float32), np.concatenate(F).astype(np.int32)


# --- what the sea mirrors ------------------------------------------------------------------------------------

def mirrored(H, far, track):
    """red: how bright the sun makes it, green: how bright the sky does, both with the ground's own colour; blue: 1 rock .. 0 snow; alpha: its height."""
    size = SC["mirror_px"]
    cell = FAR_SIZE / size
    x = (np.arange(size) + 0.5) * cell - FAR_SIZE / 2
    X, Z = np.meshgrid(x, x)
    F = sample(ndi.maximum_filter(far, 1), FAR_SIZE, FAR_FINE, X, Z, 1)
    core = np.maximum(np.abs(X), np.abs(Z)) < SIZE / 2 - 20
    F = np.where(core, sample(ndi.gaussian_filter(H, cell / CELL * 0.35), SIZE, CELL, X, Z, 1), F)
    gz, gx = np.gradient(F, cell)
    l = np.sqrt(gx * gx + gz * gz + 1)
    a, e = np.radians(land.SUN[0]), np.radians(land.SUN[1])
    sun = np.array([np.sin(a) * np.cos(e), np.sin(e), -np.cos(a) * np.cos(e)])
    face = np.clip((-gx * sun[0] + sun[1] - gz * sun[2]) / l, 0, 1) * land.sunlit(F, cell, land.SUN[0], land.SUN[1], 3000.0)
    rock = smoothstep(0.4, 0.65, land.bareness(X, Z, F, cell, 10.0, 45.0, SEED + 113))
    color = 0.82 * (1 - rock) + 0.10 * rock
    sky = land.hollows(F, cell, ((25, 0.4), (110, 0.35), (350, 0.25))) * (0.5 + 0.5 / l)
    # the road over the sea hangs low enough to stand for a wall down to it
    d, c, r, u = track.fine(4.0)
    low = c[:, 1] < SEA + 60
    for lat in (-24, -12, 0, 12, 24):
        p = c[low] + r[low] * lat
        i, j = [np.round((p[:, k] + FAR_SIZE / 2) / cell - 0.5).astype(int) for k in (0, 2)]
        over = p[:, 1] > F[j, i] + 3
        F[j[over], i[over]] = p[over, 1]
        color[j[over], i[over]] = 0.10
        rock[j[over], i[over]] = 1
        face[j[over], i[over]] *= 0.3
    return np.stack([color * face, color * sky, rock, np.maximum(F, SEA)], -1).astype(np.float32)


def deck(track):
    """How high the road's and the walls' underside hangs over the sea where it's low, a metre a point (DECK_M: higher, or none): what the
    water right below it mirrors. From the track's middle line; the real meshes are within 0.3 m of it there."""
    d, c, r, u = track.fine(0.5)
    low = c[:, 1] < SEA + DECK_M + 6
    lat = np.arange(-29.0, 29.01, 0.5)
    p = (c[low][:, None] + r[low][:, None] * lat[None, :, None] - u[low][:, None] * 2.1).reshape(-1, 3)
    x0, z0 = np.floor(p[:, [0, 2]].min(0)) - 3
    w, h = (np.ceil(p[:, [0, 2]].max(0)) + 3 - (x0, z0)).astype(int)
    out = np.full((h, w), DECK_M)
    i, j = np.floor(p[:, [0, 2]] - (x0, z0)).astype(int).T
    np.minimum.at(out, (j, i), np.maximum(p[:, 1] - SEA, 0.3))
    return out, (float(x0), float(z0), int(w), int(h))


def main():
    random = np.random.RandomState(SEED + 5)
    track = land.Track()
    H, far = heights("terrain"), heights("far_land")
    n, X, Z = grid(SIZE, CELL)
    _, c, r, u = track.fine(1.0)
    top = land.ceiling(n, SIZE, CELL, c, r, u, land.HALF_W + 1.0, land.H_BOT, np.full((n, n), 0.6), 60.0)

    open_all = shelter(H, far)
    exposed = np.clip(open_all.mean(-1) / 0.75, 0, 1)
    V, N, F, outlines = ice_foot(H, top, exposed)
    place, away = places(H, outlines)

    # the road over or beside the sea: floes keep `road_m` off its middle line
    low = c[:, 1] < SEA + 45
    near_road = cKDTree(c[low][:, [0, 2]])
    keep = lambda x, z: near_road.query(np.stack([x, z], 1))[0] - IC["road_m"]
    plates = floes(away, exposed, keep, random)

    # packed ice damps the short waves among it, and the sea is kept low round the road's stretch over it
    m = int(SIZE / SHELTER_M) + 1
    pack = np.zeros((m, m))
    for pts, board, kind, wide in plates:
        if kind != 1:
            i, j = np.round((pts.mean(0) + SIZE / 2) / SHELTER_M).astype(int)
            pack[j, i] += np.pi * wide * wide * 0.7 / SHELTER_M**2
    g = np.arange(m) * SHELTER_M - SIZE / 2
    XS, ZS = np.meshgrid(g, g)
    pack = np.clip(ndi.gaussian_filter(pack, 0.8) * 1.6, 0, 1)
    calm = np.exp(-(near_road.query(np.stack([XS.ravel(), ZS.ravel()], 1))[0].reshape(m, m) / SC["calm_m"]) ** 2) * SC["calm"]
    open_all = open_all * (1 - 0.8 * pack)[..., None] * (1 - calm)[..., None]

    side = place.shape[0]
    g = np.arange(side) * STEP - SIZE / 2
    XS, ZS = np.meshgrid(g, g)
    # the coast's own waves are high by how long the way to the shore is, up to 0.8: smoothstep, so the root of it nearly
    lower = 1 - 0.5 * np.exp(-(near_road.query(np.stack([XS.ravel(), ZS.ravel()], 1))[0].reshape(side, side) / SC["calm_m"]) ** 2) * SC["calm"]
    place[..., 2:] *= np.where(np.hypot(place[..., 2], place[..., 3]) > 0.8, 0.8, 1.0)[..., None] * lower[..., None]

    os.makedirs(OUT, exist_ok=True)
    place.tofile(os.path.join(OUT, "places.f32"))
    np.clip(np.round(open_all * 255), 0, 255).astype(np.uint8).tofile(os.path.join(OUT, "open.u8"))
    mirrored(H, far, track).tofile(os.path.join(OUT, "land.f32"))
    hangs, deck_at = deck(track)
    np.round(hangs / DECK_M * 255).astype(np.uint8).tofile(os.path.join(OUT, "deck.u8"))
    # the ice foot, cut into squares so that what's out of sight isn't drawn
    pieces = []

    def write(name, verts, faces, about):
        verts.astype("<f4").tofile(os.path.join(OUT, name + ".vtx"))
        faces.astype("<i4").tofile(os.path.join(OUT, name + ".idx"))
        pieces.append(dict(about, name=name, vertices=len(verts), numbers=verts.shape[1]))

    square = IC["square_m"]
    key = np.floor((V[F[:, 0]][:, [0, 2]] + SIZE / 2) / square).astype(int)
    for a, b in sorted(set(map(tuple, key))):
        f = F[(key == (a, b)).all(1)]
        used = np.unique(f)
        back = np.zeros(len(V), int)
        back[used] = np.arange(len(used))
        write("foot_%d_%d" % (a, b), np.concatenate([V[used], N[used]], 1), back[f], {"kind": "foot"})
    groups = {}
    for p in plates:
        a, b = np.floor((p[0].mean(0) + SIZE / 2) / square).astype(int)
        groups.setdefault((a, b, "small" if p[3] < IC["small_m"] else "floes"), []).append(p)
    for (a, b, kind), some in sorted(groups.items()):
        verts, faces = floe_mesh(some, random)
        write("%s_%d_%d" % (kind, a, b), verts, faces, {"kind": kind, "count": len(some)})
    json.dump({"level": SEA, "size_m": SIZE, "step_m": STEP, "side": place.shape[0], "shelter_side": m, "mirror_px": SC["mirror_px"], "mirror_m": FAR_SIZE,
               "deck_at": deck_at, "deck_m": DECK_M,
               "pieces": pieces}, open(os.path.join(OUT, "about.json"), "w", encoding="utf-8", newline="\n"), indent=1)
    wide = np.array([p[3] * 2 for p in plates])
    print("%d floes, %.1f..%.1f m wide, %d over 15 m; %d vertices of floes, %d of ice foot" % (
        len(plates), wide.min(), wide.max(), (wide > 15).sum(), sum(p["vertices"] for p in pieces if p["kind"] != "foot"), len(V)))
    if "--preview" in sys.argv:
        picture(sys.argv[sys.argv.index("--preview") + 1], H, place, away, plates, outlines, track, open_all)


def picture(folder, H, place, away, plates, outlines, track, open_all):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.collections import PolyCollection
    e = [-SIZE / 2, SIZE / 2, SIZE / 2, -SIZE / 2]
    fig, axes = plt.subplots(1, 2, figsize=(30, 15))
    for ax, box in zip(axes, ((-1536, 1536, 1536, -1536), (-800, -100, 1550, 850))):
        ax.imshow(np.where(away > 0, 0.10 + 0.25 * np.sin(place[..., 1] * 2) ** 2 * (place[..., 1] < 31), 0.8), extent=e, cmap="gray", vmin=0, vmax=1)
        ax.add_collection(PolyCollection([p[0] for p in plates], facecolors="#9fd8ff"))
        ax.plot(track.c[:, 0], track.c[:, 2], "r-", lw=1)
        for edge, _, _ in outlines:
            ax.plot(edge[:, 0], edge[:, 1], "-", color="orange", lw=0.7)
        ax.set_xlim(box[:2])
        ax.set_ylim(box[2:])
    plt.tight_layout()
    plt.savefig(os.path.join(folder, "sea.png"), dpi=60)


if __name__ == "__main__":
    main()
