"""The Drop's conifers: a Plant Factory tree of 45,000 to 250,000 triangles made into one a race can stand thousands of.

    python tools/the_drop/trees/make_trees.py <npz folder> <exports folder> <work folder> [name ...]

A conifer is its boughs: where each leaves the trunk, how long it is, how it droops, and the gaps between the layers.
So nothing is regrouped or invented. Every bough of the original keeps its own place, length, width, droop and curve,
and is drawn with pictures of real boughs of the same tree, taken from above, from the side and from the end:

    top   a tent along the bough (snow on its upper face only: from below it is dark)
    side  an upright strip along the bough (snow along its upper edge)
    end   a small upright card across it, for boughs that point at the eye

About a dozen boughs of each tree are pictured (chosen by size and shape) and serve all the others of their kind.
The leader is three crossed upright pictures of the real top, so it ends in a point. The trunk is a tube along the real one.

Snow is not painted in. Each texel holds the snow amount at which it turns white, worked out from the real bough: how
deep it lies under the needles above it, plus unevenness. Each vertex holds how open to the sky it is. The shader compares
them with the wanted amount, so one number takes a tree from bare to loaded, at every distance, impostor included.

The impostor is made here too, from the first mesh, with the same rasterizer: 16 directions round the tree, 3 heights.
One of its texels covers white tops and dark undersides at once. The middle of their thresholds would say nothing about
either (the crown turned one soft grey), so it holds how much of the texel is white at four snow amounts instead: that can be
averaged, by mipmaps too. It also holds how far each texel stands out towards the eye, so it is shaded where the bough really is.

Writes <work>/<name>.json, .bin and <name>_{color,data,far_color,far_data,far_snow}.png for build_trees.gd. Same input, same output.
color: sRGB and coverage. data: normal x, normal y (in the picture's frame), snow threshold, occlusion.
far_data: the same but depth (0.5 the trunk's line, 0 and 1 the crown's half width behind and before it) for the threshold.
far_snow: the white share at each of FAR_SNOW.
"""
import sys, os, re, glob, json, tempfile
os.environ.setdefault("NUMBA_CACHE_DIR", os.path.join(tempfile.gettempdir(), "td_trees_numba"))      # not beside this file: it holds paths
import numpy as np
from numba import njit
from PIL import Image
from scipy import ndimage
from scipy.cluster.vq import kmeans2
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree

SPRUCE = dict(trunk=r"bark \d$", wood=r"(bark \d|branch|brch|brch dead)$", needle=r" fol ", dead=r"dead")
PINE = dict(trunk=r"trunk$", wood=r"(trunk|branch|twig|dead br ?\d+)$", needle=r" n\d$", dead=r"dead")
# src: the export. scale: on the original's size. kinds: live boughs pictured, dead ones. top_m: how much of the top the
# leader pictures take over (original metres). tint: on the needles' colour (sRGB): cold, dark winter green. dead_keep: share of the bare low twigs kept.
# far_less: how much less snow the flat picture is given, so it is as white as the last mesh, whose mipmaps hide some (match_far.py).
# twigs: for a small tree, seen close to: its two nearer meshes are made of side twigs about this long (original metres)
# instead of whole boughs, `twig_kinds` of them pictured; its boughs, only used far off, get `bough_px` of their texels a metre.
TREES = {
    "td_forest_SpruceEngelmann": dict(SPRUCE, src="engelmann", scale=1.2, kinds=(12, 3), top_m=1.5, tint=(0.60, 0.73, 0.72), dead_keep=1.0, far_less=0.24),
    "td_forest_SpruceNorway": dict(SPRUCE, src="norway", scale=1.25, kinds=(12, 3), top_m=1.5, tint=(0.68, 0.77, 0.95), dead_keep=1.0, far_less=0.225),
    "td_forest_SpruceBlack": dict(SPRUCE, src="black", scale=1.1, kinds=(12, 3), top_m=1.0, tint=(0.66, 0.77, 0.77), dead_keep=0.8, far_less=0.175),
    "td_forest_SpruceArctic": dict(SPRUCE, src="arctic", scale=1.45, kinds=(9, 2), top_m=0.45, tint=(0.66, 0.77, 0.77), dead_keep=1.0, far_less=0.17, twigs=0.197, twig_kinds=14, bough_px=0.30),
    "td_forest_PineLodgepole": dict(PINE, src="lodgepole", scale=1.35, kinds=(13, 3), top_m=0.8, tint=(0.70, 0.77, 0.94), dead_keep=0.7, far_less=0.09),
}
ATLAS = 1024
SS = 4                 # samples a texel, each way
GAP = 4                # texels between pictures
FAR_YAWS, FAR_PX = 16, 1024
FAR_TILTS = (0.0, 25.0, 55.0)      # degrees above the horizon: keep in step with td_forest_far.gdshader
FAR_SNOW = (0.2, 0.45, 0.7, 0.95)  # the snow amounts whose white share the flat pictures hold: as there
FAR_RELIEF = (4.2, 2.1)            # how much stronger the boughs stand out in the flat pictures: light and shade, snow
STRIP = 64             # width of the bark strip
UP = np.array([0.0, 0.0, 1.0])


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


# --- pictures -----------------------------------------------------------------------------------------------------

@njit(cache=True)
def raster(xy, depth, uv, tex, normal, extra, texels, at, size, w, h):
    """Orthographic, nearest wins, cut where the texture is under half covered. depth: larger is nearer.
    Returns colour (3), hit, normal (3), extra (k) for each sample."""
    k = extra.shape[2]
    out = np.zeros((h, w, 7 + k), np.float32)
    zb = np.full((h, w), -1e9, np.float32)
    for t in range(xy.shape[0]):
        ax, ay, bx, by, cx, cy = xy[t, 0, 0], xy[t, 0, 1], xy[t, 1, 0], xy[t, 1, 1], xy[t, 2, 0], xy[t, 2, 1]
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if abs(area) < 1e-9:
            continue
        x0 = max(int(np.floor(min(ax, bx, cx))), 0); x1 = min(int(np.ceil(max(ax, bx, cx))), w - 1)
        y0 = max(int(np.floor(min(ay, by, cy))), 0); y1 = min(int(np.ceil(max(ay, by, cy))), h - 1)
        m = tex[t]
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                px, py = x + 0.5, y + 0.5
                b = ((px - ax) * (cy - ay) - (py - ay) * (cx - ax)) / area
                c = ((bx - ax) * (py - ay) - (by - ay) * (px - ax)) / area
                a = 1.0 - b - c
                if a < 0 or b < 0 or c < 0:
                    continue
                z = a * depth[t, 0] + b * depth[t, 1] + c * depth[t, 2]
                if z <= zb[y, x]:
                    continue
                u = a * uv[t, 0, 0] + b * uv[t, 1, 0] + c * uv[t, 2, 0]
                v = a * uv[t, 0, 1] + b * uv[t, 1, 1] + c * uv[t, 2, 1]
                sw, sh = size[m, 0], size[m, 1]
                iu = min(int((u - np.floor(u)) * sw), sw - 1); iv = min(int((v - np.floor(v)) * sh), sh - 1)
                p = at[m] + iv * sw + iu
                if texels[p, 3] < 128:
                    continue
                zb[y, x] = z
                for i in range(3):
                    out[y, x, i] = texels[p, i]
                    out[y, x, 4 + i] = a * normal[t, 0, i] + b * normal[t, 1, i] + c * normal[t, 2, i]
                out[y, x, 3] = 1.0
                for i in range(k):
                    out[y, x, 7 + i] = a * extra[t, 0, i] + b * extra[t, 1, i] + c * extra[t, 2, i]
    return out


