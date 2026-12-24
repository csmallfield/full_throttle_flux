"""Step 5, export: export.py <track> <line> <out.tres>

Writes the line and its usable alternates as a trained-line resource. Give the
file in resources/ai_data as <out.tres> to put it in the game.
"""
import json, sys
from pool import *
tr,src,out=sys.argv[1:4]; z=np.load(work(src)); x=z['x']; n=x.shape[1]; b=load_line(line_path(tr)); lo,hi=limits(b,x); alt=f'{T}/{src}.json'; raw=f'{T}/{src}.raw'
o=dict(starts=[],zones=[],sides=[],costs=[],deltas=[])
for i,(k,s) in enumerate(z['slots'] if 'slots' in z else []):
    keep=z['sep'][i]>=4.2 and z['loss'][i]<=.35 and z['wall'][i]<=10
    d=np.clip(x+z['d'][i],lo,hi)-x; u=np.flatnonzero(np.abs(d).max(0)>1e-4)
    print('zone',k,'side',s,'loss %.3f sep %.1f wall %d'%(z['loss'][i],z['sep'][i],z['wall'][i]),'KEEP' if keep else 'drop','range %d-%d m'%(u[0]*3,u[-1]*3))
    if keep:
        o['starts'].append(int(u[0])); o['zones'].append(int(k)); o['sides'].append(int(s)); o['costs'].append(round(float(z['loss'][i]),4)); o['deltas'].append([round(float(q),4) for q in d[:,u[0]:u[-1]+1].ravel()])
json.dump(o,open(alt,'w'))

x.astype(np.float32).tofile(raw)
print('\n'.join(l for l in godot('line_io.gd',CS_JOB='export',CS_TRACK=tr,CS_IN=raw,CS_ALT=alt,CS_LAP='%.3f'%z['laps'][0],CS_OUT=os.path.abspath(out).replace('\\','/')).splitlines() if 'EXPORT' in l or 'SCRIPT ERROR' in l))
