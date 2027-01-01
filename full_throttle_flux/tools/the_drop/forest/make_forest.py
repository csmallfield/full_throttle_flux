"""Step 1 of The Drop's forest and rocks: the site. Turns the land, the track and what must stay in view into fields that the rules read.

    python tools/the_drop/forest/make_forest.py [--preview DIR]

Reads   recipes/the_drop/fields/terrain.r16, textures/map_shape.png (make_land.py), track_samples.json (sample_track.gd),
        view_samples.json (tower_view.gd -- 10 save=...), .godot/the_drop_sea/foot_* (make_sea.py), forest_config.json.
Writes  recipes/the_drop_forest/fields/*.r16 + .json, in the world builder's field format, 4 m a pixel:
        room_m      how far a trunk stands from the clearance envelope, over its whole height (check_clearance.gd's box)
        view_m      how tall a thing may be there without covering the tower or the sea as the race camera sees them now
        growth      how well trees grow: 1 in the valleys, 0 at the tree line
        cover       how closed the forest is; edge_m the distance into it (above 0) or out of it
        bare        rock, as the ground is drawn
        kind_*      how much each kind is wanted (they add up to 1)
        tall        where full-grown trees should stand so that they show over the road's walls
        outcrop, boulder, scree, shore   where rocks belong
        and for the land beyond the core map (far_forest()):
        land/textures/far_forest.png            how closed the forest is there, 9 m a texel: drop_ground.gdshaderinc paints it
        .godot/the_drop_forest/far_trees.f32    x, y, z, kind, scale, snow of the trees drawn there as flat pictures
Then bake_forest.gd. Same input, same bytes. Needs numpy, scipy, numba and Pillow.
"""
import glob
import json
import os
import sys

import numpy as np
from numba import njit, prange
from PIL import Image
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.dirname(HERE))
from make_land import CFG, CELL, SEA, SIZE, Track, fbm, sample, smoothstep, summit_hill      # noqa: E402

CF = json.load(open(os.path.join(HERE, "forest_config.json"), encoding="utf-8"))
OUT = os.path.join(ROOT, "recipes", "the_drop_forest", "fields")
PX = CF["px_m"]
N = SIZE // PX
SEED = CF["seed"]
HALF_W, H_BOT, H_TOP = 31.0, -2.0, 19.0       # check_clearance.gd's box


def load_heights():
    about = json.load(open(os.path.join(ROOT, "recipes", "the_drop", "fields", "terrain.json"), encoding="utf-8"))
    n = about["size_px"]
    raw = np.fromfile(os.path.join(ROOT, "recipes", "the_drop", "fields", about["image"]), "<u2").reshape(n, n)
    low, high = about["range"]
    return low + raw / 65535.0 * (high - low), about


def bilinear(H, x, z):
    return sample(H, SIZE, CELL, x, z)


@njit(parallel=True)
def room_field(X, Z, G, C, R, U, top, plan, reach):
    """Least distance from a trunk at each place to the envelope (seen across the road), over heights 0..top; 0 inside plan."""
    out = np.full(X.shape, reach)
    for j in prange(X.shape[0]):
        for i in range(X.shape[1]):
            x, z, g = X[j, i], Z[j, i], G[j, i]
            best = reach
            for k in range(len(C)):
                dx, dz = x - C[k, 0], z - C[k, 2]
                flat = np.hypot(dx, dz)
                if flat > reach + 40:
                    continue
                if flat < plan:
                    best = 0.0
                    break
                for s in range(0, int(top) + 1, 2):
                    dy = g + s - C[k, 1]
                    a = abs(dx * R[k, 0] + dy * R[k, 1] + dz * R[k, 2]) - HALF_W
                    u = dx * U[k, 0] + dy * U[k, 1] + dz * U[k, 2]
                    b = max(u - H_TOP, H_BOT - u)
                    along = np.sqrt(max(dx * dx + dy * dy + dz * dz - (a + HALF_W) ** 2 - u * u, 0.0))
                    if along > 14.0:         # another stretch of road is nearer
                        continue
                    d = np.hypot(max(a, 0.0), max(b, 0.0))
                    if d < best:
                        best = d
            out[j, i] = best
    return out