def linear(c):
    c = np.asarray(c, np.float32)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def noise(p, size, seed=0):
    """Smooth value noise, 0..1, at points p (any shape, 3)."""
    q = p / size + 100.0
    i = np.floor(q).astype(np.int64); f = q - i; f = f * f * (3 - 2 * f)
    total = 0.0
    for c in range(8):
        o = np.array([c & 1, c >> 1 & 1, c >> 2 & 1])
        j = i + o
        h = np.sin(j[..., 0] * 127.1 + j[..., 1] * 311.7 + j[..., 2] * 74.7 + seed * 19.3) * 43758.5453
        w = np.prod(np.where(o, f, 1 - f), axis=-1)
        total = total + (h - np.floor(h)) * w
    return total


def shrink(a, by):
    h, w = a.shape[0] // by, a.shape[1] // by
    return a[:h * by, :w * by].reshape(h, by, w, by, -1).mean((1, 3))


def settle(cover, share=1.0):
    """Coverage rescaled so the part over one half is as large as the real cover: fine needles would otherwise fall
    under the cut and thin the tree out."""
    want = cover.mean() * share
    if want <= 0.0005:
        return cover
    v = np.sort(cover.ravel())[::-1]
    cut = max(v[min(int(want * v.size), v.size - 1)], 0.02)
    return np.clip(cover * 0.5 / cut, 0, 1)


def spread(img, known):
    """Colours carried out into the empty texels round a picture, so mipmaps don't mix in the background."""
    ix = ndimage.distance_transform_edt(~known, return_distances=False, return_indices=True)
    return img[ix[0], ix[1]]


# --- the plant ----------------------------------------------------------------------------------------------------

