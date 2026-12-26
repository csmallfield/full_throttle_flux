"""Careful spots: spots.py <track> <medium grip> [easy grip]

Medium and Easy keep off the walls, which tightens some bends (quick S-bends
above all) more than the grip limit knows, and the ship then hits a wall there
on every lap. This drives the levels, takes the bends that do, and finds the
mildest speed limit for each that keeps all skills clean. Writes the triples
(start m, length m, speed) to BakedRacingLine.careful_spots in the trained-line
file, replacing any it had. Hard ignores them.
"""
import sys
from pool import *
tr = sys.argv[1]; grips = [float(g) for g in sys.argv[2:4]]
SK = [1., .95, .9, .85, .8, .75, .7, .65]


def set_spots(values):
    path = line_path(tr); s = open(path, encoding='utf-8', newline='').read()
    s = re.sub(r'^careful_spots = .*?\)\r?\n', '', s, flags=re.M | re.S)
    if values: s = s.rstrip() + '\ncareful_spots = PackedFloat32Array(%s)\n' % ', '.join('%g' % v for v in values)
    open(path, 'w', encoding='utf-8', newline='').write(s)


b = load_line(line_path(tr)); x = np.stack([b[k] for k in KEYS]); n = x.shape[1]
set_spots([]); p = Pool(tr, line_path(tr), 20, 'spots'); ds = p.L / n; spots = []


def capped(s):
    y = x.copy()
    for a, l, v in s:
        i = (int(a / ds) + np.arange(int(l / ds) + 1)) % n; y[1, i] = np.minimum(y[1, i], v)
    return y


def drive(sets, g):
    ok, t, v, w = p.run([(s + 1000. * int(g), capped(c)) for c in sets for s in SK])
    return np.where(ok, t[:, -1], 200.).reshape(-1, len(SK)), w.reshape(len(sets), len(SK), -1)


def report(g):
    l, w = drive([spots], g); print('  grip %d laps %s walls %s' % (g, l[0].round(2), w[0].sum(1).astype(int)), 'at', [(int(i * 50), int(w[0].sum(0)[i])) for i in np.flatnonzero(w[0].sum(0))], flush=True); return w[0]


for g in grips:
    given_up = []
    for _ in range(8):
        w = report(g); hits = [i for i in np.flatnonzero(w.sum(0)) if not any(abs(i - k) <= 3 for k in given_up)]
        if not hits or w.sum() <= 3: break   # a rare light touch is fine
        m = hits[int(np.argmax([w.sum(0)[i] for i in hits]))]
        while m - 1 in hits: m -= 1          # the first wall of the crash, not the bounces after it
        before = w[:, max(m - 1, 0):m + 6].sum()
        cand = [(m * 50. - back, l, v) for back in (200, 150, 100, 50, 0) for l in (45, 90) for v in (135, 128, 120, 112, 104, 95, 85, 75)]
        t, q = drive([spots + [c] for c in cand], g); wall = q.sum((1, 2)); score = t.mean(1) + .05 * wall; k = int(score.argmin())
        if q[k][:, max(m - 1, 0):m + 6].sum() < before * .5: spots.append(cand[k]); print('  at %d m: %s, walls %d -> %d, mean lap %.2f' % (m * 50, cand[k], w.sum(), wall[k], t[k].mean()), flush=True)
        else: given_up.append(m); print('  at %d m: nothing helps' % (m * 50), flush=True)
p.close(); set_spots([float(v) for s in spots for v in s]); print(tr, 'SPOTS', [tuple(float(v) for v in s) for s in spots])
