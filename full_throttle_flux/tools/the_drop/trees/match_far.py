"""How well each tree's flat picture matches the mesh it follows, from the pictures of `test_trees.tscn -- match <folder> weather=0`:

    python tools/the_drop/trees/match_far.py <folder> [name ...]

For the crown (above the bare trunk): mean colour (sRGB 0..255), contrast (the spread of lightness from pixel to pixel), layers (the same, only
up and down, against its surroundings), snow (share of the crown that is white), size (pixels covered). wide -> far.
"""
import glob, os, re, sys
import numpy as np
from PIL import Image


def read(path):
    return np.asarray(Image.open(path).convert("RGB")).astype(float)


def look(folder, tree, which, sun, snow, scale):
    out = []
    for turn in (0, 1):
        b, w, s = (read(os.path.join(folder, "m_%s_%s_%s_%02d_%d_%s.png" % (tree, which, sun, snow, turn, x))) for x in ("black", "white", "snow"))
        eb, ew = (read(os.path.join(folder, "m_%s_empty_%s.png" % (tree, x))) for x in ("black", "white"))
        a = 1 - np.clip((w - b).sum(-1) / np.maximum((ew - eb).sum(-1), 1), 0, 1)
        h = len(a); rows = np.zeros(h, bool); rows[int(h * 0.07):int(h * 0.58)] = True      # the crown: under it is trunk
        a = a * rows[:, None]; full = a > 0.9
        light = b @ [0.299, 0.587, 0.114]
        share = np.interp(s.mean(-1), scale, np.linspace(0, 1, 11))
        beyond = np.roll(light, 1, 0) + np.roll(light, -1, 0) - 2 * light
        inner = full & np.roll(full, 1, 0) & np.roll(full, -1, 0)
        out.append([*b[full].mean(0), light[full].std(), np.abs(beyond[inner]).mean() / 2, share[full].mean() * 100, a.sum()])
    return np.mean(out, 0)


if __name__ == "__main__":
    folder = sys.argv[1]
    trees = sorted({re.match(r"m_(td_forest_[A-Za-z]+)_", os.path.basename(f)).group(1) for f in glob.glob(os.path.join(folder, "m_*.png"))})
    off = []
    for tree in trees:
        if sys.argv[2:] and not any(n in tree for n in sys.argv[2:]):
            continue
        scale = {}
        for which in ("wide", "far"):
            v = []
            for k in range(11):
                im = read(os.path.join(folder, "m_%s_%s_scale_%02d.png" % (tree, which, k))).mean(-1); v.append(np.percentile(im, 99.5))
            scale[which] = np.maximum.accumulate(v)
        print(tree); print("  %-7s %4s  %-29s %-12s %-12s %-12s %s" % ("sun", "snow", "colour", "contrast", "layers", "snow %", "size"))
        for sun in ("front", "side", "behind"):
            for snow in (15, 50, 85):
                w, f = (look(folder, tree, x, sun, snow, scale[x]) for x in ("wide", "far"))
                print("  %-7s 0.%02d  %3.0f %3.0f %3.0f -> %3.0f %3.0f %3.0f   %4.1f -> %4.1f %4.1f -> %4.1f %4.0f -> %4.0f %5.0f -> %5.0f" % (
                    sun, snow, *w[:3], *f[:3], w[3], f[3], w[4], f[4], w[5], f[5], w[6], f[6]))
                off.append([np.abs(f[:3] - w[:3]).mean(), f[3] / w[3], f[4] / w[4], f[5] - w[5], f[6] / w[6]])
    off = np.array(off)
    print("all: colour off by %.1f of 255, contrast x%.2f, layers x%.2f, snow off by %.1f points, size x%.2f" % (
        off[:, 0].mean(), off[:, 1].mean(), off[:, 2].mean(), np.abs(off[:, 3]).mean(), off[:, 4].mean()))