class Plant:
    def __init__(self, npz, exports, p):
        d = np.load(os.path.join(npz, p["src"] + ".npz"))
        self.names = [str(x) for x in d["names"]]
        self.co = d["co"].astype(np.float64); self.tri = d["tri"]; self.mat = d["mat"]
        self.uv = d["uv"].astype(np.float64); self.normal = d["normal"].astype(np.float64)
        maps = sorted(glob.glob(os.path.join(exports, p["src"], "Maps", "*.png")))
        texels, at, size, n = [], [], [], 0
        for name in self.names:
            tok = "_" + name.replace(" ", "_") + "_"
            mine = [m for m in maps if re.search(re.escape(tok) + r"[A-Z]", os.path.basename(m))]
            color = [m for m in mine if m.endswith("_Color.png")]
            im = Image.open(color[0]).convert("RGB") if color else Image.new("RGB", (4, 4), (90, 75, 60))
            holes = [m for m in mine if m.endswith(("_Transparency.png", "_Opacity.png"))]
            if not holes and re.search(p["needle"], name):     # the other needle colours share the first one's cut-out
                holes = [m for m in maps if m.endswith("_Opacity.png")]
            a = np.full((im.size[1], im.size[0]), 255, np.uint8)
            if holes:
                a = 255 - np.asarray(Image.open(holes[0]).convert("L").resize(im.size))      # stored inverted: black is needle
            rgb = np.asarray(im, np.float32) / 255
            if re.search(p["needle"], name):
                rgb = rgb * p["tint"]
            texels.append(np.dstack([(rgb * 255).astype(np.uint8), a]).reshape(-1, 4)); at.append(n); size.append(im.size); n += len(texels[-1])
            if re.search(p["trunk"], name):
                self.bark = rgb
        self.texels = np.concatenate(texels); self.at = np.array(at); self.size = np.array(size)
        self.uv[..., 1] = 1 - self.uv[..., 1]
        is_ = lambda what: np.isin(self.mat, [i for i, x in enumerate(self.names) if re.search(p[what], x)])
        self.is_wood = is_("wood"); self.is_needle = is_("needle"); self.is_dead = is_("dead")
        self.area = np.linalg.norm(np.cross(self.co[self.tri[:, 1]] - self.co[self.tri[:, 0]], self.co[self.tri[:, 2]] - self.co[self.tri[:, 0]]), axis=1) / 2
        self.middle = self.co[self.tri].mean(1)
        self.boughs()

    def boughs(self):
        """self.bough: for each triangle the bough it belongs to, -1 the trunk (and what grows straight from it)."""
        wt = np.flatnonzero(self.is_wood)
        _, weld = np.unique(np.round(self.co, 4), axis=0, return_inverse=True)
        t = weld.ravel()[self.tri[wt]]; n = t.max() + 1
        e = np.concatenate([t[:, :2], t[:, 1:]])
        _, lab = connected_components(coo_matrix((np.ones(len(e), np.int8), (e[:, 0], e[:, 1])), shape=(n, n)), directed=False)
        _, piece = np.unique(lab[t[:, 0]], return_inverse=True); piece = piece.ravel()
        m = piece.max() + 1
        area = np.bincount(piece, self.area[wt], m)
        trunk = int(np.argmax(area))
        order = np.argsort(piece, kind="stable"); cut = np.searchsorted(piece[order], np.arange(m + 1))
        verts = [np.unique(self.tri[wt[order[cut[i]:cut[i + 1]]]]) for i in range(m)]
        # the trunk's middle line
        tv = self.co[verts[trunk]]
        self.height = self.co[:, 2].max()
        z = np.linspace(tv[:, 2].min(), tv[:, 2].max(), 60)
        mid = []
        for a in z:
            near = tv[np.abs(tv[:, 2] - a) < (z[1] - z[0]) * 1.5]
            mid.append([*((near[:, :2].max(0) + near[:, :2].min(0)) / 2), np.ptp(near[:, :2], axis=0).mean() / 2] if len(near) > 4 else [np.nan] * 3)
        mid = np.array(mid); ok = ~np.isnan(mid[:, 0])
        self.line_z = z[ok]; self.line = ndimage.gaussian_filter1d(mid[ok], 1.0, axis=0)
        # each limb grows from the bigger one nearest to it
        rank = np.argsort(-area, kind="stable")
        parent = np.full(m, -1); grown, owns, batch, tree = [verts[trunk]], [np.full(len(verts[trunk]), trunk)], [], None
        for k, i in enumerate(rank):
            if i == trunk:
                continue
            if tree is None or len(batch) >= max(8, k // 6):
                grown += [verts[j] for j in batch]; owns += [np.full(len(verts[j]), j) for j in batch]; batch = []
                owner = np.concatenate(owns); tree = cKDTree(self.co[np.concatenate(grown)])
            v = self.co[verts[i]]; a = self.axis(v[:, 2])
            if (np.linalg.norm(v[:, :2] - a[:, :2], axis=1) - a[:, 2]).min() < 0.03:      # the trunk's own mesh is coarse: measured to its surface
                parent[i] = trunk
            else:
                dist, near = tree.query(v)
                parent[i] = owner[near[np.argmin(dist)]]
            batch.append(i)
        top = np.full(m, -1)
        for i in rank:
            if i != trunk:
                top[i] = i if parent[i] == trunk or top[parent[i]] < 0 else top[parent[i]]
        # needles: whole twigs at a time, each to what it touches, so no bough carries a scrap of its neighbour
        rest = np.flatnonzero(~self.is_wood)
        t = weld.ravel()[self.tri[rest]]; n = weld.max() + 1
        e = np.concatenate([t[:, :2], t[:, 1:]])
        _, lab = connected_components(coo_matrix((np.ones(len(e), np.int8), (e[:, 0], e[:, 1])), shape=(n, n)), directed=False)
        _, twig = np.unique(lab[t[:, 0]], return_inverse=True); twig = twig.ravel()
        def samples(tris):
            c = self.co[self.tri[tris]]
            return np.concatenate([c[:, 0], c[:, 1], c[:, 2], (c[:, 0] + c[:, 1]) / 2, (c[:, 1] + c[:, 2]) / 2, (c[:, 2] + c[:, 0]) / 2, c.mean(1)])
        self.bough = np.full(len(self.tri), -1); self.bough[wt] = top[piece]
        have = [samples(wt)]; have_of = [np.tile(top[piece], 7)]; left = np.ones(len(rest), bool)
        for reach in (0.015, 0.02, 0.03, 0.05, 9.0):
            if not left.any():
                break
            mine = rest[left]; pts = self.co[self.tri[mine]].reshape(-1, 3)
            dist, near = cKDTree(np.concatenate(have)).query(pts)
            k = np.repeat(twig[left], 3); first = np.lexsort((dist, k)); _, at = np.unique(k[first], return_index=True)
            best = first[at]; got = dist[best] < reach; of = np.concatenate(have_of)[near[best]]
            give = np.full(twig.max() + 1, -2); give[k[best[got]]] = of[got]
            new = give[twig[left]] > -2
            self.bough[mine[new]] = give[twig[left]][new]
            have.append(samples(mine[new])); have_of.append(np.tile(self.bough[mine[new]], 7))
            left[np.flatnonzero(left)[new]] = False
        self.trunk_tris = wt[piece == trunk]

    def axis(self, z):
        """The trunk's middle and radius at height z."""
        return np.stack([np.interp(z, self.line_z, self.line[:, i]) for i in range(3)], -1)

    def girth(self, z):
        """The trunk's radius at height z, measured finely at the foot: the roots flare within the lowest half metre, and
        the middle line's coarse steps would make a long cone of them."""
        v = self.co[np.unique(self.tri[self.trunk_tris])]; a = self.axis(v[:, 2]); far = np.hypot(*(v[:, :2] - a[:, :2]).T)
        at, r = [], []
        for h in (0.0, 0.12, 0.25, 0.45, 0.7, 1.0, 1.5, 2.2):
            near = far[np.abs(v[:, 2] - h) < 0.06 + 0.12 * h]
            if len(near) >= 5:
                at.append(h); r.append(np.median(near))
        coarse = self.axis(z)[..., 2]
        if len(at) < 3:
            return coarse
        r = np.minimum.accumulate(r)
        return np.where(z < at[-1], np.interp(z, at, r), np.minimum(coarse, r[-1]))


def measure(pl):
    """Each bough's own frame and size: start (on the trunk's middle line), x outward, y across, L long, half wide,
    low..high thick, cz and cy its curve, tent how far its sides hang."""
    out = []
    order = np.argsort(pl.bough, kind="stable"); ids = np.unique(pl.bough[pl.bough >= 0])
    lo = np.searchsorted(pl.bough[order], ids); hi = np.searchsorted(pl.bough[order], ids + 1)
    for a, b in zip(lo, hi):
        t = order[a:b]
        w = pl.area[t]; c = pl.middle[t]
        needle = pl.is_needle[t] & ~pl.is_dead[t]
        live = w[needle].sum() / w.sum()
        d2 = np.linalg.norm(c[:, :2] - pl.axis(c[:, 2])[:, :2], axis=1)
        root = c[d2 <= np.percentile(d2, 4)].mean(0)
        ax = pl.axis(root[2]); start = np.array([ax[0], ax[1], root[2]])
        body = needle if live > 0.25 else np.ones(len(t), bool)
        out_ = np.average(c[body] - start, axis=0, weights=w[body]); out_[2] = 0
        x = unit(out_); y = np.array([-x[1], x[0], 0.0])
        v = pl.co[pl.tri[t]] - start
        q = np.stack([v @ x, v @ y, v[..., 2]], -1).reshape(-1, 3); qw = np.repeat(w, 3)
        L = np.percentile(q[:, 0], 99.9)
        if L < 0.12:
            continue
        s = q[:, 0] / L; use = s > 0.0
        A = np.stack([np.ones(use.sum()), s[use], s[use] ** 2], 1); W = np.sqrt(qw[use] + 1e-6)[:, None]
        cz = np.linalg.lstsq(A * W, q[use, 2] * W[:, 0], rcond=None)[0]
        cy = np.array([0.0, *np.linalg.lstsq(A[:, 1:] * W, q[use, 1] * W[:, 0], rcond=None)[0]])
        s = np.clip(s, 0, 1)
        yy = np.abs(q[:, 1] - (cy[1] * s + cy[2] * s * s)); zz = q[:, 2] - (cz[0] + cz[1] * s + cz[2] * s * s)
        half = max(np.percentile(yy, 99.8), 0.05)
        yc = yy - np.average(yy, weights=qw)
        tent = -np.sum(qw * zz * yc) / max(np.sum(qw * yc ** 2), 1e-6)
        if os.environ.get("TREES_DEBUG"):
            print("bough z %.2f L %.2f half %.2f thick %.2f..%.2f live %.2f tent %.2f" % (root[2], L, half, zz.min(), zz.max(), live, tent))
        out.append(dict(tris=t, start=start, x=x, y=y, L=L, cz=cz, cy=cy, half=half, low=min(np.percentile(zz, 0.2), -0.03),
                        high=max(np.percentile(zz, 99.8), 0.03), tent=float(np.clip(tent, -0.3, 0.8)), live=live, mass=w.sum(), z=root[2]))
    return out


def split_twigs(pl, b, size, rng):
    """A living bough cut into its side twigs: triangles gathered along short lines (longer than wide, as twigs are), each
    twig with a frame of its own, x along it, "up" its upper face."""
    t = b["tris"]; c = pl.middle[t]; w = pl.area[t] + 1e-9
    k = max(int(round(w[pl.is_needle[t]].sum() / (size * size * 1.05))), 2)
    mid = c[rng.choice(len(t), k, replace=False, p=w / w.sum())]; along = np.zeros((k, 3)); along[:] = unit(b["x"] - 0.4 * UP)
    for step in range(25):
        d = c[:, None] - mid[None]; run = np.einsum("nkc,kc->nk", d, along)
        cost = (d ** 2).sum(-1) - 0.80 * run ** 2                       # a metre along the twig counts as less than half
        lab = cost.argmin(1)
        for j in range(k):
            mine = lab == j
            if mine.sum() < 4:
                mid[j] = c[rng.integers(len(t))]; continue
            mid[j] = np.average(c[mine], axis=0, weights=w[mine]); e = c[mine] - mid[j]
            along[j] = np.linalg.eigh((e * w[mine, None]).T @ e)[1][:, 2]
    out = []
    for j in range(k):
        mine = lab == j
        if mine.sum() < 4:
            continue
        v = pl.co[pl.tri[t[mine]]].reshape(-1, 3); x = along[j]
        s0 = np.clip(((mid[j] - b["start"]) @ b["x"]) / b["L"], 0, 1)
        spine = b["start"] + b["x"] * s0 * b["L"] + UP * (b["cz"] @ [1, s0, s0 * s0]) + b["y"] * (b["cy"] @ [1, s0, s0 * s0])
        way = mid[j] - spine + 0.5 * size * b["x"]                      # it grows away from the bough and outward
        x = x if x @ way > 0 else -x
        flat = np.linalg.eigh((c[mine] - mid[j]).T @ (c[mine] - mid[j]))[1][:, 0]; flat = flat if flat @ UP > 0 else -flat
        up = UP - (UP @ x) * x + 0.6 * flat
        if np.linalg.norm(UP - (UP @ x) * x) < 0.35:
            up = up + 0.8 * (b["x"] - (b["x"] @ x) * x)                 # a hanging one shows its face outward
        up = unit(up - (up @ x) * x); y = np.cross(up, x)
        q = np.stack([(v - mid[j]) @ x, (v - mid[j]) @ y, (v - mid[j]) @ up], -1)
        lo, hi = np.percentile(q[:, 0], [0.5, 99.5]); my, mz = np.median(q[:, 1]), np.median(q[:, 2])
        start = mid[j] + x * lo + y * my + up * mz; L = hi - lo
        half = max(np.percentile(np.abs(q[:, 1] - my), 99.0), 0.02)
        out.append(dict(tris=t[mine], start=start, x=x, y=y, up=up, L=L, cz=np.zeros(3), cy=np.zeros(3), half=half, tent=0.0, live=1.0,
                        low=min(np.percentile(q[:, 2] - mz, 1.0), -0.015), high=max(np.percentile(q[:, 2] - mz, 99.0), 0.015), mass=w[mine].sum(), z=start[2], twig=True))
    return out


class Sky:
    """How much light reaches points in the tree through its own needles (0..1): from the whole sky, from straight above."""
    CELL = 0.22

    def __init__(self, pl):
        c = self.CELL
        self.lo = pl.co.min(0) - 1; self.dims = np.ceil((pl.co.max(0) + 1 - self.lo) / c).astype(int)
        i = ((pl.middle - self.lo) / c).astype(int)
        grid = np.zeros(self.dims); np.add.at(grid, tuple(i.T), pl.area * np.where(pl.is_needle, 0.5, 1.0))
        self.grid = ndimage.gaussian_filter(grid / c ** 3, 0.7) * 0.5

    def at(self, points):
        n = 40
        g = np.arange(n) + 0.5; up = g / n; az = g * 2.399963
        dirs = np.stack([np.sqrt(1 - up ** 2) * np.cos(az), np.sqrt(1 - up ** 2) * np.sin(az), up], 1)
        total = np.zeros(len(points)); above = np.zeros(len(points)); wa = 0
        for d in dirs:
            dark = np.zeros(len(points))
            for s in np.arange(0.3, 5.0, self.CELL):
                q = ((points + d * s - self.lo) / self.CELL).astype(int)
                ok = np.all((q >= 0) & (q < self.dims), 1)
                dark[ok] += self.grid[tuple(q[ok].T)] * self.CELL
            light = np.exp(-dark)
            total += light / n
            if d[2] > 0.8:
                above += light; wa += 1
        return total, above / wa


# --- pictures of boughs -------------------------------------------------------------------------------------------

def picture(pl, tris, q, turn, view, box, w, h):
    """q: corners (n, 3, 3) in the bough's straightened frame. view: (right, up, toward) axes. box: (r0, r1, u0, u1)."""
    r, u, f = [np.array(a, float) for a in view]
    sx = w * SS / (box[1] - box[0]); sy = h * SS / (box[3] - box[2])
    xy = np.stack([(q @ r - box[0]) * sx, (box[3] - q @ u) * sy], -1)
    n = pl.normal[tris] @ turn.T
    n = np.stack([n @ r, n @ u, n @ f], -1)
    n = n * np.where(n[..., 2:].mean(1, keepdims=True) < 0, -1, 1)
    return raster(xy, q @ f, pl.uv[tris], pl.mat[tris].astype(np.int64), n, q, pl.texels, pl.at, pl.size, w * SS, h * SS)


def ceiling(q, cell=0.03):
    """How high the bough reaches over each spot of its plan, a little spread."""
    p = q.reshape(-1, 3); lo = p.min(0) - 0.1
    dims = np.ceil((p.max(0) + 0.1 - lo) / cell).astype(int)[:2] + 1
    top = np.full(dims, -1e9); pts = np.concatenate([p, q.mean(1), (q[:, 0] + q[:, 1]) / 2, (q[:, 1] + q[:, 2]) / 2])
    i = ((pts[:, :2] - lo[:2]) / cell).astype(int)
    np.maximum.at(top, tuple(i.T), pts[:, 2])
    return ndimage.maximum_filter(top, 3), lo, cell


@njit(cache=True)
def clump_tops(deep, hit, step, jump):
    """For each sample, how far up its column the clump it belongs to goes on: to a gap, or to where what is seen lies
    `jump` metres further back."""
    h, w = deep.shape
    out = np.zeros((h, w))
    for x in range(w):
        run = 0.0; last = -1e9; gap = 99
        for y in range(h):
            if not hit[y, x]:
                gap += 1
                continue
            if gap * step > 0.02 or deep[y, x] > last + jump:
                run = 0.0
            else:
                run += step * (gap + 1)
            gap = 0; last = deep[y, x]; out[y, x] = run
    return out


def finish(g, roof, seed, toward, step, share=1.06, fine=False):
    """A picture's samples to texels: colour, normal, snow threshold, occlusion; and cover. toward: the axis that points at
    the eye, step: metres a sample, share: of the real cover to keep."""
    top, lo, cell = roof
    hit = g[..., 3] > 0
    pos = g[..., 7:10].astype(np.float64)
    i = np.clip(((pos[..., :2] - lo[:2]) / cell).astype(int), 0, np.array(top.shape) - 1)
    under = np.clip(top[i[..., 0], i[..., 1]] - pos[..., 2], 0, 5)          # metres of bough over it
    size = 0.3 if fine else 1.0            # a twig's own relief is that much finer than a bough's
    deep = np.where(hit, pos @ np.asarray(toward, float), -1e9); wide = max(int(0.03 * size / step), 1)
    front = ndimage.maximum_filter(deep, (wide, wide))                      # single needles smoothed away
    if abs(toward[2]) < 0.5:
        under = np.minimum(under, clump_tops(front, hit, step, 0.07 * size))       # each clump has a top of its own, as seen from here
    open_ = np.exp(-np.maximum(under - 0.03 * size, 0) / (0.10 * size))
    near = np.where(front > -1e8, front, 0); known = (front > -1e8).astype(float); far_ = 0.12 * size / step
    around = ndimage.gaussian_filter(near, far_) / np.maximum(ndimage.gaussian_filter(known, far_), 1e-3)
    pit = np.clip((np.maximum(around, front) - deep) / (0.10 * size), 0, 1)          # how far back between the twigs
    lumps = noise(pos, 0.30 * size, seed) * 0.55 + noise(pos, 0.11 * size, seed + 5) * 0.30 + noise(pos, 0.045 * size, seed + 9) * 0.15
    snow = 1.3 * (lumps - 0.5) + 0.75 * (1 - open_) + 0.25 * pit              # which turns white first; made into amounts below
    dark = (0.75 + 0.25 * open_) * (1 - (0.75 if fine else 0.6) * pit)
    m = hit[..., None]; face = g[..., 4:7]; tone = 1.0
    if fine:                               # what the eye reads as needles: shoots light along the top and at the tips, dark between
        mean = lambda a, r: ndimage.gaussian_filter(np.where(hit, a, 0), r / step) / np.maximum(ndimage.gaussian_filter(hit.astype(float), r / step), 1e-3)
        ridge = np.clip((mean(deep, 0.004) - mean(deep, 0.022)) / 0.010, -1, 1)
        full = ndimage.gaussian_filter(hit.astype(float), 0.012 / step); grain = np.clip((ndimage.maximum_filter(deep, max(int(0.008 / step), 3)) - deep) / 0.012, 0, 1)
        tone = np.clip(1 + 0.55 * ridge + 0.7 * (0.75 - full), 0.35, 1.7) * (1 - 0.55 * grain)
        tone = (tone / max(tone[hit].mean() if hit.any() else 1, 0.2))[..., None]
    if fine:                               # every shoot rounded, from how it stands out: the needles' own cards are flat
        soft = max(0.010 / step, 1.0); body_ = np.where(front > -1e8, front, around - 0.03)
        hill = ndimage.gaussian_filter(body_, soft); down, across = np.gradient(hill, step)
        face = unit(face + 0.9 * np.stack([-across, down, 0 * across], -1))
    pack = np.concatenate([linear(g[..., :3] / 255) * tone, face, snow[..., None], dark[..., None]], -1) * m
    small = shrink(np.concatenate([pack, m], -1), SS)
    cover = small[..., -1]
    body = small[..., :-1] / np.maximum(cover, 1e-4)[..., None]
    known = cover > 0.03
    if not known.any():
        known[...] = True
    rim = np.clip(ndimage.gaussian_filter(cover, 3.0) * 1.7, 0, 1)         # snow lies in the middle of a bough: its tips stay green
    order = body[..., 6] + 0.35 * (1 - rim) ** 1.5
    order = ndimage.gaussian_filter(order * cover, 0.8) / np.maximum(ndimage.gaussian_filter(cover, 0.8), 1e-3)
    # by rank: at snow amount a, a part a * most of the picture is white
    most = 1.05 if abs(toward[2]) > 0.5 else 0.72
    seen = np.sort(order[known]); body[..., 6] = np.clip(np.searchsorted(seen, order) / len(seen) / most, 0.02, 1)
    body[..., 7] = np.clip(body[..., 7] * 0.85 / max(np.average(body[..., 7][known], weights=cover[known]), 0.3), 0, 1)
    body = spread(body, known)
    if fine:                                                               # each needle has a texel or two of its own
        return body, settle(cover, share)
    cover = np.maximum(cover, 0.35 * ndimage.grey_closing(cover, 3))       # single needles bridged: at this size a bough is a mass with a ragged edge
    return body, settle(cover, share)


class Sheet:
    """The tree's one atlas. Channels: linear colour 3, normal 3, snow threshold, occlusion."""
    def __init__(self):
        self.body = np.zeros((ATLAS, ATLAS, 8), np.float32); self.body[..., 5:] = 1
        self.cover = np.zeros((ATLAS, ATLAS), np.float32); self.known = np.zeros((ATLAS, ATLAS), bool)

    def put(self, x, y, body, cover):
        h, w = cover.shape
        self.body[y:y + h, x:x + w] = body; self.cover[y:y + h, x:x + w] = cover; self.known[y:y + h, x:x + w] = True

    def images(self):
        b = spread(self.body, self.known)
        n = unit(b[..., 3:6])
        color = np.dstack([srgb(b[..., :3]), self.cover]); data = np.dstack([n[..., 0] * 0.5 + 0.5, n[..., 1] * 0.5 + 0.5, b[..., 6], b[..., 7]])
        return [(np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8) for a in (color, data)]


def pack(sizes, x0):
    """Shelves, tallest first; None if they don't fit."""
    spots = [None] * len(sizes); x, y, shelf = x0, GAP, 0
    for i in sorted(range(len(sizes)), key=lambda i: (-sizes[i][1], -sizes[i][0])):
        w, h = sizes[i]
        if x + w + GAP > ATLAS:
            x, y, shelf = x0, y + shelf + GAP, 0
        if y + h + GAP > ATLAS or x + w + GAP > ATLAS:
            return None
        spots[i] = (x, y); x += w + GAP; shelf = max(shelf, h)
    return spots


def bark_strip(pl, height, scale):
    """The trunk's bark, tiled as on the plant, foot at the bottom, with snow driven onto one side and drifted at the foot."""
    bark = pl.bark; bh, bw = bark.shape[:2]; big = 4
    hh, ww = (ATLAS - 2 * GAP) * big, STRIP * big
    along = np.clip(np.ptp(pl.uv[pl.trunk_tris][..., 1]), 1.0, 12.0)
    yy, xx = np.mgrid[0:hh, 0:ww]
    rgb = bark[((yy / hh * along) % 1 * bh).astype(int) % bh, ((xx / ww * 3.0) % 1 * bw).astype(int) % bw]
    rgb = shrink(linear(rgb), big)
    h, w = rgb.shape[:2]
    y, x = np.mgrid[0:h, 0:w]; a = x / w * 2 * np.pi; up = (h - y) / h * height * scale
    q = np.stack([np.cos(a) * 0.35, np.sin(a) * 0.35, up], -1)
    lump = noise(q, 0.5, 3) * 0.6 + noise(q, 0.14, 4) * 0.4
    body = np.zeros((h, w, 8), np.float32); body[..., :3] = rgb; body[..., 5] = 1; body[..., 7] = 1
    body[..., 6] = np.clip(1.12 - 0.85 * (0.5 + 0.5 * np.cos(a - 1.0)) ** 2 * lump - 0.6 * np.exp(-up / 0.5) * lump, 0, 1)
    return body, np.ones((h, w), np.float32)


# --- meshes -------------------------------------------------------------------------------------------------------

class Mesh:
    """P place, N front, T the picture's right (and the sign of its up), U where in the atlas,
    C open to the sky, open from above, sway, 0.5 x one-sided snow + 0.48 x seed."""
    def __init__(self):
        self.P, self.N, self.T, self.U, self.C, self.I = [], [], [], [], [], []
        self.n = 0

    def grid(self, pts, right, face, uvs, sway, one_sided, seed, sign=1.0):
        r, c = pts.shape[:2]
        base = self.n; face = np.broadcast_to(face, pts.shape)
        self.P.append(pts.reshape(-1, 3)); self.U.append(uvs.reshape(-1, 2)); self.N.append(face.reshape(-1, 3))
        self.T.append(np.concatenate([np.broadcast_to(right, pts.shape).reshape(-1, 3), np.full((r * c, 1), sign)], 1))
        extra = np.zeros((r * c, 4)); extra[:, 2] = np.asarray(sway).reshape(-1); extra[:, 3] = 0.5 * one_sided + 0.48 * seed
        self.C.append(extra)
        for i in range(r - 1):
            for j in range(c - 1):
                a, b, d, e = base + i * c + j, base + i * c + j + 1, base + (i + 1) * c + j, base + (i + 1) * c + j + 1
                f = np.cross(pts[i, j + 1] - pts[i, j], pts[i + 1, j] - pts[i, j]) @ face[i, j]
                self.I += [[a, b, d], [b, e, d]] if f > 0 else [[a, d, b], [b, d, e]]      # counter-clockwise seen from the front
        self.n += r * c

    def done(self):
        return [np.concatenate(x).astype(np.float64) for x in (self.P, self.N, self.T, self.U, self.C)] + [np.array(self.I, np.int64)]


def rect_uv(rect, cols, rows):
    x, y, w, h = rect
    return np.stack(np.meshgrid((x + 0.5 + np.asarray(cols) * (w - 1)) / ATLAS, (y + 0.5 + np.asarray(rows) * (h - 1)) / ATLAS), -1)


def add_bough(mesh, b, k, level, grow, seed, flip):
    """One bough's cards. k: the pictured bough that stands for it."""
    L = b["L"]; half = np.clip(b["half"] / k["half"], 0.6, 1.5) * k["half"] * grow
    tall = np.clip((b["high"] - b["low"]) / (k["high"] - k["low"]), 0.6, 1.5) * grow
    low, high = k["low"] * tall, k["high"] * tall
    x, y = b["x"], b["y"]; cy, cz = b["cy"], b["cz"]
    at = lambda s, v, w: (b["start"] + np.multiply.outer(s, x) * L + np.multiply.outer(cy[1] * s + cy[2] * s * s + v, y)
                          + np.multiply.outer(cz[0] + cz[1] * s + cz[2] * s * s + w, UP))
    live = b["live"] > 0.25
    s = np.linspace(0, 1, (4 if L > 1.0 else 3) if level == 0 and live else 2)
    slope = unit(x * L + UP * (cz[1] + cz[2]) + y * (cy[1] + cy[2]))
    # top: a tent, or flat when small
    tent = level < 2 and live and b["half"] > 0.12
    v = np.array([-1.0, 0.0, 1.0] if tent else [-1.0, 1.0])
    S, V = np.meshgrid(s, v)
    sag = -b["tent"] * np.abs(V) * half + (0 if tent else b["tent"] * half * 0.5)
    face = unit(np.cross(slope, y)); face = face * np.sign(face[2])
    face = unit(face + (b["tent"] * 0.8 * np.multiply.outer(V * flip, y) if tent else 0))
    mesh.grid(at(S, V * half * flip, sag), slope, face, rect_uv(k["top"], s, (1 - v) / 2), S, 1, seed, flip)
    # side
    S, Z = np.meshgrid(s, np.array([1.0, 0.0]))
    mesh.grid(at(S, 0 * S, low + (high - low) * Z), slope, -y, rect_uv(k["side"], s, [0.0, 1.0]), S, 0, seed)
    # end
    if level < 2 and live:
        V, Z = np.meshgrid(np.array([-1.0, 1.0]), np.array([1.0, 0.0]))
        for where in ((0.35, 0.72) if L > 0.9 and level == 0 else (0.6,)):
            S = np.full(V.shape, where)
            mesh.grid(at(S, V * half * 0.92 * flip, low + (high - low) * Z - b["tent"] * half * 0.25), y * flip, x,
                      rect_uv(k["end"], [0.0, 1.0], [0.0, 1.0]), S, 0, seed, flip)


def add_twig(mesh, b, k, level, seed, flip):
    """One side twig: a card on its upper face and one upright along it; further off only the one a level view sees."""
    L = b["L"]; half = np.clip(b["half"] / k["half"], 0.7, 1.4) * k["half"]; tall = np.clip((b["high"] - b["low"]) / (k["high"] - k["low"]), 0.7, 1.4)
    s = np.array([0.0, 1.0]); grow = (1.0, 1.3)[level]; lies = b["up"][2] > 0.6
    at = lambda S, V, W: b["start"] + S[..., None] * b["x"] * L + V[..., None] * b["y"] + W[..., None] * b["up"]
    S, V = np.meshgrid(s, np.array([-1.0, 1.0])); sway = np.full(S.shape, b["sway"])
    if level == 0 or not lies:
        mesh.grid(at(S, V * half * flip * grow, 0 * S), b["x"], b["up"], rect_uv(k["top"], s, (1 - np.array([-1.0, 1.0])) / 2), sway, 1, seed, flip)
    if level == 0 or lies:
        S, Z = np.meshgrid(s, np.array([1.0, 0.0]))
        mesh.grid(at(S, 0 * S, (k["low"] + (k["high"] - k["low"]) * Z) * tall * grow), b["x"], -b["y"], rect_uv(k["side"], s, [0.0, 1.0]), sway, 0, seed)


def add_trunk(mesh, pl, sides, rings, rect, top_z):
    lo = min(pl.line_z[0], 0.0)
    lo = max(lo, -0.3)
    foot = [lo, 0.22, 0.8] if rings > 5 else [lo, 0.5]             # the flare is short
    z = np.concatenate([foot, foot[-1] + (top_z - foot[-1]) * np.linspace(0, 1, rings - len(foot) + 1)[1:] ** 1.15])
    f = (z - lo) / (top_z - lo)
    a = pl.axis(z); a[:, 2] = pl.girth(z)
    ang = np.linspace(0, 2 * np.pi, sides + 1)
    ring = np.stack([np.cos(ang), np.sin(ang), 0 * ang], -1)
    pts = np.stack([a[:, 0], a[:, 1], z], -1)[:, None] + ring[None] * np.maximum(a[:, 2], 0.012)[:, None, None] / np.cos(np.pi / sides) ** 0.5
    x, y, w, h = rect
    uv = np.stack(np.meshgrid((x + 0.5 + np.linspace(0, 1, sides + 1) * (w - 1)) / ATLAS, (y + 0.5 + (1 - f) * (h - 1)) / ATLAS), -1)
    face = np.broadcast_to(ring[None], pts.shape); right = np.stack([-face[..., 1], face[..., 0], 0 * face[..., 0]], -1)
    mesh.grid(pts, right, face, uv, np.zeros(pts.shape[:2]), 0, 0.5)


def shadow_mesh(boughs, pl, top, every, grow):
    """Opaque: two kites for each bough, one lying and one upright along it (a low sun meets it from the side), and a
    three-sided trunk."""
    P, I = [], []
    s = np.array([0.0, 0.62, 0.62, 1.0]); wing = np.array([0, 1, -1, 0])
    for i, b in enumerate(boughs):
        dry = b["live"] <= 0.25
        if i % every or (dry and every > 1):
            continue
        cy, cz = b["cy"], b["cz"]
        spine = b["start"] + s[:, None] * b["x"] * b["L"] + (cy[1] * s + cy[2] * s * s)[:, None] * b["y"] + (cz[0] + cz[1] * s + cz[2] * s * s)[:, None] * UP
        v = wing * b["half"] * 0.72 * grow * (0.12 if dry else 1)
        h = wing * (b["high"] - b["low"]) * 0.36 * grow * (0.2 if dry else 1)
        for one in (spine + v[:, None] * b["y"] - (b["tent"] * np.abs(v))[:, None] * UP, spine + h[:, None] * UP):
            n = 4 * len(P); P.append(one); I += [[n, n + 1, n + 2], [n + 1, n + 3, n + 2]]
    P = np.concatenate(P); n = len(P)
    z = np.array([-0.3, pl.height * 0.5, top]); a = pl.axis(z); a[:, 2] = pl.girth(np.maximum(z, 0.8))
    ring = np.array([[np.cos(t), np.sin(t), 0] for t in np.arange(3) * 2 * np.pi / 3 + 0.3])
    tube = np.stack([a[:, 0], a[:, 1], z], -1)[:, None] + ring * np.maximum(a[:, 2], 0.03)[:, None, None] * 0.8        # inside the bark, or it would shade it
    for r in range(2):
        for j in range(3):
            k = (j + 1) % 3; A, B, C, D = [n + r * 3 + j, n + r * 3 + k, n + r * 3 + 3 + j, n + r * 3 + 3 + k]
            I += [[A, B, C], [B, D, C]]
    return np.concatenate([P, tube.reshape(-1, 3)]), np.array(I)


# --- the impostor -------------------------------------------------------------------------------------------------

def far_basis(yaw, tilt):
    """(right, up, toward) of a frame, Godot axes. Keep in step with td_forest.gdshaderinc."""
    c, s = np.cos(tilt), np.sin(tilt)
    f = np.array([c * np.sin(yaw), s, c * np.cos(yaw)]); r = np.array([np.cos(yaw), 0, -np.sin(yaw)])
    return r, np.cross(f, r), f


def crown_normal(card, P):
    """Shaded as one crown more than as loose cards. Keep in step with td_forest_tree.gdshader."""
    out = np.stack([P[..., 0], 0.30 * np.hypot(P[..., 0], P[..., 2]) + 0.05, P[..., 2]], -1)
    return unit(card * 0.55 + unit(out) * 0.75)


def relief(body, cover, gain):
    """Bough against bough made stronger, the crown's own light and dark left as it is. A pixel of the last mesh shows one
    bough or the next; a texel here shows the middle of a few, which is flatter (match_far.py: "contrast" and "layers")."""
    w = np.maximum(ndimage.gaussian_filter(cover, (9, 5)), 1e-3)[..., None]
    around = ndimage.gaussian_filter(body * cover[..., None], (9, 5, 0)) / w
    return around + (body - around) * gain


def q_at(pos, height):
    return pos - np.array([0, height / 2, 0])


def impostor(mesh, sheet, height, wide, less):
    P, N, T, U, C, I = mesh
    color, data = sheet
    tw, th = FAR_PX // FAR_YAWS, FAR_PX // len(FAR_TILTS)
    ss = 6; W, H = tw * ss, th * ss
    texels = color.reshape(-1, 4); at = np.array([0]); size = np.array([[ATLAS, ATLAS]])
    out_c, out_d, out_s = (np.zeros((FAR_PX, FAR_PX, 4), np.uint8) for _ in range(3))
    out_d[...] = (128, 128, 128, 255)
    tri = P[I]; q = tri - np.array([0, height / 2, 0])
    for row, tilt in enumerate(np.radians(FAR_TILTS)):
        tall = height / 2 * np.cos(tilt) + wide * np.sin(tilt)
        for col in range(FAR_YAWS):
            r, u, f = far_basis(2 * np.pi * col / FAR_YAWS, tilt)
            xy = np.stack([(q @ r / wide * 0.5 + 0.5) * W, (0.5 - q @ u / tall * 0.5) * H], -1)
            front = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]) @ f > 0
            extra = np.concatenate([tri, T[I], C[I], U[I], np.broadcast_to(np.where(front, 1.0, 0.0)[:, None, None], (len(I), 3, 1))], -1)
            g = raster(xy, q @ f, U[I], np.zeros(len(I), np.int64), N[I], extra, texels, at, size, W, H)
            hit = g[..., 3:4] > 0
            e = g[..., 7:]
            pos, t, sign, c, uv, fr = e[..., :3], unit(e[..., 3:6]), np.sign(e[..., 6:7]), e[..., 7:11], e[..., 11:13], e[..., 13] > 0.5
            ix = np.clip((uv * ATLAS).astype(int), 0, ATLAS - 1)
            d = data[ix[..., 1], ix[..., 0]] / 255.0
            nn = unit(g[..., 4:7]); b = np.cross(nn, t) * sign; nn = nn * np.where(fr, 1, -1)[..., None]
            nx, ny = d[..., :1] * 2 - 1, d[..., 1:2] * 2 - 1
            world = crown_normal(t * nx + b * ny + nn * np.sqrt(np.clip(1 - nx ** 2 - ny ** 2, 0.05, 1)), pos)
            open_ = c[..., 1] * np.where((c[..., 3] > 0.495) & ~fr, 0.0, 1.0)
            turns = 1 - (1 - d[..., 2]) * open_                                              # td_snow() in td_forest.gdshaderinc, close up
            snow = [np.clip((amount - less - turns) / 0.2 + 0.5, 0, 1) * (open_ > 0.001) for amount in FAR_SNOW]
            deep = np.clip((q_at(pos, height) @ f) / wide * 0.5 + 0.5, 0, 1)
            dark = c[..., 0] * d[..., 3]
            view = np.stack([world @ r, world @ u, world @ f], -1)
            samples = np.concatenate([linear(g[..., :3] / 255), view, deep[..., None], dark[..., None], np.stack(snow, -1)], -1) * hit
            small = shrink(np.concatenate([samples, hit], -1), ss)
            cover = small[..., -1]; body = spread(small[..., :-1] / np.maximum(cover, 1e-4)[..., None], cover > 0.02)
            body[..., 3:6] = unit(body[..., 3:6]); body[..., [3, 4, 5, 7]] = relief(body[..., [3, 4, 5, 7]], cover, FAR_RELIEF[0]); body[..., 8:12] = relief(body[..., 8:12], cover, FAR_RELIEF[1])
            m = unit(body[..., 3:6])
            y0, x0 = row * th, col * tw
            out_c[y0:y0 + th, x0:x0 + tw] = np.clip(np.dstack([srgb(body[..., :3]), settle(cover)]) * 255 + 0.5, 0, 255)
            out_d[y0:y0 + th, x0:x0 + tw] = np.clip(np.dstack([m[..., 0] * 0.5 + 0.5, m[..., 1] * 0.5 + 0.5, body[..., 6], body[..., 7]]) * 255 + 0.5, 0, 255)
            out_s[y0:y0 + th, x0:x0 + tw] = np.clip(body[..., 8:12] * 255 + 0.5, 0, 255)
    return out_c, out_d, out_s


