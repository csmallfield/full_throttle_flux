"""The ground the summit tower was designed on, as world heights. make_land.py builds it into the land, so the tower stands in the hill itself
and its package needs no hill of its own; make_forest.py keeps trees and rocks out of the buildings.

`natural` is the tower's source hill (asset_experiments/building_03/terrain.py: a thin-plate surface through heights read off the concept),
in the model's own axes: x to the right, y to the back, z up. The buildings' footings follow it, so don't change it without the tower.
footprint.png is made by build_tower.sh: 1 m a pixel, white where a building meets that ground.
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
PIVOT = (6.0, -6.232)           # where the package's origin lies in the model's axes (PIVOT in patch_model.py)
FOOT = (-150, -130, 300, 260)   # footprint.png: x, y of its corner, width, height
C = np.array([
    (0, 0, 57), (28, 0, 57), (55, 0, 57), (0, 34, 57), (28, 34, 57), (55, 34, 57), (28, 52, 53), (92, 4, 54.5), (74, 8, 57), (93, 25, 53), (112, 2, 47), (130, 40, 49), (160, 40, 43), (177, 40, 39), (108, 40, 57),
    (-50, -22, 31), (-30, -14, 40), (-22, 40, 58), (-48, 40, 54), (-63, 40, 52), (-79, 40, 46), (-110, 40, 38), (-46, 14, 46), (-90, 5, 26), (-85, -30, 14), (-85, -46, 11), (-62, -44, 17), (-62, -30, 19), (-40, -46, 21), (-18, -46, 22.5), (-46, -72, 23), (-24, -72, 20), (-8, -64, 23), (-78, -75, 14), (-36, -84, 10),
    (10, -17, 33), (10, -8, 44), (8, -30, 27), (12, -44, 25), (18, -64, 14), (38, -66, 12), (58, -64, 14), (40, -20, 48), (62, -20, 48), (70, -40, 36), (90, -30, 41), (90, -60, 24), (120, -40, 34), (120, -70, 16), (150, -40, 28),
    (0, -84, 5), (40, -84, 4), (70, -84, 6), (100, -86, 6), (-110, -60, 10), (-120, -10, 20), (28, 80, 38), (90, 80, 38), (-40, 80, 38), (-90, 80, 28), (0, -100, 1), (60, -100, 1), (-60, -100, 2), (120, -100, 2), (170, -80, 6), (-140, -80, 2), (-160, 0, 12), (200, 0, 24)], float)


def _r(d):
    return np.where(d > 0, d * d * np.log(np.maximum(d, 1e-9)), 0.0)


_n = len(C)
_P = np.c_[np.ones(_n), C[:, :2]]
_K = _r(np.linalg.norm(C[:, None, :2] - C[None, :, :2], axis=2)) + np.eye(_n) * 60.0
_W = np.linalg.solve(np.block([[_K, _P], [_P.T, np.zeros((3, 3))]]), np.r_[C[:, 2], 0, 0, 0])
_g = np.random.default_rng(3).uniform(-1, 1, (5, 64, 64))


def _noise(x, y, s, k):
    a, b = x / s, y / s
    i, j = np.floor(a).astype(int), np.floor(b).astype(int)
    u, v = a - i, b - j
    u, v = u * u * (3 - 2 * u), v * v * (3 - 2 * v)
    g = _g[k]
    return (g[i % 64, j % 64] * (1 - u) + g[(i + 1) % 64, j % 64] * u) * (1 - v) + (g[i % 64, (j + 1) % 64] * (1 - u) + g[(i + 1) % 64, (j + 1) % 64] * u) * v


def natural(x, y):
    """Metres over the tower's own zero."""
    h = _W[-3] + _W[-2] * x + _W[-1] * y
    for i in range(_n):
        h = h + _W[i] * _r(np.hypot(x - C[i, 0], y - C[i, 1]))
    yard = 1.0 + np.clip(y + 80, 0, 80) * 1.2 + np.clip(np.abs(x - 24) - 50, 0, 80) * 0.7        # levelled for the dock and its yard
    h = np.minimum(h, yard) - np.clip(4 - np.abs(h - yard), 0, 4) ** 2 / 16
    rough = _noise(x, y, 22.0, 0) * 1.6 + _noise(x, y, 9.0, 1) * 0.8 + _noise(x, y, 4.0, 2) * 0.3
    h = h + np.where(y < -80, np.clip((np.abs(x - 24) - 50) / 20, 0.1, 1), 1) * rough
    return np.where((np.abs(x - 28) < 19) & (y > 36) & (y < 57), np.minimum(h, 53), h)           # swept clear under the rear terrace


def rim(x, y):
    """1 on the edge of the oval round the buildings that the source hill was made for."""
    return (np.abs((x - 6.0) / 152.0) ** 2.6 + np.abs((y + 12.0) / 126.0) ** 2.6) ** (1 / 2.6)


def model_axes(tower, X, Z):
    """World x, z to the model's x, y. tower: its entry in land_config.json."""
    a = np.radians(tower["yaw_degrees"])
    ox, oz = X - tower["x"], Z - tower["z"]
    return PIVOT[0] - (ox * np.cos(a) - oz * np.sin(a)), ox * np.sin(a) + oz * np.cos(a) + PIVOT[1]


def world(tower, x, y):
    a = np.radians(tower["yaw_degrees"])
    lx, lz = PIVOT[0] - x, y - PIVOT[1]
    return tower["x"] + np.cos(a) * lx + np.sin(a) * lz, tower["z"] - np.sin(a) * lx + np.cos(a) * lz


def away_from_walls(tower, X, Z):
    """Metres from the nearest wall or footing (0 inside), and how far the middle of the building's edge there lies from the wind's side:
    the direction (world x, z) from the wall to the place."""
    path = os.path.join(HERE, "footprint.png")
    solid = np.asarray(Image.open(path)) > 127
    pad = 220
    big = np.pad(solid, pad)
    d, (jj, ii) = ndi.distance_transform_edt(~big, return_indices=True)
    x, y = model_axes(tower, X, Z)
    fi, fj = x - FOOT[0] + pad - 0.5, y - FOOT[1] + pad - 0.5
    i, j = np.clip(np.round(fi).astype(int), 0, big.shape[1] - 1), np.clip(np.round(fj).astype(int), 0, big.shape[0] - 1)
    out = ndi.map_coordinates(d, [fj, fi], order=1, mode="nearest")
    dx, dy = i - ii[j, i], j - jj[j, i]
    m = np.maximum(np.hypot(dx, dy), 1e-6)
    a = np.radians(tower["yaw_degrees"])
    lx, lz = -dx / m, dy / m
    return out, np.cos(a) * lx + np.sin(a) * lz, -np.sin(a) * lx + np.cos(a) * lz