@njit
def keep_under(top, H, cam, to, half, crown, near, skip_near, upto):
    """Lowers `top` (metres over the ground) along the ray cam -> to, over a strip as wide as the thing looked at. Stops where the ray meets
    the ground."""
    n = top.shape[0]
    dx, dy, dz = to[0] - cam[0], to[1] - cam[1], to[2] - cam[2]
    flat = np.hypot(dx, dz)
    px, pz = -dz / flat, dx / flat
    t = 24.0
    end = min(flat, upto)
    while t < end:
        x, y, z = cam[0] + dx * t / flat, cam[1] + dy * t / flat, cam[2] + dz * t / flat
        if not (skip_near and t < near):
            w = crown + half * t / flat
            m = int(np.ceil(w / 2.0))
            for k in range(-m, m + 1):
                q = k * w / max(m, 1)
                fi, fj = (x + px * q + SIZE / 2) / CELL, (z + pz * q + SIZE / 2) / CELL
                hi, hj = int(fi), int(fj)
                if 0 <= hi < H.shape[1] and 0 <= hj < H.shape[0]:
                    i, j = int(fi * CELL / PX), int(fj * CELL / PX)
                    if 0 <= i < n and 0 <= j < n:
                        free = y - H[hj, hi]
                        if free < top[j, i]:
                            top[j, i] = max(free, 0.0)
        t += 2.0


@njit
def meets_sea(H, cam, way, upto):
    """Where a ray from cam meets the sea before any land: the distance, or -1."""
    t = 40.0
    while t < upto:
        x, y, z = cam[0] + way[0] * t, cam[1] + way[1] * t, cam[2] + way[2] * t
        if y <= SEA:
            return t
        i, j = int((x + SIZE / 2) / CELL), int((z + SIZE / 2) / CELL)
        if 0 <= i < H.shape[1] and 0 <= j < H.shape[0] and y < H[j, i]:
            return -1.0
        t += 4.0
    return -1.0


def views(H):
    v = CF["views"]
    rows = json.load(open(os.path.join(os.path.dirname(HERE), "view_samples.json"), encoding="utf-8"))["rows"]
    top = np.full((N, N), 60.0)
    tower = np.array([CFG["tower"]["x"], CFG["tower"]["y"], CFG["tower"]["z"]], float)
    rng = np.random.default_rng(SEED)
    # stretches of the lap where groups close to the road may pass in front
    d = np.array([r[0] for r in rows])
    wave = np.interp(d, np.arange(0, 7200, 55), rng.random(131))
    passes = wave < np.quantile(wave, v["near_share"])
    for r, may in zip(rows, passes):
        cam = np.array(r[1:4], float)
        # the lowest height may hide behind trees. Where the tower is clear from 72 m up, that is the one at 40 m, which lies inside its hill and isn't listed
        for h in sorted(r[10])[0 if r[10] and min(r[10]) == 72 else v["skip"]:]:
            keep_under(top, H, cam, tower + [0, h, 0], v["half_m"], v["crown_m"], v["near_m"], may, 1e9)
    tall = np.tan(np.radians(82.5 / 2))
    sea = 0
    for r, may in zip(rows, passes):
        if not v["sea_from"] <= r[0] <= v["sea_to"]:
            continue
        cam, f, u = (np.array(r[k:k + 3], float) for k in (1, 4, 7))
        right = np.cross(f, u)
        right /= np.linalg.norm(right)
        up = np.cross(right, f)
        for sx in np.linspace(*v["sea_x"], 40):
            for sy in np.linspace(-0.9, 0.95, 38):
                way = f + right * sx * tall * 16 / 9 + up * sy * tall
                way /= np.linalg.norm(way)
                t = meets_sea(H, cam, way, 9000.0)
                if t > 0:
                    sea += 1
                    keep_under(top, H, cam, cam + way * t, 0.0, v["crown_m"], v["near_m"], may, 1500.0)
    print("views: %d rays to the sea; %.1f ha keep under 30 m, %.1f ha under 10 m" % (sea, (top < 30).sum() * PX * PX / 1e4, (top < 10).sum() * PX * PX / 1e4))
    return top


