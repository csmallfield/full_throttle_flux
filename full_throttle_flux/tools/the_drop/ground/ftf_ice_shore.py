"""Shore ice (Full Throttle Flux, The Drop): the frozen crust along a cold sea, also meant for floes. An 8 m tile.

    python <skill>/scripts/build.py ftf_ice_shore.py --size 11 --view ground --preview renders/lit.png

Layers, low to high: slabs of ice frozen together at slightly different heights and tilts; pressure cracks between
and hairline cracks across them; hollows that hold clear dark ice; white frozen spray; snow blown into the lee.
Utility B = clear dark ice, A = snow lying on it.
"""
import os
import sys
sys.path.insert(0, os.path.expanduser('~/.claude/skills/substance-graph-authoring/scripts'))
sys.path.insert(0, 'D:/04_projects/substance_experiments/fantasy_core')
from sbsgen import Package, F, F4, B, COLOR, GRAY
from sbsops import Ops
import sbsfunc as M
from fcore import Core, Kit, tags

pkg = Package('ftf_ice_shore')
g = pkg.graph('ftf_ice_shore', 'Shore Ice', category='FTF/Ground', author='Claude',
              description='Frozen crust of slabs, cracks, clear dark ice, frozen spray and blown snow.',
              tags=tags('ground;ice;arctic;shore;floe', specular=0.5), physicalSize='800 800 25')
op = Ops(g, debug='--debug' in sys.argv)
core = Core(g, op, 'ground', wear_desc='Broken edges.', dirt_desc='Silt frozen in.', normal_default=7.0)
kit = Kit(g, op)
noise = kit.noise


def slider(ident, label, default, group, desc=''):
    return g.param(ident, label, F(default), group, vmin=0.0, vmax=1.0, step=0.01, desc=desc)


def colour(ident, label, rgb, desc=''):
    return g.param(ident, label, F4(*rgb, 1), 'Color', widget='color', desc=desc)


SLABS = slider('slabs', 'Slabs', 0.6, 'Relief', 'Height steps between slabs.')
CRACKS = slider('cracks', 'Cracks', 0.6, 'Relief')
SNOW = slider('snow', 'Blown Snow', 0.45, 'Surface', 'Snow lying in the lee and the cracks.')
SPRAY = slider('spray', 'Frozen Spray', 0.5, 'Surface', 'White rime from the waves.')
CLEAR_C = colour('clear_color', 'Clear Ice', (0.21, 0.34, 0.40), 'Dense dark ice you can see into.')
ICE_C = colour('ice_color', 'Ice', (0.55, 0.66, 0.71))
RIME_C = colour('rime_color', 'Rime', (0.78, 0.85, 0.89))
SNOW_C = colour('snow_color', 'Snow', (0.90, 0.915, 0.93))

# --- slabs: Voronoi cells worked out in Pixel Processors, each with its own level and tilt, edges bent by noise ---------
bend = op.blur(noise('clouds_2', 11), 1.0, fmt=True)
bend2 = op.blur(noise('clouds_2', 15), 1.0, fmt=True)


def voronoi(n, key, sway, what):
    """'edge': how far this point is from the line between its two nearest cells (0 on it). 'level': the nearest cell's
    random value. 'tilt': a slope across it in a random direction. Wraps round the tile."""
    x, y = M.pos()
    x, y = x * n + (M.sample_gray(0, x, y) - 0.5) * sway, y * n + (M.sample_gray(1, x, y) - 0.5) * sway
    cx, cy = M.floor(x), M.floor(y)
    f1, f2, val, tx, ty = M.c(9.0), M.c(9.0), M.c(0.0), M.c(0.0), M.c(0.0)
    for j in (-1.0, 0.0, 1.0):
        for i in (-1.0, 0.0, 1.0):
            gx, gy = cx + i, cy + j
            wx, wy = M.mod(gx + n * 4.0, n), M.mod(gy + n * 4.0, n)
            dx = gx + 0.12 + 0.76 * M.hash2(wx, wy, key) - x
            dy = gy + 0.12 + 0.76 * M.hash2(wx, wy, key + 3.7) - y
            d = M.fsqrt(dx * dx + dy * dy)
            near = M.lt(d, f1)
            f2 = M.sel(near, f1, M.fmin(f2, d))
            val = M.sel(near, M.hash2(wx, wy, key + 9.1), val)
            tx, ty = M.sel(near, dx, tx), M.sel(near, dy, ty)
            f1 = M.fmin(f1, d)
    if what == 'edge':
        out = (f2 - f1) * 1.4
    elif what == 'level':
        out = val
    else:
        a = val * 97.0
        out = 0.5 + (tx * M.fsin(a) + ty * M.fsin(a + 1.571)) * 0.6
    return g.filter('pixelprocessor', {'input': bend, 'input:1': bend2}, out=GRAY, fmt=3, colorswitch=B(False),
                    perpixel=M.clamp(out, 0.0, 1.0))


