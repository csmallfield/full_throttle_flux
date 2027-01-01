"""What The Drop's sea has to know of the land in a storm: a second set of make_sea.py's "places", and where waves beat on something.

    python make_storm_sea.py [--preview DIR]        then bake_storm_sea.gd

Reads what make_sea.py reads. Writes storm_*.f32 / .u8 / .json to res://.godot/the_drop_sea/. drop_sea_map.res, which the other weathers
use, isn't touched. What differs from make_sea.py's places:

  the bottom   rises slowly (config "storm_sea", slope), so that big waves break far out and the white water runs a long way
  the road     its low stretch counts as a shore with a very flat bottom in front of it: waves break 80 to 120 m off it, lose
               their height as it gets shallower, and only white water reaches the wall. Under the road the sea lies still
  seconds      go on counting far out (make_sea.py stops at 32), so the open sea gets its full height there
  shelter      without the calm round the road and without the packed ice, which a storm breaks up (the floes are hidden)
  steep        where spray is thrown up: cliffs and headlands, and along the sea's side of the road's wall
"""
import json
import os
import sys

import numpy as np
from scipy import ndimage as ndi

import make_land as land
import make_sea as sea
from make_land import CELL, CFG, SEA, SIZE, fbm, grid, sample, smoothstep

SC = CFG["storm_sea"]
STEP = CFG["sea"]["step_m"]
FAR_S = 90.0
WALL_AT = 30.5     # metres from the road's middle: where its wall is
WALL_M = 6.0       # how high the wall is over the road beside it
OPEN_S = 36.0      # from so many seconds off the shore on there's only the open sea (sea_inshore in the shader)


def low_road(track):
    """Metres from the road where it hangs low over the sea, for each metre of the map, 0 under it; and the lap metre that's nearest."""
    n = int(SIZE)
    under = np.zeros((n, n), bool)
    lap = np.zeros((n, n), np.float32)
    d, c, r, u = track.fine(0.5)
    for lat in np.arange(-31.0, 31.01, 0.5):
        p = c + r * lat - u * 2.1
        low = p[:, 1] < SEA + SC["road_low_m"]
        i, j = np.floor(p[low][:, [0, 2]] + SIZE / 2).astype(int).T
        under[j, i] = True
        lap[j, i] = d[low]
    near = ndi.distance_transform_edt(~under, return_distances=False, return_indices=True)
    lap = ndi.gaussian_filter(lap[tuple(near)], 6.0)
    under = ndi.binary_closing(under, iterations=2)
    return ndi.distance_transform_edt(~under), lap


def unsmooth(k):
    """What smoothstep(0, 0.8, x) makes k of: the shader turns a way's length into "how much" like that."""
    x = np.linspace(0, 1, 2001)
    return np.interp(k, x * x * (3 - 2 * x), x) * 0.8