# --- a tree -------------------------------------------------------------------------------------------------------

def choose_kinds(boughs, counts):
    """Which boughs to picture: groups by size and shape, a full one near each group's middle. Sets each bough's "kind"."""
    kinds = []
    for group, count in counts:
        if not group or not count:
            continue
        f = np.array([[np.log(b["L"]) * 1.4, np.log(b["half"] / b["L"]), np.log((b["high"] - b["low"]) / b["L"]) * 0.7] for b in group])
        count = min(count, len(group))
        start = f[np.argsort(f[:, 0])[np.linspace(0, len(f) - 1, count).astype(int)]]
        mid, lab = kmeans2(f, start, iter=20, minit="matrix", missing="warn")
        for g in np.unique(lab):
            mine = np.flatnonzero(lab == g)
            full = np.array([group[i]["mass"] / (group[i]["L"] * group[i]["half"]) for i in mine])
            score = np.linalg.norm(f[mine] - mid[g], axis=1) - 0.25 * np.clip(full / np.median(full), 0, 1.6)
            kinds.append(dict(group[mine[np.argmin(score)]]))
            for i in mine:
                group[i]["kind"] = len(kinds) - 1
    return kinds


def build(name, npz, exports, out):
    p = TREES[name]
    rng = np.random.default_rng(7)
    pl = Plant(npz, exports, p)
    scale = p["scale"]; H = pl.height
    leader_from = H - p["top_m"]
    measured = measure(pl)
    if p.get("twigs"):                 # the top shoot grows from a bough of its own here: the leader takes that, wherever it starts
        crown = pl.bough[np.argmax(pl.co[pl.tri][..., 2].max(1))]
        for b in measured:
            if pl.bough[b["tris"][0]] == crown:
                b["z"] = H
    boughs = [b for b in measured if b["z"] < leader_from - 0.05]          # (under 0.4 m the dead ones are roots: dropped)
    boughs = [b for b in boughs if b["live"] > 0.25 or b["L"] > 0.35 and b["z"] > 0.4 and rng.random() < p["dead_keep"]]
    live = [b for b in boughs if b["live"] > 0.25]; dead = [b for b in boughs if b["live"] <= 0.25]
    kinds = choose_kinds(boughs, ((live, p["kinds"][0]), (dead, p["kinds"][1])))
    twigs = []
    if p.get("twigs"):
        for b in live:
            for t in split_twigs(pl, b, p["twigs"], rng):
                t["sway"] = np.clip((t["start"] - b["start"]) @ b["x"] / b["L"], 0, 1); twigs.append(t)
        near = choose_kinds(twigs, ((twigs, p["twig_kinds"]),))
        for t in twigs:
            t["kind"] += len(kinds)
        kinds += near
    for k in kinds:                    # corners in the bough's own frame, its curve taken out
        v = pl.co[pl.tri[k["tris"]]] - k["start"]
        q = np.stack([v @ k["x"], v @ k["y"], v[..., 2]], -1); u = np.clip(q[..., 0] / k["L"], 0, 1)
        q[..., 1] -= k["cy"][1] * u + k["cy"][2] * u * u; q[..., 2] -= k["cz"][0] + k["cz"][1] * u + k["cz"][2] * u * u
        k["q"] = q; k["turn"] = np.stack([k["x"], k["y"], UP])
        if "up" in k:
            k["turn"] = np.stack([k["x"], k["y"], k["up"]]); k["q"] = v @ k["turn"].T
    carded = np.unique([pl.bough[b["tris"][0]] for b in boughs])       # the leader takes the rest, whole boughs of it
    whole = [b["tris"] for b in measured if b["z"] >= leader_from - 0.05]
    top_tris = np.union1d(np.flatnonzero((pl.middle[:, 2] > leader_from - 0.1) & ~np.isin(pl.bough, carded)), np.concatenate(whole) if whole else np.empty(0, int)).astype(np.int64)
    a = pl.axis(leader_from); foot = np.array([a[0], a[1], leader_from])
    tq = pl.co[pl.tri[top_tris]] - foot
    high = pl.co[np.unique(pl.tri[top_tris])]; tip = high[np.argsort(high[:, 2])[-12:]].mean(0) - foot
    tq[..., :2] -= tq[..., 2:] / tip[2] * tip[:2]                  # the pictures turn about the line to the real tip
    tw = np.percentile(np.abs(tq[..., :2]), 99.9) * 1.03; th = H - leader_from; tl = max(np.percentile(tq[..., 2], 0.2), -1.0)      # tl: how far its boughs hang below

    # --- the atlas: as many texels a metre as fit
    def plan(px):
        sizes = []
        for k in kinds:
            w, a, h = [max(round(m * px * (1 if "up" in k else p.get("bough_px", 1))), 6) for m in (k["L"], 2 * k["half"], k["high"] - k["low"])]
            sizes += [(w, a), (w, h)] + ([(a, h)] if k["live"] > 0.25 and "up" not in k else [])
        sizes += [(max(round(2 * tw * px * top_px), 6), max(round((th - tl) * px * top_px), 6))] * 3
        return sizes, pack(sizes, STRIP + 3 * GAP)
    top_px = 0.6 if p.get("twigs") else 1.3; lo, hi = 20.0, 1200.0 if p.get("twigs") else 260.0
    for _ in range(18):
        m = (lo + hi) / 2
        lo, hi = (m, hi) if plan(m)[1] else (lo, m)
    if twigs:                          # shelves don't fill up evenly: a finer one may fit where a coarser doesn't
        lo = next(m for m in np.arange(1200.0, lo - 2, -2.0) if m <= lo or plan(m)[1])
    sizes, spots = plan(lo)
    sheet = Sheet(); places = iter(zip(spots, sizes))
    body, cover = bark_strip(pl, H, scale)
    sheet.put(GAP, GAP, body, cover); bark_rect = (GAP, GAP, cover.shape[1], cover.shape[0])
    for i, k in enumerate(kinds):
        roof = ceiling(k["q"], 0.012 if "up" in k else 0.03); L, half, l, h = k["L"], k["half"], k["low"], k["high"]
        views = [("top", ([1, 0, 0], [0, 1, 0], [0, 0, 1]), (0, L, -half, half)), ("side", ([1, 0, 0], [0, 0, 1], [0, -1, 0]), (0, L, l, h))]
        if k["live"] > 0.25 and "up" not in k:
            views.append(("end", ([0, 1, 0], [0, 0, 1], [1, 0, 0]), (-half, half, l, h)))
        for what, view, box in views:
            (x, y), (w, hh) = next(places)
            sheet.put(x, y, *finish(picture(pl, k["tris"], k["q"], k["turn"], view, box, w, hh), roof, i, view[2], (box[1] - box[0]) / w / SS, 1.06 if k["live"] > 0.25 else 1.4, "up" in k)); k[what] = (x, y, w, hh)
    leader = []; roof = ceiling(tq, 0.012 if twigs else 0.03)
    for i in range(3):
        a = np.pi * i / 3; r = np.array([np.cos(a), np.sin(a), 0]); f = np.array([np.sin(a), -np.cos(a), 0])
        (x, y), (w, hh) = next(places)
        sheet.put(x, y, *finish(picture(pl, top_tris, tq, np.eye(3), (r, UP, f), (-tw, tw, tl, th), w, hh), roof, 50 + i, f, 2 * tw / w / SS, fine=bool(twigs)))
        leader.append((r, f, (x, y, w, hh)))
    images = sheet.images()

    # --- the distance versions
    boughs.sort(key=lambda b: b["z"])
    seeds = rng.random(len(boughs)); flips = np.where(rng.random(len(boughs)) < 0.5, -1.0, 1.0)
    twig_seeds = rng.random(len(twigs)); twig_flips = np.where(rng.random(len(twigs)) < 0.5, -1.0, 1.0)
    sky = Sky(pl); levels = []
    for level in (0, 1, 2, -1):            # -1: the first without its dead boughs, for the flat pictures (the last mesh has none either)
        mesh = Mesh(); pictured = level < 0; level = max(level, 0)
        add_trunk(mesh, pl, (8, 5, 3)[level], (10, 6, 4)[level], bark_rect, H - p["top_m"] * 0.6)
        trunk = mesh.n
        for i, t in enumerate(twigs if level < 2 else ()):
            add_twig(mesh, t, kinds[t["kind"]], level, twig_seeds[i], twig_flips[i])
        for i, b in enumerate(boughs):
            dry = b["live"] <= 0.25; grow = 1.0
            if twigs and level < 2 and not dry:
                continue
            if dry and (pictured or level == 2 or level == 1 and i % 2):
                continue
            if not dry:                        # fuller further off, where thin cards lose their edges
                grow = (1.0, 1.06, 1.28)[level]
            add_bough(mesh, b, kinds[b["kind"]], level, grow, seeds[i], flips[i])
        for r, f, rect in leader[:(3, 2, 2)[level]]:
            over = foot + tip * [1, 1, 0] * th / tip[2]
            low = foot + tip * tl / tip[2]
            pts = np.array([[over - r * tw + UP * th, over + r * tw + UP * th], [low - r * tw, low + r * tw]])
            mesh.grid(pts, r, f, rect_uv(rect, [0.0, 1.0], [0.0, 1.0]), np.zeros((2, 2)), 0, 0.5)
        m = mesh.done(); P, C = m[0], m[4]
        out_a_bit = P.copy(); out_a_bit[:, :2] += (P[:, :2] - pl.axis(P[:, 2])[:, :2]) * 0.05
        around, above = sky.at(out_a_bit)
        C[:, 0] = np.clip(0.30 + 0.95 * around ** 0.8, 0, 1)
        C[:, 1] = np.clip(0.60 + 0.60 * above ** 0.6, 0, 1) * (0.84 + 0.16 * ((C[:, 3] % 0.5) / 0.49))
        lies = m[1][:, 2]; C[:, 1] *= np.where(C[:, 3] >= 0.4999, 0.45 + 0.55 * np.clip((lies - 0.35) / 0.5, 0, 1), 1)     # steep boughs shed it
        C[:trunk, 1] = 0.95
        levels.append(m)
    turn = lambda v: np.stack([v[:, 0], v[:, 2], -v[:, 1]], 1)         # z up to Godot's y up
    for m in levels:
        m[0] = turn(m[0]) * scale; m[1] = turn(m[1]); m[2] = np.concatenate([turn(m[2]), m[2][:, 3:]], 1)
    bare = levels.pop(); P = levels[0][0]
    wide = float(np.hypot(P[:, 0], P[:, 2]).max() * 1.03); tall = float(P[:, 1].max() * 1.005)
    far = impostor(bare, images, tall, wide, p["far_less"])
    for tag, im in zip(("color", "data", "far_color", "far_data", "far_snow"), (*images, *far)):
        Image.fromarray(im).save(os.path.join(out, "%s_%s.png" % (name, tag)))
    shadows = [shadow_mesh(boughs, pl, H, 1, 1.0), shadow_mesh(boughs, pl, H, 5, 1.7)]
    with open(os.path.join(out, name + ".bin"), "wb") as fh:
        for m in levels:
            for a in m[:5]:
                fh.write(a.astype("<f4").tobytes())
            fh.write(m[5][:, [0, 2, 1]].astype("<i4").tobytes())        # Godot's front faces are clockwise
        for P, I in shadows:
            fh.write((turn(P) * scale).astype("<f4").tobytes()); fh.write(I[:, [0, 2, 1]].astype("<i4").tobytes())
    about = dict(height_m=round(tall, 2), radius_m=round(wide, 3), source=dict(json.load(open(os.path.join(exports, p["src"], "stats.json"))), scale=scale),
                 levels=[[len(m[0]), int(m[5].size)] for m in levels], shadows=[[len(P), int(I.size)] for P, I in shadows],
                 boughs=[len(live), len(dead)], pictured=len(kinds), texels_per_m=round(lo / scale, 1),
                 pictures=[[int(v) for v in k[w]] for k in kinds for w in ("top", "side", "end") if w in k] + [[int(v) for v in rect] for _, _, rect in leader])
    json.dump(about, open(os.path.join(out, name + ".json"), "w"), indent=1)
    print("%s: %.1f m high, %.1f m wide, triangles %s, shadow %s, boughs %s, %d pictured at %.0f texels/m, mean tent %.2f" % (
        name, tall, wide * 2, [l[1] // 3 for l in about["levels"]], [l[1] // 3 for l in about["shadows"]], about["boughs"], len(kinds), lo / scale,
        np.mean([b["tent"] for b in live])), flush=True)


if __name__ == "__main__":
    npz, exports, out = sys.argv[1:4]
    os.makedirs(out, exist_ok=True)
    for n in sys.argv[4:] or list(TREES):
        build(n, npz, exports, out)
