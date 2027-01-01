"""The pictures of water thrown up by a storm's waves: scenes/tracks/the_drop/land/sea/drop_splash.png, two by two.

    python make_splash.py        then let Godot import it (godot --headless --path . --import)

Each picture doesn't show where the water is, but how fast each drop of it is thrown: across from left to right, up from the lower edge to the
upper. Drops that fly freely keep their places in such a picture, so that the shader (drop_storm_burst.gdshader) only has to stretch it and let
it fall, and every drop then flies its true way. What changes is that the water tears: each part has a time at which it's gone.

  red     how thick the water is
  green   light on it: the upper sides and edges bright, the underneath of thick water darker
  blue    when it's gone, as a share of the splash's life: films first, then fingers, single drops last
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "scenes", "tracks", "the_drop", "land", "sea", "drop_splash.png")
SIDE = 1024
FINE = 1          # worked out so many times as fine
WIDE = 1.5        # the pictures are drawn so many times as wide as they are true, to use all of them

# fingers, how far to the side they lean (degrees), how much film hangs between them, loose drops, how far the thickest part goes up
KINDS = (
    {"fingers": 34, "lean": 22, "film": 1.0, "drops": 5500, "heart": 0.60, "seed": 11},       # a tall burst
    {"fingers": 40, "lean": 34, "film": 0.9, "drops": 6000, "heart": 0.44, "seed": 23},       # a wide one
    {"fingers": 20, "lean": 27, "film": 0.3, "drops": 8000, "heart": 0.26, "seed": 37},       # torn strings
    {"fingers": 0, "lean": 30, "film": 0.0, "drops": 12000, "heart": 0.0, "seed": 53})         # drops only


def fbm(rng, n, cells, octaves):
    out = np.zeros((n, n))
    for k in range(octaves):
        c = cells * 2 ** k
        small = rng.random((c + 3, c + 3))
        at = np.linspace(0, c, n) + 1
        out += ndi.map_coordinates(small, np.meshgrid(at, at, indexing="ij"), order=3) * 0.5 ** k
    return (out - out.min()) / (out.max() - out.min())


class Board:
    """Round drops of many sizes, put down by size so that each size is smeared once."""

    def __init__(self, n):
        self.n = n
        self.sizes = 0.8 * 1.45 ** np.arange(11)          # pixels
        self.mass = np.zeros((len(self.sizes), n, n))
        self.late = np.zeros_like(self.mass)

    def put(self, u, w, size, mass, gone):
        x = (u * WIDE * 0.5 + 0.5) * self.n
        y = (1 - w) * self.n
        k = np.clip(np.round(np.log(np.maximum(size, 1e-3) / self.sizes[0]) / np.log(1.45)), 0, len(self.sizes) - 1).astype(int)
        i, j = x.astype(int), y.astype(int)
        ok = (i >= 0) & (j >= 0) & (i < self.n) & (j < self.n)
        m = mass * self.sizes[k] ** 2 * 2 * np.pi          # a height of `mass` after the smearing
        np.add.at(self.mass, (k[ok], j[ok], i[ok]), m[ok])
        np.add.at(self.late, (k[ok], j[ok], i[ok]), (m * gone)[ok])

    def done(self):
        mass = sum(ndi.gaussian_filter(self.mass[k], s) for k, s in enumerate(self.sizes))
        late = sum(ndi.gaussian_filter(self.late[k], s) for k, s in enumerate(self.sizes))
        return mass, late / np.maximum(mass, 1e-6)


def splash(kind):
    rng = np.random.default_rng(kind["seed"])
    n = SIDE * FINE
    board = Board(n)
    lean = np.radians(kind["lean"])
    for f in range(kind["fingers"]):
        a = np.clip(rng.normal(0, lean), -2.3 * lean, 2.3 * lean)
        # the steepest go highest; a few shoot out far over the rest
        tip = (0.50 + 0.42 * rng.random() ** 1.3) * np.exp(-0.30 * (a / lean) ** 2 * 0.5) + (0.12 if rng.random() < 0.18 else 0.0)
        tip = min(tip, 0.97)
        base = 0.30 * np.tanh(rng.normal(0, 0.16) / 0.30)        # none starts far off the others: it would stand there alone
        m = int(420 * tip)
        t = np.sort(rng.random(m)) ** 0.9
        way = np.array([np.sin(a), np.cos(a)])
        wave = np.cumsum(rng.normal(0, 1, m)) / np.sqrt(m)
        wave = (wave - np.linspace(wave[0], wave[-1], m)) * 0.035 + 0.02 * np.sin(t * rng.uniform(5, 14) + rng.random() * 7) * t
        u = base * (1 - 0.6 * t) + way[0] * tip * t + way[1] * wave
        w = way[1] * tip * t - way[0] * wave
        # thick below, a thread above that breaks into beads
        thick = n * (0.0085 * (1 - t) ** 0.8 + 0.0020) * rng.uniform(0.5, 1.7)
        beads = 0.5 + 0.5 * np.sin(t * rng.uniform(60, 120) + wave * 300)
        thick = thick * np.where(t > 0.55, 0.45 + 0.9 * beads, 1.0)
        size = thick * rng.uniform(0.5, 1.1, m)
        mass = 0.24 * (1 - 0.45 * t) * rng.uniform(0.4, 1.3, m)
        gone = 0.40 + 0.38 * t + rng.normal(0, 0.05, m)
        board.put(u, w, size, mass, gone)
        # drops that leave it
        q = int(rng.integers(70, 160))
        at = rng.random(q) ** 0.6
        off = rng.normal(0, 0.012 + 0.030 * at, q)
        over = rng.exponential(0.035, q)
        k = np.minimum((at * (m - 1)).astype(int), m - 1)
        board.put(u[k] + way[1] * off + way[0] * over, w[k] - way[0] * off + way[1] * over, np.minimum(0.8 + rng.pareto(2.6, q) * 0.55, 2.8), rng.uniform(0.35, 1.1, q), rng.uniform(0.6, 1.0, q))
    # loose drops all over, thinning outward
    q = kind["drops"]
    a = rng.normal(0, lean * 1.15, q)
    far = np.clip(rng.beta(2.4, 1.8, q) * np.exp(-0.18 * (a / lean) ** 2) * 1.05, 0, 0.99)
    clump = np.repeat(rng.normal(0, 0.03, (q // 20 + 1, 2)), 20, 0)[:q]
    board.put(np.sin(a) * far + clump[:, 0], np.cos(a) * far + clump[:, 1], np.minimum(0.8 + rng.pareto(2.6, q) * 0.5, 2.6), rng.uniform(0.25, 1.0, q), rng.uniform(0.55, 1.0, q))
    mass, gone = board.done()
    # films between the fingers, torn into holes and strings that run upward
    y, x = np.mgrid[0:n, 0:n] / n
    w, u = 1 - y, (x * 2 - 1) / WIDE
    grain = 0.0
    if kind["film"] > 0:
        r = np.hypot(u, w) + 1e-6
        ang = np.arctan2(u, w)
        # noise along the way the water goes
        g = fbm(rng, n, 5, 6)
        pol = ndi.map_coordinates(g, [np.clip((ang / 1.6 + 0.5) * n * 0.999, 0, n - 1), np.clip(r * n * 0.28, 0, n - 1)], order=1)
        fine = fbm(rng, n, 24, 4)
        heart = kind["heart"] * (1 - 0.45 * np.minimum(np.abs(ang) / (lean * 2.0), 1.5)) * (0.55 + 0.9 * pol)
        film = np.clip(1.25 - r / np.maximum(heart, 1e-3), 0, 1) * np.clip((pol * 0.55 + fine * 0.45 - 0.40) * 4.0, 0, 1.3)
        film *= np.exp(-(ang / (lean * 2.1)) ** 4) * kind["film"]
        gone = (gone * mass + film * (0.22 + 0.25 * pol)) / np.maximum(mass + film, 1e-6)
        mass = mass + film
        grain = (fbm(rng, n, 30, 4)[:, ::-1] - 0.5) * 0.5 + (pol - 0.5) * 0.9 + (fine - 0.5) * 0.4
    # light from above: what has little water over it is bright, and every lump has a bright upper side
    soft = ndi.gaussian_filter(mass, n * 0.004)
    over = ndi.uniform_filter1d(np.pad(soft, ((n // 10, 0), (0, 0))), n // 10, axis=0)[n // 20:n // 20 + n]
    shade = np.exp(-1.1 * np.clip(over, 0, 3))
    edge = 0.0
    for far in (0.003, 0.009):
        lump = ndi.gaussian_filter(np.minimum(mass, 1.6), n * far * 0.5)
        edge = edge + np.tanh(1.6 * (lump - ndi.shift(lump, (n * far, n * far * 0.4), order=1)))
    light = np.clip(0.40 + 0.34 * shade + 0.26 * edge + 0.55 * grain * (1 - shade), 0, 1)
    mass = mass * np.clip((1 - w) / 0.02, 0, 1) * np.clip((1 - np.abs(u) * WIDE) / 0.03, 0, 1)       # nothing touches the sides
    thick = 1 - np.exp(-2.2 * np.maximum(mass - 0.03, 0))
    small = lambda v: v.reshape(SIDE, FINE, SIDE, FINE).mean((1, 3))
    weigh = np.maximum(small(thick), 1e-5)
    light, gone = small(light * thick) / weigh, small(gone * thick) / weigh
    # where there's nothing the neighbours' light and time, so that smaller copies don't mix in black
    empty = weigh < 0.02
    near = ndi.distance_transform_edt(empty, return_distances=False, return_indices=True)
    return np.stack([small(thick), light[tuple(near)], gone[tuple(near)]], -1)


def main():
    made = [splash(k) for k in KINDS]
    sheet = np.concatenate([np.concatenate(made[:2], 1), np.concatenate(made[2:], 1)], 0)
    Image.fromarray((np.clip(sheet, 0, 1) * 255 + 0.5).astype(np.uint8)).save(OUT, optimize=True)
    print("splash pictures: %s, %.1f MB" % (os.path.basename(OUT), os.path.getsize(OUT) / 1e6))


if __name__ == "__main__":
    main()