level = voronoi(5.0, 1.3, 1.1, 'level')
tilt = voronoi(5.0, 1.3, 1.1, 'tilt')
plate = op.lv(voronoi(5.0, 1.3, 1.1, 'edge'), in_hi=0.16, fmt=True)
slab = op.blend(op.lv(level, out_hi=0.6, fmt=True), op.lv(tilt, out_hi=0.4, fmt=True), op.ADD, fmt=True)
slab = op.blend(op.lv(plate, in_hi=0.6, fmt=True), slab, op.MUL, fmt=True)
op.debug('slab', slab)
# --- hairlines: a second, finer network that ignores the slabs --------------------------------------------------------
hair = op.lv(voronoi(9.0, 5.9, 1.6, 'edge'), in_hi=0.05, fmt=True)
hair = op.blend(op.lv(op.auto_levels(noise('clouds_2', 13)), in_lo=0.45, in_hi=0.75, fmt=True), op.inv(hair), op.MUL, fmt=True)
op.debug('hair', hair)

lump = op.auto_levels(op.blur(noise('clouds_2', 20), 3.0, fmt=True))
knobs = op.auto_levels(op.blur(noise('bnw_spots_2', 21, tile=2), 1.2, fmt=True))
spray = kit.coverage(op.blur(noise('clouds_2', 22), 0.8, fmt=True), SPRAY * 0.7, contrast=0.35)

h = op.lv(lump, out_hi=0.22, fmt=True)
h = op.blend(op.lv(slab, out_hi=0.45), h, op.ADD, opacity=SLABS, fmt=True)
h = op.blend(op.lv(hair, out_hi=0.05), h, op.SUB, opacity=CRACKS, fmt=True)
h = op.blend(op.blend(op.lv(knobs, out_hi=0.06), spray, op.MUL, fmt=True), h, op.ADD, fmt=True)
h = op.auto_levels(h)
# snow fills up to a level that wanders, so hollows and cracks go smooth
fill = op.lv(op.auto_levels(op.blur(noise('clouds_2', 23), 2.0, fmt=True)), out_lo=0.05, out_hi=0.60, fmt=True)
over = op.blend(h, fill, op.SUB, fmt=True)
snow = op.lv(over, in_lo=0.0, in_hi=0.07, out_hi=1.0, fmt=True)
snow = kit.gate(snow, SNOW)
h = op.lerp(h, op.blend(op.lv(op.auto_levels(noise('clouds_2', 24, tile=2)), out_hi=0.02), fill, op.ADD, fmt=True), snow, fmt=True)
height = core.normalise(h)
op.debug('snow', snow)

# --- colour --------------------------------------------------------------------------------------------------------
clear = op.lv(op.auto_levels(op.blend(op.lv(level, out_hi=0.5), op.lv(noise('clouds_2', 30), out_hi=0.5), op.ADD, fmt=True)),
              in_lo=0.35, in_hi=0.65, out_lo=1.0, out_hi=0.0, fmt=True)
clear = op.blend(plate, clear, op.MUL, fmt=True)
col = op.lerp(op.color(ICE_C), op.color(CLEAR_C), clear)
col = op.mottle(col, noise('clouds_2', 31), 0.10, (0.0, 0.6))
col = op.blend(op.color(RIME_C), col, mask=op.lv(plate, in_hi=0.9, out_lo=0.8, out_hi=0.0), out=COLOR)
col = op.blend(op.color(RIME_C), col, mask=hair, opacity=0.75, out=COLOR)
bubbles = op.scan(noise('bnw_spots_2', 32, tile=2), 0.72, contrast=0.6)
col = op.blend(op.color(RIME_C), col, mask=op.blend(bubbles, clear, op.MUL), opacity=0.35, out=COLOR)
col = op.blend(op.color(RIME_C), col, mask=spray, opacity=0.8, out=COLOR)
col = op.blend(op.color(SNOW_C), col, mask=snow, out=COLOR)

rough = op.lv(op.auto_levels(noise('grunge_map_011', 40)), out_lo=0.22, out_hi=0.42)
rough = op.blend(op.gray(0.16), rough, mask=clear, opacity=0.6)
rough = op.blend(op.gray(0.62), rough, mask=spray)
rough = op.blend(op.gray(0.85), rough, mask=snow)
core.finish(col, height, rough, gap=clear, water=snow)
g.preset('Shore', slabs=0.6, cracks=0.6, snow=0.45, spray=0.5)
g.preset('Floe', slabs=0.25, cracks=0.4, snow=0.8, spray=0.3)
g.preset('Bare Ice', slabs=0.4, cracks=0.9, snow=0.0, spray=0.15)
op.finish(pkg, __file__, globals())
