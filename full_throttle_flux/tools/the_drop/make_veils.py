"""The snow in a storm's air: a cube of it that repeats in all three directions, for the veils in shaders/env/precip_far.gdshader.

    python make_veils.py                                                             (--preview DIR draws slices of it)
    godot --path . -s res://tools/the_drop/bake_veils.gd   (needs a window)   writes scenes/tracks/the_drop/weather/drop_veils.res

Noise alone looks like clouds or like brush strokes. So noise is stirred here as air would stir snow, by eddies of many sizes: it's drawn out
into sheets and threads, folded and torn. Every channel is spread evenly over 0..1, so that a threshold in the shader is a share of the air.

  red     broad sheets
  green   fine wisps
  blue    grain: specks of snow too far away to be single flakes
"""
import os
import sys

import numpy as np
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", ".godot", "the_drop_sea", "veils.raw")
N = 128


def noise(rng, cells, octaves, gain=0.5):
    """Repeats every N voxels."""
    f = np.fft.fftn(rng.standard_normal((N, N, N)))
    k = np.fft.fftfreq(N) * N
    r = np.sqrt(k[:, None, None] ** 2 + k[None, :, None] ** 2 + k[None, None, :] ** 2)
    band = sum(gain ** o * np.exp(-((r - cells * 2 ** o) / (cells * 2 ** o * 0.45)) ** 2) / (cells * 2 ** o) for o in range(octaves))
    v = np.fft.ifftn(f * band).real
    return v / v.std()


def eddies(rng, cells, octaves, gain):
    """Air that neither piles up nor thins out: the curl of three noises. Voxels, of size 1 on average."""
    a = [noise(rng, cells, octaves, gain) for _ in range(3)]
    d = lambda v, axis: (np.roll(v, -1, axis) - np.roll(v, 1, axis)) * 0.5
    v = np.stack([d(a[2], 1) - d(a[1], 2), d(a[0], 2) - d(a[2], 0), d(a[1], 0) - d(a[0], 1)])
    return v / np.sqrt((v ** 2).sum(0).mean())


def stirred(what, air, far, steps=12):
    at = np.stack(np.meshgrid(*[np.arange(N, dtype=float)] * 3, indexing="ij"))
    look = lambda v, p: ndi.map_coordinates(v, p, order=1, mode="grid-wrap")
    for _ in range(steps):
        at = at - far / steps * np.stack([look(a, at) for a in air])
    return ndi.map_coordinates(what, at, order=3, mode="grid-wrap")


def even(v):
    out = np.empty(v.size)
    out[np.argsort(v, axis=None)] = np.linspace(0, 1, v.size)
    return out.reshape(v.shape)


def main():
    rng = np.random.default_rng(7)
    sheets = stirred(noise(rng, 2.6, 2, 0.4), eddies(rng, 2.2, 3, 0.5), 17.0)
    wisps = stirred(noise(rng, 4.0, 3, 0.5), eddies(rng, 3.5, 3, 0.5), 13.0)
    specks = ndi.gaussian_filter(rng.standard_normal((N, N, N)), 0.55, mode="wrap")
    specks = specks / specks.std() + 0.5 * noise(rng, 20.0, 1)
    cube = np.stack([even(ndi.gaussian_filter(sheets, 1.1, mode="wrap")), even(wisps), even(specks)], -1)
    cube = (cube * 255 + 0.5).astype(np.uint8)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    cube.transpose(2, 1, 0, 3).tofile(OUT)          # z, y, x
    print("veils: %d cubed" % N)
    if "--preview" in sys.argv:
        from PIL import Image
        rows = [np.concatenate([cube[:, :, 40 + 20 * k, c] for k in range(3)] , 1) for c in range(3)]
        Image.fromarray(np.concatenate(rows, 0)).resize((1152, 1152)).save(os.path.join(sys.argv[sys.argv.index("--preview") + 1], "veils.png"))


if __name__ == "__main__":
    main()
