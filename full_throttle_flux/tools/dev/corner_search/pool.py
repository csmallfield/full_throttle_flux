"""Shared by the corner search steps: line files, and a pool of headless games
that drive batches of solo laps (worker.gd).

Environment: GODOT (path to the Godot 4 console executable, required),
CORNER_WORK (folder for intermediate results, default <temp>/ftf_corner),
CORNER_SHIP (ship id, default default_racer).
"""
import os, re, shutil, struct, subprocess, sys, tempfile, time
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
P = os.path.abspath(HERE + '/../../..').replace('\\', '/')          # the Godot project
G = os.environ.get('GODOT', '')
T = os.environ.get('CORNER_WORK', os.path.join(tempfile.gettempdir(), 'ftf_corner')).replace('\\', '/')
os.makedirs(T, exist_ok=True)
if not os.path.isfile(G):
    sys.exit('Set GODOT to the Godot 4 console executable.')


SHIP = os.environ.get('CORNER_SHIP', 'default_racer')
_m = re.search(r'^max_speed = ([\d.]+)', open(f'{P}/resources/ships/{SHIP}.tres').read(), re.M)
TOP = float(_m[1]) if _m else 120.0    # flat out; the speed thresholds below are relative to it
LOOK = max(65.0, .46 * TOP)            # longest steering lookahead (m); a faster ship needs more


def line_path(track): return f'{P}/resources/ai_data/{track}_{SHIP}_trained_line.tres'
LOW = getattr(subprocess, 'BELOW_NORMAL_PRIORITY_CLASS', 0)   # the PC stays usable during a search
def work(name): return f'{T}/{name}.npz'


def godot(script, wait=300, **env):
    """Run one of the .gd files here to its end; returns what it printed."""
    r = subprocess.run([G, '--headless', '--fixed-fps', '60', '--path', P, '-s', HERE + '/boot.gd'],
                       env=dict(os.environ, CS_SCRIPT=script, CS_SHIP=SHIP, **env), capture_output=True, text=True,
                       errors='replace', timeout=wait)
    return r.stdout


def limits(b, x):
    """Lowest and highest value of each channel; the line stays in its corridor."""
    n = x.shape[1]
    lo = np.stack([np.minimum(b['corridor_min'], x[0])] + [np.full(n, v) for v in (25, 0, .4, 20, 3)])
    hi = np.stack([np.maximum(b['corridor_max'], x[0])] + [np.full(n, v) for v in (TOP + 5, 1, 1.2, LOOK, 12)])
    return lo, hi


KEYS=['lateral_offsets','target_speeds','style_airbrake','style_reserve','style_lookahead','style_sensitivity']
def load_line(path):
    s=open(path).read()
    f=lambda k:np.array([float(x) for x in re.search(r'^'+k+r' = PackedFloat32Array\((.*?)\)',s,re.S|re.M)[1].split(',')],np.float32)
    return {k:f(k) for k in KEYS+['corridor_min','corridor_max','curvatures']}
class Pool:
    def __init__(s,track,line,n,tag):
        s.dir=f'{T}/{tag}_{int(time.time())}'; shutil.rmtree(s.dir,ignore_errors=True); os.makedirs(s.dir); s.n=n; s.p=[]
        for i in range(n):
            e=dict(os.environ,CS_SCRIPT='worker.gd',CS_SHIP=SHIP,CS_DIR=s.dir,CS_ID=f'w{i}',CS_TRACK=track,CS_LINE=line,FTF_FX='0')
            s.p.append(subprocess.Popen([G,'--headless','--fixed-fps','60','--path',P,'-s',HERE+'/boot.gd'],env=e,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,creationflags=LOW))
        for i in range(n): s._wait(f'{s.dir}/w{i}.ready',i,180)
        time.sleep(.2); s.L=struct.unpack('f',open(f'{s.dir}/w0.ready','rb').read())[0]; s.marks=int(s.L/50)+1
    def _wait(s,p,i,lim):
        t=time.time()
        while not os.path.exists(p):
            if s.p[i].poll() is not None: raise RuntimeError(f'worker {i} died, code {s.p[i].poll()}, {s.dir}')
            if time.time()-t>lim: raise RuntimeError(f'worker {i} timeout')
            time.sleep(.01)
    def run(s,runs):  # [(skill, 6xN array)] -> ok[], t[], v[], w[]
        idx=[list(range(i,len(runs),s.n)) for i in range(s.n)]
        for i,ix in enumerate(idx):
            if not ix: continue
            b=struct.pack('i',len(ix))+b''.join(struct.pack('f',runs[j][0])+runs[j][1].astype(np.float32).tobytes() for j in ix)
            open(f'{s.dir}/w{i}.jt','wb').write(b); os.replace(f'{s.dir}/w{i}.jt',f'{s.dir}/w{i}.job')
        out=np.zeros((len(runs),1+3*s.marks),np.float32)
        for i,ix in enumerate(idx):
            if not ix: continue
            p=f'{s.dir}/w{i}.res'; s._wait(p,i,400)
            for k in range(50):
                try: b=open(p,'rb').read(); os.remove(p); break
                except PermissionError: time.sleep(.02)
            out[ix]=np.frombuffer(b,np.float32).reshape(len(ix),-1)
        m=s.marks; ok=out[:,0]>0; t=out[:,1:1+m]; return ok,t-t[:,:1],out[:,1+m:1+2*m],out[:,1+2*m:]
    def close(s):
        for i in range(s.n): open(f'{s.dir}/w{i}.quit','w').close()
        for p in s.p:
            try: p.wait(20)
            except Exception: p.kill()
