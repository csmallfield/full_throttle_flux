"""Wind-packed snow (Full Throttle Flux, The Drop): old hard snow that wind has carved. Made for an 8 m tile.

    python <skill>/scripts/build.py ftf_snow_windpack.py --size 11 --view ground --preview renders/lit.png

Layers, low to high: broad swell; long low drifts along the wind; sastrugi (carved ridges with a steep upwind lip);
slabs of crust that broke off in steps; cross-wind ripples in patches; grain. The wind blows along +X of the texture.
Utility B = bare glazed crust, A = loose new snow. Built on the shared Fantasy Core contract.
"""
import math
import os
import sys
sys.path.insert(0, os.path.expanduser('~/.claude/skills/substance-graph-authoring/scripts'))
sys.path.insert(0, 'D:/04_projects/substance_experiments/fantasy_core')
from sbsgen import Package, F, F2, F4, I1, B, COLOR, GRAY, tofloat
from sbsops import Ops
import sbsfunc as M
from fcore import Core, Kit, tags

pkg = Package('ftf_snow_windpack')
g = pkg.graph('ftf_snow_windpack', 'Wind-Packed Snow', category='FTF/Ground', author='Claude',
              description='Hard old snow carved by wind: drifts, sastrugi, broken crust slabs and ripples.',
              tags=tags('ground;snow;arctic;wind;sastrugi;crust', specular=0.3), physicalSize='800 800 30')
op = Ops(g, debug='--debug' in sys.argv)
core = Core(g, op, 'ground', wear_desc='Broken crust.', dirt_desc='Blown grit.', normal_default=7.0)
kit = Kit(g, op)
noise = kit.noise


def slider(ident, label, default, group, desc=''):
    return g.param(ident, label, F(default), group, vmin=0.0, vmax=1.0, step=0.01, desc=desc)


def colour(ident, label, rgb, desc=''):
    return g.param(ident, label, F4(*rgb, 1), 'Color', widget='color', desc=desc)


SAST = slider('sastrugi', 'Sastrugi', 0.6, 'Relief', 'Carved ridges along the wind.')
CRUST = slider('crust', 'Crust Slabs', 0.5, 'Relief', 'Steps where slabs of wind crust broke away.')
RIPPLES = slider('ripples', 'Ripples', 0.35, 'Relief', 'Small cross-wind ripples, in patches.')
SWELL = slider('swell', 'Swell', 0.5, 'Relief', 'Broad undulation.')
SNOW_C = colour('snow_color', 'Snow', (0.905, 0.915, 0.93))
GLAZE_C = colour('glaze_color', 'Glazed Crust', (0.79, 0.835, 0.885), 'Bare hard crust: denser, bluer.')
FRESH_C = colour('fresh_color', 'Loose Snow', (0.945, 0.945, 0.945))


def stretch(x, along, across):
    """Repeats x `across` times over the wind and `along` times with it: along < across gives streaks down the wind."""
    return g.filter('transformation', {'input1': x}, out=GRAY, fmt=True, matrix22=F4(along, 0, 0, across))


# --- the big shapes ---------------------------------------------------------------------------------------------
swell = op.auto_levels(op.blur(kit.mix((noise('clouds_2', 20), 0.6), (noise('clouds_2', 21), 0.4)), 14.0, fmt=True))
bend = op.blur(noise('clouds_2', 22), 6.0, fmt=True)
drift = op.auto_levels(op.blur(op.warp(stretch(op.blur(noise('clouds_2', 23), 5.0, fmt=True), 1, 3), bend, 0.8, fmt=True), 1.0, fmt=True))

# --- sastrugi: tongues of hard snow lying along the wind: a blunt steep nose upwind, a long tail downwind -----------------
x, y = M.pos()


def tongue(nose, sharp, wob):
    """One tongue along +X, for the Tile Sampler: height over its own box."""
    u = (x - 0.06) / 0.88
    v = (y - 0.5 + (M.fsin(u * 5.0 + wob) * 0.05)) / 0.40
    up = M.clamp(u / nose, 0.0, 1.0)
    along = up * (2.0 - up) * M.clamp((1.0 - u) / (1.0 - nose), 0.0, 1.0)
    half = 0.25 + 0.75 * M.clamp(u / (nose * 2.4), 0.0, 1.0) * M.clamp(1.25 - u, 0.0, 1.0)
    d = M.fabs(v) / half
    across = M.clamp(1.0 - d * (sharp + (1.0 - sharp) * d), 0.0, 1.0)
    body = M.clamp(along * across, 0.0, 1.0)
    return g.filter('pixelprocessor', {}, out=GRAY, fmt=3, colorswitch=B(False), perpixel=M.sel(M.gt(u, 0.0), body, 0.0))


stamps = [tongue(0.10, 0.75, 0.0), tongue(0.16, 0.45, 1.7), tongue(0.22, 0.9, 3.1)]
fields = op.auto_levels(op.blur(noise('clouds_2', 32), 3.0, fmt=True))


def tongues(n, ny, size, seed, amount, height, lo):
    mask = op.lv(fields, in_lo=lo, in_hi=lo + 0.35, fmt=True)
    k = kit.sampler(n, 1.0, size, (0.3, 0.3), seed, amount, pattern_input=stamps, turn_random=0.0, rotation_random=0.035,
                    ny=ny, pos_rand=1.0, scale_random=0.5, tone=True, mask_map=mask)
    return op.lv(k, out_hi=height, fmt=True)


