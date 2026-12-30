"""Optional, stubborn corners: corners.py <track> <line> <out> <from-to,from-to,...> <minutes> [seed]

Races can still show a corner that ships hit again and again. This changes the
line only there (metres along the track; start well before the bend), judged by
the time through the corner and the wall touches in it, mostly at slipstream
speed and beside the line. A change is kept only if it also wins on a second,
fresh set of laps. Continue with export, spots and driven.
"""
import sys, time
from pool import *
T0 = time.time(); tr, src, tag = sys.argv[1:4]
zones = [tuple(float(v) for v in z.split('-')) for z in sys.argv[4].split(',')]; limit = float(sys.argv[5])
rng = np.random.default_rng(int(sys.argv[6]) if len(sys.argv) > 6 else 1)
z0 = dict(np.load(work(src))); x = z0['x'].astype(np.float64); n = x.shape[1]; b = load_line(line_path(tr)); lo, hi = limits(b, x)
pool = Pool(tr, line_path(tr), 20, tag); ds = pool.L / n; M = pool.marks; pos = np.arange(n)
STEP = np.array([1.2, 6, .3, .12, 8, 1.5]); WP = .06; sig = np.ones(len(zones)); hist = [[] for _ in zones]
ma = [max(int(a / 50) - 1, 0) for a, _ in zones]; me = [min(int((e + 400) / 50), M - 1) for _, e in zones]
fix = lambda y: np.clip(y, lo, hi)
def bump(c, h):
    d = (pos - c + n / 2) % n - n / 2; return np.where(np.abs(d) < h, .5 + .5 * np.cos(np.pi * np.clip(d / h, -1, 1)), 0)
def proposal(k):
    if hist[k] and rng.random() < .15: return hist[k][-1] * rng.uniform(.3, 1.5)
    d = np.zeros((6, n)); a, e = zones[k]
    for _ in range(rng.integers(1, 4)):
        ch = rng.choice(6, p=[.38, .34, .1, .08, .05, .05])
        d[ch] += bump(rng.uniform(a, e) / ds, np.exp(rng.uniform(np.log(18), np.log(110))) / ds) * rng.normal() * STEP[ch] * sig[k]
    return d
def laps(m):
    """Hard alone at full skill, then a spread of skills, mostly with a tow, beside the line."""
    r = [(1., 0., 0.)]
    for i in range(m - 1): r.append((float(np.clip(1 - .22 * (i + rng.random()) / (m - 1), .77, .99)), OFF * float(rng.choice([-1, 0, 1])), float(rng.choice([0, .4, .7, 1., 1.]))))
    return r
def score(cands, L):
    ok, t, v, w = pool.run([(s, moved(c, o), tw) for c in cands for s, o, tw in L]); m = len(L); q = len(cands)
    t = t.reshape(q, m, M); w = w.reshape(q, m, M); wt = np.r_[.3, np.full(m - 1, .7 / (m - 1))]; f = np.zeros((q, len(zones))); wl = np.zeros((q, len(zones)))
    for k in range(len(zones)):
        a, e = ma[k], me[k]; dt = np.where(t[:, :, e] > 0, t[:, :, e] - t[:, :, a], 60.)
        wl[:, k] = w[:, :, a:e + 1].sum((1, 2)) * 10 / m; f[:, k] = dt @ wt + WP * wl[:, k]
    return f, wl
L = laps(30); L0 = L; f0, w0 = score([x], L); x0 = x.copy(); print('start', f0[0].round(3), 'walls per 10 laps', w0[0].round(1), flush=True); gen = 0
while time.time() - T0 < limit * 60:
    gen += 1; props = [[proposal(k) for k in range(len(zones))] for _ in range(47)]
    f, w = score([fix(x + sum(p)) for p in props] + [x], laps(10)); picks = [np.argsort(f[:-1, k])[:3] for k in range(len(zones))]
    tries = [fix(x + sum(props[picks[k][j]][k] for k in range(len(zones)))) for j in range(3)]
    g, h = score(tries + [x], laps(20)); note = []
    for k in range(len(zones)):
        j = int(g[:-1, k].argmin())
        if g[j, k] < g[-1, k] - .004 and f[picks[k][j], k] < f[-1, k]: d = props[picks[k][j]][k]; x = fix(x + d); hist[k].append(d); sig[k] = min(sig[k] * 1.1, 1.6); note.append('ACCEPT %+.3f' % (g[j, k] - g[-1, k]))
        else: sig[k] = max(sig[k] * .92, .2); note.append('-')
    np.savez(work(tag), **{**z0, 'x': x}); print(f'gen {gen} {(time.time() - T0) / 60:.0f}m', note, 'walls before', h[-1].round(1), flush=True)
L = laps(40); f, w = score([x0, x], L); ok, t, v, wl = pool.run([(1., x0), (1., x)])
print('done: score', f[0].round(3), '->', f[1].round(3), 'walls per 10 laps', w[0].round(1), '->', w[1].round(1), 'Hard lap %.2f -> %.2f' % (t[0, -1], t[1, -1])); pool.close()