def places(H, away, track):
    n = away.shape[0]
    g = np.arange(n) * STEP - SIZE / 2
    X, Z = np.meshgrid(g, g)
    near, lap = (ndi.map_coordinates(f, [(Z + SIZE / 2) - 0.5, (X + SIZE / 2) - 0.5], order=1, mode="nearest") for f in low_road(track))
    true = np.maximum(SEA - sample(ndi.gaussian_filter(H, 1.0), SIZE, CELL, X, Z), away * 0.3)
    dice = np.clip(0.5 + fbm(X.ravel()[None], Z.ravel()[None], 260.0, 3, 0.5, land.SEED + 401)[0].reshape(n, n) * 1.3, 0, 1)
    slope = SC["slope"][0] + (SC["slope"][1] - SC["slope"][0]) * dice
    # bars and holes off the shore: waves break here and there further out, not in one line
    bars = fbm(X.ravel()[None], Z.ravel()[None], 90.0, 2, 0.5, land.SEED + 403)[0].reshape(n, n)
    shore = np.minimum(np.maximum(true, away * 0.2), 0.5 + away * slope * (1.0 + 0.5 * bars))
    depth = np.where(away > 0, np.clip(shore, 0.0, 45.0), np.maximum(away * 0.3, -3.0))
    # in front of the road
    ramp = SC["road_depth_m"] + np.maximum(near - SC["road_flat_m"], 0) * SC["road_slope"]
    depth = np.where(away > 0, np.minimum(depth, ramp), depth)
    off = np.where(away > 0, np.minimum(away, near), away)
    slow = 1.0 / sea.speed(depth)
    T = sea.arrival(np.where(off < STEP * 1.5, np.maximum(off, 0) * slow, 1e9), slow, STEP, 4)
    T = np.where(away < 0, away / sea.RUN_UP_MPS, np.minimum(T, FAR_S))
    blurred = T
    for sigma in (4.0, 8.0, 16.0, 32.0):
        w = smoothstep(sigma * 1.5, sigma * 4.0, off)
        blurred = blurred * (1 - w) + ndi.gaussian_filter(T, sigma / STEP) * w
    # further out the seconds go faster than a wave could: the open sea's own waves, which are much higher, are to come close
    T = np.minimum(blurred + SC["open_near"] * np.maximum(blurred - 11.0, 0), FAR_S)
    # Waves reach the road's wall at a slant, one end of it before the other: so there's always one beating on it somewhere
    last = lap[near < 1].max()
    T = np.where(away > 0, T + SC["road_slant_s"] * np.clip((last - lap) / 100.0, 0, 3) * (1 - smoothstep(30.0, 110.0, near)), T)
    # beyond the map it's all as deep as at its rim: it gets there softly, or a storm's waves would show the line
    edge = SIZE / 2 - np.maximum(np.abs(X), np.abs(Z))
    rim = smoothstep(8.0, SC["rim_m"], edge)
    wet = away > 0
    depth = np.where(wet, 45.0 + (depth - 45.0) * rim, depth)
    T = np.where(wet, np.maximum(T, OPEN_S) + (T - np.maximum(T, OPEN_S)) * rim, T)
    gz, gx = np.gradient(ndi.gaussian_filter(T, 1.0), STEP)
    l = np.maximum(np.hypot(gx, gz), 1e-9)
    straight = np.clip((l * sea.speed(depth) - 0.25) / 0.35, 0, 1)
    much = 1 - (1 - straight) * smoothstep(3.0, 6.0, T)
    much = np.where((T >= FAR_S - 0.01) | (away < -30), 0, much)
    # toward the road they lose what the shallow water leaves them
    left = np.clip(SC["road_left"] + near / SC["road_dies_m"], 0, 1)
    left = np.where(near <= 2.0, 0.0, left)
    much = unsmooth(smoothstep(0.0, 0.8, much) * left)
    out = np.stack([depth, T, -gx / l * much, -gz / l * much], -1).astype(np.float32)
    for side in (np.s_[:2, :], np.s_[-2:, :], np.s_[:, :2], np.s_[:, -2:]):      # no land there: the sea beyond the map has what its rim has
        out[side] = np.concatenate([np.full(T[side].shape + (1,), 45.0), np.maximum(T[side], OPEN_S)[..., None], np.zeros(T[side].shape + (2,))], -1)
    return out, near, true