def save(name, F, about, low=None, high=None):
    unit = F if low is None else (F - low) / (high - low)
    np.round(np.clip(unit, 0, 1) * 65535).astype("<u2").tofile(os.path.join(OUT, name + ".r16"))
    head = {"generator": {"backend": "image", "source": "tools/the_drop/forest/make_forest.py: " + about}, "size_px": N, "m_per_px": PX,
            "origin_m": [-SIZE / 2] * 2, "units": "0-1" if low is None else "m"}
    if low is not None:
        head["range"] = [low, high]
    head.update({"edge": "clamp", "filter": "bilinear", "image": name + ".r16"})
    json.dump(head, open(os.path.join(OUT, name + ".json"), "w", encoding="utf-8", newline="\n"), indent=1)


def far_forest(site):
    """The forest beyond the core map, by the same sums as on it, on the far sheet's 12 m grid."""
    fc = CF["far"]
    about = json.load(open(os.path.join(ROOT, "recipes", "the_drop", "fields", "far_land.json"), encoding="utf-8"))
    n, cell = about["size_px"], about["m_per_px"]
    low, high = about["range"]
    F = low + np.fromfile(os.path.join(ROOT, "recipes", "the_drop", "fields", about["image"]), "<u2").reshape(n, n) / 65535.0 * (high - low)
    size = CFG["far_size_m"]
    px = CFG["far_map_px"]
    m = size / px
    x = (np.arange(px) + 0.5) * m - size / 2
    X, Z = np.meshgrid(x, x)

    def at(f, xx, zz):
        return sample(f, size, cell, xx, zz)
    G = at(F, X, Z)
    gz, gx = np.gradient(ndi.gaussian_filter(F, 26 / cell), cell)
    gx, gz = at(gx, X, Z), at(gz, X, Z)
    fz, fx = np.gradient(F, cell)
    steep = at(np.degrees(np.arctan(np.hypot(fx, fz))), X, Z)
    form = at(F - ndi.gaussian_filter(F, 60 / cell), X, Z)
    wide = at(ndi.gaussian_filter(F, 10 / cell) - ndi.gaussian_filter(F, 380 / cell), X, Z)
    a = np.radians(CFG["drifts"]["wind_degrees"])
    facing = (gx * np.sin(a) - gz * np.cos(a)) / np.maximum(np.hypot(gx, gz), 0.12)
    north = gz / np.maximum(np.hypot(gx, gz), 0.2)
    exposure = np.clip(np.tanh(wide / 55) * 0.62 + np.tanh(form / 14) * 0.22 + facing * 0.24, -1, 1)
    growth = 1 - smoothstep(fc["full_m"], fc["none_m"], G + exposure * fc["exposed_m"])
    shape = np.asarray(Image.open(os.path.join(ROOT, "scenes", "tracks", "the_drop", "land", "textures", "far_shape.png"))).astype(np.float32) / 255
    bare = smoothstep(0.42, 0.6, shape[..., 3])
    s = CF["stands"]
    unit = [fbm(X + 900, Z - 300, w, 3, 0.5, SEED + 7 * i) / site["std"][i] for i, w in enumerate(s["wave_m"])]
    want = unit[0] * 0.52 + unit[1] * 0.42 + unit[2] * 0.2 + unit[3] * 0.38 - exposure * 2.0 * s["sheltered"] + north * s["north"] * 2 - (1 - growth) * 1.5
    flat = smoothstep(7, 2, np.degrees(np.arctan(np.hypot(gx, gz))))
    want -= flat * fc["bog"]
    cover = smoothstep(site["level"] - 0.32, site["level"] + 0.32, want + fc["more"])
    mead = fbm(X - 1500, Z + 420, s["meadow_m"], 4, 0.55, SEED + 57)
    cover *= 1 - smoothstep(site["cut"] - 0.05 * site["mead"], site["cut"] + 0.3 * site["mead"], mead)
    cover *= smoothstep(0.02, 0.45, growth) * smoothstep(42, 31, steep) * (1 - smoothstep(0.25, 0.6, bare)) * smoothstep(*CF["growth"]["salt_m"], G - SEA)
    Image.fromarray(np.round(np.clip(cover, 0, 1) * 255).astype(np.uint8), "L").save(os.path.join(ROOT, "scenes", "tracks", "the_drop", "land", "textures", "far_forest.png"), optimize=True)

    # single trees round the core map: one to a square of the grid at most, off its middle
    ring = fc["ring_m"]
    step = fc["spacing_m"]
    q = np.arange(-ring, ring, step)
    PXX, PZZ = [v.ravel() for v in np.meshgrid(q, q)]
    rng = np.random.default_rng(SEED + 5)
    PXX = PXX + rng.random(PXX.size) * step
    PZZ = PZZ + rng.random(PZZ.size) * step
    far_out = np.maximum(np.abs(PXX), np.abs(PZZ))
    luck = rng.random((5, PXX.size))
    i = np.clip(((PXX + size / 2) / m).astype(int), 0, px - 1)
    j = np.clip(((PZZ + size / 2) / m).astype(int), 0, px - 1)
    cov, gro = cover[j, i], growth[j, i]
    keep = (far_out > SIZE / 2 - 1) & (np.hypot(PXX, PZZ) < ring) & (luck[0] < cov * smoothstep(ring, ring - fc["fade_m"], np.hypot(PXX, PZZ)))
    PXX, PZZ, cov, gro, luck = PXX[keep], PZZ[keep], cov[keep], gro[keep], luck[:, keep]
    kinds = fbm(PXX[None] - 400.0, PZZ[None] + 650.0, CF["kinds"]["wave_m"], 3, 0.5, SEED + 131)
    kinds = kinds[0] / kinds.std() + (luck[1] - 0.5) * 1.2
    kind = np.where(kinds > 0.35, 0, np.where(kinds > -0.9, 1, np.where(luck[4] < 0.6, 2, 3)))          # Norway, Engelmann, lodgepole, black
    scale = (0.66 + 0.5 * luck[2]) * (0.42 + 0.58 * smoothstep(0.12, 0.8, gro))
    y = at(F, PXX, PZZ) - 1.0
    snow = -0.11 + 0.25 * smoothstep(20, 340, y) + 0.12 * (1 - gro) + (luck[3] - 0.5) * 0.22
    out = os.path.join(ROOT, ".godot", "the_drop_forest")
    os.makedirs(out, exist_ok=True)
    np.stack([PXX, y, PZZ, kind, scale, snow], 1).astype("<f4").tofile(os.path.join(out, "far_trees.f32"))
    land = G > SEA
    print("far land: %.0f of %.0f ha forest, %d trees out to %d m" % (cover.sum() * m * m / 1e4, land.sum() * m * m / 1e4, len(PXX), ring))


