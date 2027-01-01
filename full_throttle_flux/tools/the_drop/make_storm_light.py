"""How open the far land lies to the sky, without the sun: scenes/tracks/the_drop/land/textures/far_open.png.

    python make_storm_light.py        then let Godot import it (godot --headless --path . --import)

far_shape.png's blue (make_land.py) has the clear day's shadows in it, which mountains throw on each other when the sun stands low. In a storm
there is no such sun. So its shadows are worked out again here and taken back out of the blue. Run it after make_land.py.
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage as ndi

import make_land as land
from make_land import CELL, CFG, FAR_FINE, FAR_SIZE, SIZE, TEXTURES, sample
from make_sea import heights

SIDE = 1024


def main():
    H, far = heights("terrain"), heights("far_land")
    size = CFG["far_map_px"]
    cell = FAR_SIZE / size
    x = (np.arange(size) + 0.5) * cell - FAR_SIZE / 2
    X, Z = np.meshgrid(x, x)
    F = sample(far, FAR_SIZE, FAR_FINE, X, Z, 3)      # as far_map() in make_land.py
    core = np.maximum(np.abs(X), np.abs(Z)) < SIZE / 2 - 20
    F = np.where(core, sample(H, SIZE, CELL, X, Z, 1), F)
    sun = ndi.gaussian_filter(land.sunlit(F, cell, land.SUN[0], land.SUN[1], 3500.0), 0.6)
    blue = np.asarray(Image.open(os.path.join(TEXTURES, "far_shape.png")))[..., 2] / 255.0
    open_sky = np.clip(blue / (0.35 + 0.65 * sun), 0, 1)
    open_sky = open_sky.reshape(SIDE, size // SIDE, SIDE, size // SIDE).mean((1, 3))
    Image.fromarray((open_sky * 255 + 0.5).astype(np.uint8)).save(os.path.join(TEXTURES, "far_open.png"), optimize=True)
    print("far land: %.0f %% had the sun's shadow in it; open to the sky %.2f on average" % ((sun < 0.5).mean() * 100, open_sky.mean()))


if __name__ == "__main__":
    main()