def steep(H, place, away, near, true, track):
    """x, z, the way ashore (an angle), how high a wave can be thrown up there, metres, and how high over the sea the road's wall ends there
    (0: no road): as SeaBursts.find_steep, over this map."""
    _, c, r, _ = track.fine(1.0)
    n = place.shape[0]
    g = np.arange(n) * STEP - SIZE / 2
    at = lambda field, x, z: ndi.map_coordinates(field, [(z + SIZE / 2) / STEP, (x + SIZE / 2) / STEP], order=1, mode="nearest")
    off = np.where(away > 0, np.minimum(away, near), away)
    gz, gx = np.gradient(ndi.gaussian_filter(off, 1.5), STEP)
    j, i = np.nonzero((off > 0) & (off < STEP * 1.05) & (np.abs(away) > 0))
    out = []
    for jj, ii in zip(j, i):
        x, z = g[ii], g[jj]
        if max(abs(x), abs(z)) > SIZE / 2 - 40:
            continue
        way = -np.array([gx[jj, ii], gz[jj, ii]])
        l = np.hypot(*way)
        if l < 0.3:
            continue
        way /= l
        if near[jj, ii] < away[jj, ii]:             # the road's wall, where there's open sea in front of it
            far = [at(away, np.array([x - way[0] * t]), np.array([z - way[1] * t]))[0] for t in (20.0, 45.0, 80.0)]
            k = np.hypot(c[:, 0] - x, c[:, 2] - z).argmin()
            out_way = r[k, [0, 2]] / np.hypot(*r[k, [0, 2]])
            lat = (x - c[k, 0]) * out_way[0] + (z - c[k, 2]) * out_way[1]
            # only outside the wall, and where it runs along the road: nothing is thrown up from under the road, or it would come through it
            if min(far) > 15.0 and abs(lat) > WALL_AT and abs(way @ out_way) > 0.7:
                out_way *= -np.sign(lat)
                out.append((x, z, np.arctan2(out_way[1], out_way[0]), SC["wall_burst_m"], c[k, 1] + r[k, 1] * np.sign(lat) * 31.0 + WALL_M - SEA))
            continue
        deep = at(true, np.array([x - way[0] * 8]), np.array([z - way[1] * 8]))[0]
        high = [sample(H, SIZE, CELL, np.array([x + way[0] * t]), np.array([z + way[1] * t]))[0] - SEA for t in (8.0, 16.0)]
        if deep < 1.2 or high[0] < 1.0:
            continue
        tall = min(deep * 1.5 + 1.5, 7.0) * smoothstep(2.0, 5.0, deep + high[0]) * (1.0 + 0.6 * smoothstep(4.0, 16.0, high[1]))
        out.append((x, z, np.arctan2(way[1], way[0]), tall, 0.0))
    return np.array(out, np.float32)


def main():
    track = land.Track()
    H, far = sea.heights("terrain"), sea.heights("far_land")
    n, X, Z = grid(SIZE, CELL)
    _, c, r, u = track.fine(1.0)
    top = land.ceiling(n, SIZE, CELL, c, r, u, land.HALF_W + 1.0, land.H_BOT, np.full((n, n), 0.6), 60.0)
    open_all = sea.shelter(H, far)
    exposed = np.clip(open_all.mean(-1) / 0.75, 0, 1)
    outlines = sea.ice_foot(H, top, exposed)[3]
    _, away = sea.places(H, outlines)
    place, near, true = places(H, away, track)
    spots = steep(H, place, away, near, true, track)
    place.tofile(os.path.join(sea.OUT, "storm_places.f32"))
    np.clip(np.round(open_all * 255), 0, 255).astype(np.uint8).tofile(os.path.join(sea.OUT, "storm_open.u8"))
    spots.astype("<f4").tofile(os.path.join(sea.OUT, "storm_steep.f32"))
    json.dump({"side": place.shape[0], "shelter_side": open_all.shape[0], "steep": len(spots)}, open(os.path.join(sea.OUT, "storm.json"), "w", newline="\n"))
    print("storm sea: %d steep places, %d of them at the road" % (len(spots), (spots[:, 4] > 0).sum()))
    if "--preview" in sys.argv:
        picture(sys.argv[sys.argv.index("--preview") + 1], place, spots, track)


def picture(folder, place, spots, track):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    e = [-SIZE / 2, SIZE / 2, SIZE / 2, -SIZE / 2]
    fig, axes = plt.subplots(2, 2, figsize=(26, 26))
    crests = np.where(place[..., 1] > 0, 0.5 + 0.5 * np.sin(place[..., 1] / 8.5 * 2 * np.pi), 0.8)
    for ax, (what, most) in zip(axes.ravel(), ((place[..., 0], 45), (crests, 1), (np.hypot(place[..., 2], place[..., 3]), 1), (place[..., 0], 12))):
        ax.imshow(what, extent=e, vmin=0, vmax=most)
        ax.plot(track.c[:, 0], track.c[:, 2], "r-", lw=1)
        ax.scatter(spots[:, 0], spots[:, 1], s=spots[:, 3] * 2, c="w")
    for ax in (axes[1, 1], axes[1, 0]):
        ax.set_xlim(-900, -100)
        ax.set_ylim(1536, 900)
    plt.tight_layout()
    plt.savefig(os.path.join(folder, "storm_sea.png"), dpi=50)


if __name__ == "__main__":
    main()