def ice_foot():
    """Points of the ice foot, to find where there is none."""
    pts = [np.fromfile(f, "<f4").reshape(-1, 6)[:, [0, 2]] for f in sorted(glob.glob(os.path.join(ROOT, ".godot", "the_drop_sea", "foot_*.vtx")))]
    if not pts:
        sys.exit("no ice foot in .godot/the_drop_sea: run tools/the_drop/make_sea.py first")
    return np.concatenate(pts)


def main():
    os.makedirs(OUT, exist_ok=True)
    H, about = load_heights()
    about["generator"]["source"] = "tools/the_drop/make_land.py"
    about["about"] = "The Drop's ground: recipes/the_drop's own file, so the forest always stands on it."
    about.pop("about")
    about["image"] = "../../the_drop/fields/" + about["image"]
    json.dump(about, open(os.path.join(OUT, "terrain.json"), "w", encoding="utf-8", newline="\n"), indent=1)
    x = (np.arange(N) + 0.5) * PX - SIZE / 2
    X, Z = np.meshgrid(x, x)
    G = bilinear(H, X, Z)

    def down(F):         # a 2 m field to our pixels
        return bilinear(F, X, Z)

    shape = Image.open(os.path.join(ROOT, "scenes", "tracks", "the_drop", "land", "textures", "map_shape.png"))
    alpha = np.asarray(shape)[..., 3].astype(np.float32) / 255
    opened = np.asarray(shape)[..., 2].astype(np.float32) / 255
    k = PX
    bare_max = ndi.maximum_filter(alpha, 3)[k // 2::k, k // 2::k]
    bare = smoothstep(0.42, 0.58, alpha).reshape(N, k, N, k).mean((1, 3))

    track = Track()
    d, C, R, U = track.fine(3.0)
    room = room_field(X, Z, G, C, R, U, CF["room"]["top_m"], CF["room"]["plan_m"], 60.0)
    from scipy.spatial import cKDTree
    near, which = cKDTree(C[:, [0, 2]]).query(np.stack([X.ravel(), Z.ravel()], 1))
    near, lap = near.reshape(N, N), d[which].reshape(N, N)
    view = views(H)

    # --- the site ---
    def slope(blur):
        gz, gx = np.gradient(ndi.gaussian_filter(H, blur / CELL), CELL)
        return down(np.degrees(np.arctan(np.hypot(gx, gz)))), down(gx), down(gz)
    steep, _, _ = slope(4)
    side, gx, gz = slope(26)
    form = down(ndi.gaussian_filter(H, 3) - ndi.gaussian_filter(H, 60 / CELL))            # within a hillside
    wide = down(ndi.gaussian_filter(H, 10) - ndi.gaussian_filter(H, 190 / CELL))          # valleys and ridges
    a = np.radians(CFG["drifts"]["wind_degrees"])
    wind = np.array([np.sin(a), -np.cos(a)])
    facing = -(gx * wind[0] + gz * wind[1]) * -1.0 / np.maximum(np.hypot(gx, gz), 0.12)     # 1: rises along the wind, so it takes the wind full on
    north = gz / np.maximum(np.hypot(gx, gz), 0.2)                                          # 1: falls to the north
    exposure = np.clip(np.tanh(wide / 55) * 0.62 + np.tanh(form / 14) * 0.22 + facing * 0.24, -1, 1)
    g = CF["growth"]
    growth = 1 - smoothstep(g["full_m"], g["none_m"], G + exposure * g["exposed_m"])
    salt = smoothstep(g["salt_m"][0], g["salt_m"][1], G - SEA)
    ground = smoothstep(*g["steep"][::-1], steep) * (1 - smoothstep(0.25, 0.6, bare))

    s = CF["stands"]
    n = [fbm(X + 900, Z - 300, w, 3, 0.5, SEED + 7 * i) for i, w in enumerate(s["wave_m"])]
    unit = [v / v.std() for v in n]
    # gullies on steep ground carry avalanches and sluffs: few trees
    gully = down(ndi.gaussian_filter(H, 6) - ndi.gaussian_filter(H, 16))
    chute = smoothstep(-0.6, -2.6, gully) * smoothstep(24, 33, side)
    want = unit[0] * 0.52 + unit[1] * 0.42 + unit[2] * 0.2 + unit[3] * 0.38 - exposure * 2.0 * s["sheltered"] + north * s["north"] * 2 - chute * 4 * s["chutes"] - (1 - growth) * 1.5
    good = (growth > 0.3) & (ground > 0.6) & (salt > 0.5)
    level = np.quantile(want[good], 1 - s["share"])
    cover = smoothstep(level - 0.32, level + 0.32, want)
    # clearings with ragged rims
    mead = fbm(X - 1500, Z + 420, s["meadow_m"], 4, 0.55, SEED + 57)
    cut = np.quantile(mead, 1 - s["meadows"])
    cover *= 1 - smoothstep(cut - 0.05 * mead.std(), cut + 0.3 * mead.std(), mead)

    # tall trees beside the road, in groups with gaps
    t = CF["track"]
    lat = (X - C[which, 0].reshape(N, N)) * R[which, 0].reshape(N, N) + (Z - C[which, 2].reshape(N, N)) * R[which, 2].reshape(N, N)
    along = np.where(lat > 0, lap + 20000, lap)
    groups = fbm(along, near * 1.7, t["gap_wave_m"], 3, 0.55, SEED + 91)
    band = smoothstep(t["near_m"][0] - 2, t["near_m"][0] + 2, near) * (1 - smoothstep(t["near_m"][1] - 22, t["near_m"][1] + 14, near))
    more = np.ones(N * N).reshape(N, N)
    for a0, a1, m in t["more"]:
        more = np.where((lap >= a0) & (lap <= a1), m, more)
    lift = groups / groups.std()
    level_t = np.quantile(lift[(band > 0.5) & good], np.clip(1 - t["share"] * more, 0.02, 0.98).ravel()).reshape(N, N) if band.any() else 0
    beside = smoothstep(-0.25, 0.25, lift - level_t) * band
    cover = np.maximum(cover, beside)
    # the tallest trees where the ground lies well below the road: sheltered hollows, and only a full-grown tree shows over the wall there
    under = G - C[which, 1].reshape(N, N)
    tall = beside * smoothstep(t["tall_m"][1] + 14, t["tall_m"][1], near) * smoothstep(-t["tall_drop_m"], -t["tall_drop_m"] + 8, under) * smoothstep(0.28, 0.5, growth) * ground * salt
    cover *= smoothstep(0.02, 0.45, growth) * ground * salt
    # no trees among the tower's buildings; rocks stay clear of its walls and of the yard in front of it
    tw = CFG["tower"]
    tx, ty = summit_hill.model_axes(tw, X, Z)
    cover *= smoothstep(1.1, 1.4, summit_hill.rim(tx, ty))
    clear = np.maximum(smoothstep(12, 8, summit_hill.away_from_walls(tw, X, Z)[0]), (np.abs(tx - 24) < 75) & (ty < -60) & (ty > -125))
    room = np.where(clear > 0, 0.0, room)
    inside = cover > 0.45
    edge = np.where(inside, ndi.distance_transform_edt(inside), -ndi.distance_transform_edt(~inside)) * PX
    edge = ndi.gaussian_filter(np.clip(edge, -64, 64), 0.7)

    # --- which kind ---
    kc = CF["kinds"]
    kn = [fbm(X - 400 * i, Z + 650 * i, kc["wave_m"], 3, 0.5, SEED + 131 + 13 * i) for i in range(4)]
    kn = [v / v.std() for v in kn]
    low = smoothstep(210, 20, G)
    flat = smoothstep(17, 7, side)
    wet = np.clip(smoothstep(2, -9, form) * flat + smoothstep(22, 8, G - SEA) * 0.8, 0, 1)
    dry = np.clip(smoothstep(-0.15, 0.45, exposure) * 0.7 + smoothstep(0.2, -0.7, north) * 0.5, 0, 1)
    score = np.stack([
        0.10 + 0.55 * low - 1.1 * (1 - growth) - 0.25 * dry + 0.40 * kn[0],          # Norway: deep, sheltered, low
        0.42 + 0.10 * (1 - low) - 0.3 * wet + 0.40 * kn[1],                          # Engelmann: most of the slopes
        -0.62 + 1.0 * dry - 0.7 * wet - 0.6 * (1 - growth) + 0.42 * kn[2],           # lodgepole: dry, sunny, wind-swept
        -0.55 + 1.0 * wet + 0.95 * (1 - growth) + 0.40 * kn[3]])                     # black: wet flats, the shore, the tree line
    score += np.array(kc["more"])[:, None, None]
    share = np.exp(score * kc["sharp"])
    share /= share.sum(0)

    # --- rocks ---
    cliff = ndi.gaussian_filter(np.maximum(bare, smoothstep(0.5, 0.9, bare_max) * 0.5), 1.0)
    # below a cliff: rock within reach uphill
    gl = np.maximum(np.hypot(gx, gz), 0.05)
    fall = np.zeros_like(G)
    jj, ii = np.mgrid[0:N, 0:N].astype(float)
    for m in range(1, 15):
        r = m * 4.0 / PX
        fall = np.maximum(fall, ndi.map_coordinates(bare, [jj + gz / gl * r, ii + gx / gl * r], order=1, mode="nearest") * (1 - m / 16))
    snowy = 1 - smoothstep(0.35, 0.65, bare)
    scree = smoothstep(0.35, 0.75, fall) * snowy * smoothstep(12, 22, steep) * (1 - smoothstep(38, 44, steep))
    boulder = np.clip(smoothstep(0.12, 0.5, fall) * snowy + 0.22 * smoothstep(0.9, 1.7, unit[1] * 0.5 - unit[2]), 0, 1)
    # thin lines of rock on ground that is gentle as a whole, and the plain faces cut beside the road
    lines = smoothstep(0.45, 0.6, bare_max) * smoothstep(40, 32, side)
    lines = ndi.maximum_filter(lines, 3)
    face = smoothstep(0.6, 0.9, bare) * smoothstep(110, 60, near) * smoothstep(33, 40, steep)
    rim = smoothstep(0.15, 0.4, cliff) * (1 - smoothstep(0.75, 0.95, cliff))
    outcrop = np.clip(0.9 * lines + 0.55 * rim * smoothstep(-0.2, 0.8, unit[1]) + 0.8 * face, 0, 1)
    # the tower's hill has crags of its own (make_land.py). The large pieces' snow skirts stood out of its round ground like plinths
    outcrop *= smoothstep(1.6, 1.9, summit_hill.rim(tx, ty))
    over = G - SEA
    foot = cKDTree(ice_foot())
    away = foot.query(np.stack([X.ravel(), Z.ravel()], 1))[0].reshape(N, N)
    shore = smoothstep(5, 9, away) * (np.abs(over) < 2.2) * smoothstep(38, 46, near)
    shore = ndi.maximum_filter(shore, 3) * (over > -2.6) * (over < 3.2)
    dryland = smoothstep(0.8, 2.0, over)

    far_forest({"std": [v.std() for v in n], "level": level, "cut": cut, "mead": mead.std()})
    save("room_m", room, "metres to the clearance envelope", 0.0, 60.0)
    save("view_m", view, "how tall a thing may be under the protected views", 0.0, 60.0)
    save("growth", growth * smoothstep(0, 1, 0.35 + 0.65 * salt), "how well trees grow")
    save("cover", cover, "how closed the forest is")
    save("edge_m", edge, "metres into the forest from its edge", -64.0, 64.0)
    save("tall", tall, "full-grown trees beside the road")
    save("bare", bare, "rock, as drawn")
    for name, f in zip(["norway", "engelmann", "lodgepole", "black"], share):
        save("kind_" + name, f, "how much of this kind")
    save("outcrop", outcrop * dryland, "outcrops")
    save("boulder", boulder * dryland, "boulders")
    save("scree", scree * dryland, "scree")
    save("shore", shore, "boulders where the ice foot is missing")

    land = over > 0
    ha = PX * PX / 1e4
    print("land %.0f ha, closed forest %.0f ha, trees may stand on %.0f ha" % (land.sum() * ha, (cover > 0.5).sum() * ha, (cover > 0.05).sum() * ha))
    print("kinds, by forest area:", dict(zip(["norway", "engelmann", "lodgepole", "black"], np.round([(f * cover).sum() / cover.sum() for f in share], 2))))
    if "--preview" in sys.argv:
        out = sys.argv[sys.argv.index("--preview") + 1]
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        shade = np.clip(0.75 + 0.5 * (-gx + -gz) / 1.4, 0, 1)
        fig, ax = plt.subplots(3, 4, figsize=(30, 23))
        for q, (name, f, cm) in zip(ax.ravel(), [("growth", growth, "viridis"), ("cover", cover, "Greens"), ("exposure", exposure, "coolwarm"), ("view_m", view, "magma"),
                                                ("room", room, "magma"), ("kind", np.argmax(share, 0) + 0.0, "tab10"), ("outcrop", outcrop, "Reds"), ("scree", scree, "Reds"),
                                                ("boulder", boulder, "Reds"), ("shore", shore, "Reds"), ("steep", steep, "viridis"), ("bare", bare, "gray")]):
            q.imshow(np.where(land, f, np.nan), cmap=cm, extent=[-SIZE / 2, SIZE / 2, SIZE / 2, -SIZE / 2])
            q.imshow(shade, cmap="gray", alpha=0.25, extent=[-SIZE / 2, SIZE / 2, SIZE / 2, -SIZE / 2])
            q.plot(C[:, 0], C[:, 2], "r", lw=0.7)
            q.set_title(name)
        fig.tight_layout()
        fig.savefig(os.path.join(out, "forest_site.png"), dpi=60)


if __name__ == "__main__":
    main()
