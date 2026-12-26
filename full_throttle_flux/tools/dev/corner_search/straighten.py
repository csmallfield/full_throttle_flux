"""Step 4, straighten: straighten.py <track> <line> <out>

The search leaves small wiggles where the line is flat out: they cost no time,
but the AI only uses its slipstream where the line ahead is nearly straight.
Straightens it piece by piece and keeps the pieces that are free.
"""
import sys
from pool import *
tr,src,out=sys.argv[1:4]
path=line_path(tr); z=dict(np.load(work(src))); x=z['x']; n=x.shape[1]; b=load_line(path)
g=f'{T}/geo_{tr}_{n}.raw'
if not os.path.exists(g): godot('line_io.gd',CS_JOB='geometry',CS_TRACK=tr,CS_N=str(n),CS_OUT=g)
G=np.fromfile(g,np.float32).reshape(n,6).astype(float); C,R=G[:,:3],G[:,3:]; ds=float(np.linalg.norm(np.roll(C,-1,0)-C,axis=1).mean())
I=np.arange(n); A=np.zeros((n,n)); d2=lambda M:np.roll(M,-1,0)-2*M+np.roll(M,1,0)
for o,s in((1,1),(0,-2),(-1,1)): A[I,(I+o)%n]+=s*(R[I]*R[(I+o)%n]).sum(1)
c0=(R*d2(C)).sum(1); AA=A.T@A
slow=np.convolve(np.r_[x[1],x[1],x[1]],np.ones(9)/9,'same')[n:2*n]<TOP-3
near=np.array([slow[(i+np.arange(-13,8))%n].any() for i in range(n)])   # 40 m into and 20 m out of a slow part stay as searched
wt=np.convolve(np.r_[near,near,near].astype(float),np.ones(15)/15,'same')[n:2*n]
lo=np.minimum(b['corridor_min'],x[0]); hi=np.maximum(b['corridor_max'],x[0])
def piece(y,c,half,length):   # straighten y within +-half samples of c, everything else fixed
    d=np.abs((I-c+n/2)%n-n/2); w=np.where(d<half,(ds/length)**4,1e3); r=np.flatnonzero(d<half+30); r=r[np.argsort((r-c+n/2)%n)]
    H=AA[np.ix_(r,r)]; q=np.setdiff1d(I,r); g=-(A.T@c0)[r]-AA[np.ix_(r,q)]@y[0][q]
    o=y.copy(); o[0,r]=np.clip(np.linalg.solve(H+np.diag(w[r]),w[r]*y[0,r]+g),lo[r],hi[r]); return o
def tow(y):
    p=C+R*y[0][:,None]; a=p-np.roll(p,1,0); c=np.roll(p,-1,0)-p; k=np.arccos(np.clip((a*c).sum(1)/np.linalg.norm(a,axis=1)/np.linalg.norm(c,axis=1),-1,1))/ds
    k=np.convolve(np.r_[k[-2:],k,k[:2]],np.ones(5)/5,'valid'); t=(y[1]>=TOP*.985)&(np.array([k[(i+np.arange(41))%n].max() for i in range(n)])<=.005)
    runs=np.diff(np.flatnonzero(np.diff(np.r_[0,t.astype(int),0])))[::2]; return 100*t.mean(),int(runs.max()*ds) if len(runs) else 0

base=np.stack([b[k] for k in KEYS]); print('game line now: tow %.0f%% longest %d m'%tow(base),flush=True)
FULL=[1.0]+[round(.25+.05*i,3) for i in range(15)]; pool=Pool(tr,path,20,'smooth'); rng=np.random.default_rng(5)
def ev(Y,sk):
    ok,t,v,w=pool.run([(s,y) for y in Y for s in sk]); lap=np.where(ok,t[:,-1],200).reshape(-1,len(sk)); wl=w.sum(1).reshape(-1,len(sk)); return .3*lap[:,0]+.7*lap[:,1:].mean(1)+.16*wl.mean(1),lap,wl
def rough(y): return float(np.clip(np.abs(A@y[0]+c0)/ds**2-.003,0,None)[y[1]>=TOP*.985].sum())
y=x.copy(); f0,l0,w0=ev([y],FULL); start=f0[0]; print('start top %.3f mean %.3f walls %d tow %.0f%% longest %d m'%(l0[0,0],l0[0].mean(),w0[0].sum(),*tow(y)),flush=True)
for it in range(7):
    half=[14,22,35,14,22,50,16][it]; L=[25,40,60,40,60,60,30][it]; sk=[1.0]+[float(rng.uniform(a,a+.2)) for a in (.7,.5,.3)]
    cs=[int(c) for c in np.arange(rng.integers(half),n,half) if y[1,int(c)]>=TOP-8]; Y=[piece(y,c,half,L) for c in cs]; keep=[(c,q) for c,q in zip(cs,Y) if rough(q)<rough(y)-.002]
    if not keep: continue
    f,l,w=ev([y]+[q for c,q in keep],sk); d=f[1:]-f[0]; order=[q for q in np.argsort(d) if d[q]<.012]
    if not order: print('round',it,'nothing free'); continue
    T=[]
    for fr in (.25,.5,.75,1.):
        o=y.copy()
        for q in order[:max(1,int(len(order)*fr))]: o=piece(o,keep[q][0],half,L)
        T.append(o)
    f,l,w=ev([y]+T,FULL); ok=[i for i in range(1,5) if f[i]<min(f[0]+.04,start+.12)]
    if ok: i=max(ok,key=lambda i:tow(T[i-1])[0]-60*(f[i]-f[0])); y=T[i-1]
    else: i=0
    print('round %d: %d of %d pieces free, took set %d: top %.3f mean %.3f walls %d tow %.0f%% longest %d m'%(it,len(order),len(keep),i,l[i,0],l[i].mean(),w[i].sum(),*tow(y)),flush=True)
    z.update(x=y,laps=l[i],walls=w[i]); np.savez(work(out),**z)
pool.close(); print('done')
