"""concrete_wear.png for the track supports: one tiling 1024 px picture, drawn here. Linear data, not a colour.

    python tools/the_drop/supports/make_wear.py

red: blotches   green: streaks that run down   blue: pores and grain   alpha: slow changes (frost and stains follow them)
"""
import os

import numpy as np
from PIL import Image

N = 1024
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "scenes", "tracks", "the_drop", "assets", "supports", "concrete_wear.png")
rng = np.random.default_rng(11)


def noise(x, y, slope):
    """Tiling noise; x, y: how many waves go into a side at most, roughly."""
    f = np.fft.fft2(rng.normal(size=(N, N)))
    kx, ky = np.meshgrid(np.fft.fftfreq(N) * N, np.fft.fftfreq(N) * N)
    r = np.hypot(kx / x, ky / y)
    a = np.real(np.fft.ifft2(f * np.where(r > 0, 1 / (1 + r ** slope), 0)))
    return (a - a.mean()) / a.std()


def even(a, low=1, high=99):
    p = np.percentile(a, (low, high))
    return np.clip((a - p[0]) / (p[1] - p[0]), 0, 1)


blotch = even(noise(9, 9, 1.9) + 0.6 * np.abs(noise(14, 14, 2.2)))
streak = even(noise(90, 2.2, 2.4) * 0.8 + noise(30, 3, 2.4) * 0.6) ** 1.6
pore = np.clip(noise(120, 120, 6) - 2.1, 0, 1) * 1.2
grain = even(0.6 * even(noise(300, 300, 3)) + 0.4 * even(noise(40, 40, 2))) * 0.6 + 0.4 - pore
slow = even(noise(3.5, 3.5, 2.6))
Image.fromarray(np.round(np.clip(np.stack([blotch, streak, grain, slow], -1), 0, 1) * 255).astype(np.uint8), "RGBA").save(OUT, optimize=True)
print("saved", os.path.normpath(OUT))
