"""Medium and Easy: levels.py <track> [grip,grip,...]

Solo laps of the ship's trained line at a range of corner grip limits
(ShipProfile.ai_medium_corner_grip / ai_easy_corner_grip), at the top and
bottom skill of each level. Run it once Hard is final; pick the grips from the
circuit with human laps, then check the others.
"""
import sys
from pool import *
SKILLS = [.95, .85, .75, .65, .55]    # Medium races at .75-.95, Easy at .65-.85, both +- form
tr = sys.argv[1]
grips = [float(g) for g in sys.argv[2].split(',')] if len(sys.argv) > 2 else [400, 340, 290, 250, 215, 185, 160, 138, 118, 100]
b = load_line(line_path(tr)); x = np.stack([b[k] for k in KEYS])
runs = [(s + 1000. * int(g), x) for g in [0] + grips for s in ([1.] + SKILLS)]
p = Pool(tr, line_path(tr), 16, 'levels'); ok, t, v, w = p.run(runs); p.close()
lap = np.where(ok, t[:, -1], np.nan).reshape(-1, 6); wall = w.sum(1).reshape(-1, 6)
print(tr, SHIP, 'laps (wall ticks) at skill', [1.] + SKILLS)
for g, l, q in zip(['hard'] + grips, lap, wall):
    print('%5s ' % (g if g == 'hard' else int(g)) + '  '.join('%.2f(%d)' % a for a in zip(l, q)) + '   x%.3f' % (l[1] / lap[0, 0]))