sast = op.blend(tongues(3, 7, (1.6, 1.5), 34, 0.85, 1.0, 0.05), tongues(6, 16, (1.7, 1.4), 35, 0.8, 0.5, 0.15), op.MAX, fmt=True)
sast = op.blend(tongues(12, 34, (1.6, 1.3), 36, 0.7, 0.24, 0.3), sast, op.MAX, fmt=True)
sast = op.warp(sast, op.blur(noise('clouds_2', 37, tile=2), 2.0, fmt=True), 0.35, fmt=True)
sast = op.slope_blur(sast, noise('clouds_2', 33, tile=2), 0.10, samples=16, fmt=True)
op.debug('sast', sast)

# --- crust: two terraces cut from streaky noise, with ragged steep edges and flat tops ---------------------------------
c_n = op.auto_levels(op.warp(stretch(op.blur(noise('clouds_2', 40), 2.2, fmt=True), 1, 2), op.blur(noise('clouds_2', 41, tile=3), 0.6, fmt=True), 0.7, fmt=True))
c1 = op.lv(c_n, in_lo=0.45, in_hi=0.50, fmt=True)
c2 = op.lv(c_n, in_lo=0.60, in_hi=0.66, fmt=True)
crust = op.blend(op.lv(c1, out_hi=0.55), op.lv(c2, out_hi=0.45), op.ADD, fmt=True)
crust = op.blur(crust, 0.45, fmt=True)
op.debug('crust', crust)

# --- ripples across the wind, a wave bent by noise -------------------------------------------------------------------
wa = op.blur(noise('perlin_noise_2', 50, tile=2), 3.0, fmt=True)
wb = op.blur(noise('clouds_2', 51, tile=3), 2.0, fmt=True)
ph = x * 26.0 + (M.sample_gray(0, x, y) - 0.5) * 3.2 + (M.sample_gray(1, x, y) - 0.5) * 1.6
t = M.frac(ph)
r = M.sel(M.lt(t, 0.72), t / 0.72, (1.0 - t) / 0.28)
r = r * r * (3.0 - 2.0 * r)
rip = g.filter('pixelprocessor', {'input': wa, 'input:1': wb}, out=GRAY, fmt=3, colorswitch=B(False), perpixel=M.clamp(r, 0.0, 1.0))
patch = op.lv(op.auto_levels(op.blur(noise('clouds_2', 52, tile=2), 2.0, fmt=True)), in_lo=0.45, in_hi=0.85, fmt=True)
rip = op.blend(patch, op.blur(rip, 0.5, fmt=True), op.MUL, fmt=True)

grain = op.auto_levels(noise('dirt_1', 60, tile=2))
lumps = op.auto_levels(op.blur(noise('bnw_spots_2', 61, tile=2), 0.5, fmt=True))

# --- height -------------------------------------------------------------------------------------------------------
h = op.lv(swell, out_hi=0.05 + SWELL * 0.35, fmt=True)
h = op.blend(op.lv(drift, out_hi=0.30), h, op.ADD, fmt=True)
h = op.blend(op.lv(sast, out_hi=0.34), h, op.ADD, opacity=SAST, fmt=True)
h = op.blend(op.lv(crust, out_hi=0.05), h, op.ADD, opacity=CRUST, fmt=True)
h = op.blend(op.lv(rip, out_hi=0.028), h, op.ADD, opacity=RIPPLES, fmt=True)
h = op.blend(op.lv(lumps, out_hi=0.010), h, op.ADD, fmt=True)
h = op.blend(op.lv(grain, out_hi=0.006), h, op.ADD, fmt=True)
height = core.normalise(h)

# --- colour: glazed crust on the scoured floors, loose snow in the lee and the hollows ------------------------------
glaze = op.blend(op.inv(op.lv(sast, in_hi=0.35, fmt=True)), op.lv(crust, in_lo=0.1, in_hi=0.75, out_lo=1.0, out_hi=0.1, fmt=True), op.MUL, fmt=True)
glaze = op.blend(op.lv(op.auto_levels(noise('moisture_noise', 70)), in_lo=0.2, in_hi=0.75), glaze, op.MUL, fmt=True)
wide = op.blend(height, op.blur(height, 9.0, fmt=True), op.SUB, fmt=True)
loose = op.lv(wide, in_lo=0.0, in_hi=0.10, fmt=True)
op.debug('glaze', glaze)
op.debug('loose', loose)
col = op.color(SNOW_C)
col = op.blend(op.color(GLAZE_C), col, mask=glaze, opacity=0.85, out=COLOR)
col = op.blend(op.color(FRESH_C), col, mask=loose, opacity=0.7, out=COLOR)
col = op.mottle(col, noise('clouds_2', 71), 0.035, (0.0, 0.5))
grit = op.scan(noise('dirt_3', 72, tile=2), 0.8, contrast=0.8)
col = op.blend(op.color((0.45, 0.46, 0.48)), col, mask=op.blend(grit, glaze, op.MUL), opacity=core.DIRT * 0.35, out=COLOR)
ao_wide = g.inst('hbao.sbs', 'hbao', {'input': height}, outs=[('output', GRAY)], height_depth=F(0.08), radius=F(0.4))
col = op.blend(op.lv(ao_wide, in_lo=0.3, out_lo=0.88, out_hi=1.0), col, op.MUL, out=COLOR)

rough = op.lv(op.auto_levels(noise('grunge_map_011', 80, tile=2)), out_lo=0.72, out_hi=0.86)
rough = op.blend(op.gray(0.48), rough, mask=glaze, opacity=0.8)
rough = op.blend(op.gray(0.93), rough, mask=loose, opacity=0.8)

core.finish(col, height, rough, gap=glaze, water=loose)
g.preset('Wind Packed', sastrugi=0.6, crust=0.5, ripples=0.35, swell=0.5)
g.preset('Soft Drift', sastrugi=0.15, crust=0.1, ripples=0.5, swell=0.9)
g.preset('Hard Sastrugi', sastrugi=1.0, crust=0.7, ripples=0.15, swell=0.3)
op.finish(pkg, __file__, globals())
