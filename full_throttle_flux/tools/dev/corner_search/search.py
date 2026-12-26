"""Step 1, corner search: search.py <track> <minutes> <out> [start from] [seed]

Small random changes to line, speed and controls, tried in several corners at
once and judged by driven split times; a round's best combination is kept only
if whole laps at eight skill levels (moved a little every round) get better.
"""
import sys, time
from pool import *
T0=time.time(); tr,limit,tag=sys.argv[1],float(sys.argv[2]),sys.argv[3]
path=line_path(tr)
b=load_line(path); x=np.stack([b[k] for k in KEYS]).astype(np.float64); n=x.shape[1]
if len(sys.argv)>4: x=np.load(work(sys.argv[4]))['x']
log=open(f'{T}/{tag}.log','a')
def say(*a):
    s=' '.join(str(q) for q in a); print(s,flush=True); log.write(s+'\n'); log.flush()
rng=np.random.default_rng(int(sys.argv[5]) if len(sys.argv)>5 else 1)
W=20; pool=Pool(tr,path,W,tag); L=pool.L; ds=L/n; M=pool.marks
lo=np.stack([b['corridor_min']-1.5]+[np.full(n,v) for v in (25,0,.4,20,3)]); hi=np.stack([b['corridor_max']+1.5]+[np.full(n,v) for v in (TOP+5,1,1.2,LOOK,12)])
lo[0]=np.minimum(lo[0],x[0]); hi[0]=np.maximum(hi[0],x[0])
# segments: one per corner, cut at the fastest point between speed minima
sm=np.convolve(np.r_[x[1],x[1],x[1]],np.ones(9)/9,'same')[n:2*n]; g=int(150/ds); mins=[]
for i in np.argsort(sm):
    if sm[i]>TOP-4: break
    if all(min(abs(i-m),n-abs(i-m))>g for m in mins): mins.append(int(i))
mins.sort(); cuts=[0]
for a,c in zip(mins,mins[1:]):
    r=sm[a:c+1]; top=np.flatnonzero(r>=r.max()-.5)
    if r.max()-max(sm[a],sm[c])>2: cuts.append(a+int(top.mean()))
cuts=[c for i,c in enumerate(cuts) if i==0 or c-cuts[i-1]>100/ds]+[n]
segs=[(a,c) for a,c in zip(cuts,cuts[1:])]; K=len(segs)
mk=[min(M-1,int(round(a*ds/50))) for a,_ in segs]+[M-1]
say(f'== {tr} n {n} ds {ds:.2f} segments',[(int(a*ds),int(c*ds)) for a,c in segs])
pos=np.arange(n)
def bump(c,h):
    d=(pos-c+n/2)%n-n/2; return np.where(np.abs(d)<h,.5+.5*np.cos(np.pi*np.clip(d/h,-1,1)),0)
STEP=np.array([1.2,6,.3,.12,8,1.5]); sig=np.ones(K); hist=[[] for _ in range(K)]
def proposal(k):
    if hist[k] and rng.random()<.12: return hist[k][-1]*rng.uniform(.3,1.5)
    a,c=segs[k]; d=np.zeros((6,n)); w=np.clip(TOP+1-x[1,a:c],1,None); w=w/w.sum()
    for _ in range(rng.integers(1,4)):
        ch=rng.choice(6,p=[.38,.32,.1,.08,.07,.05]); ce=a+rng.choice(c-a,p=w)-rng.exponential(35)/ds
        d[ch]+=bump(ce,np.exp(rng.uniform(np.log(18),np.log(130)))/ds)*rng.normal()*STEP[ch]*sig[k]
    return d
fix=lambda y:np.clip(y,lo,hi)
SK=[1.0,.9,.8,.7,.6,.5,.4,.3]; SW=np.array([.3]+[.1]*7); WP=.02
def full(cands):
    ok,t,v,w=pool.run([(s,c) for c in cands for s in SK]); q=len(cands); m=len(SK)
    lap=np.where(ok,t[:,-1],200).reshape(q,m); wl=w.sum(1).reshape(q,m)
    return lap@SW+WP*wl.sum(1),lap,wl
f,l,wl=full([x]); best=f[0]; say('start score %.3f'%best,'laps',np.round(l[0],3),'walls',wl[0])
gen=0
while time.time()-T0<limit*60:
    gen+=1; SK=[1.0]+[float(np.clip(z+rng.uniform(-.05,.05),.25,.97)) for z in (.9,.8,.7,.6,.5,.4,.3)]; lowsk=float(rng.uniform(.3,.9)); Q=80; use=[]; cands=[]
    for q in range(Q):
        d={}
        for k in rng.permutation(K):
            if (k-1)%K not in d and (k+1)%K not in d: d[int(k)]=proposal(int(k))
        use.append(d); cands.append(fix(x+sum(d.values())))
    cands.append(x); ok,t,v,w=pool.run([(s,c) for c in cands for s in (1.0,lowsk)])
    ok=ok.reshape(-1,2); t=t.reshape(Q+1,2,M); v=v.reshape(Q+1,2,M); w=w.reshape(Q+1,2,M)
    win=[[] for _ in range(K)]
    for q in range(Q):
        for k,dd in use[q].items():
            a=mk[k]; e=mk[min(k+2,K)]
            if min(t[q,0,e],t[q,1,e])<=0: continue
            g=((t[Q,:,e]-t[Q,:,a])-(t[q,:,e]-t[q,:,a])).mean()-WP*2*(w[q,:,a:e+1].sum()-w[Q,:,a:e+1].sum())/2+.02*(v[q,:,e]-v[Q,:,e]).mean()
            if g>.003: win[k].append((g,dd))
    for k in range(K):
        win[k].sort(key=lambda z:-z[0]); win[k]=win[k][:3]; sig[k]=np.clip(sig[k]*(1.12 if len(win[k])>=3 else .93),.12,1.6)
    if not any(win): say(f'gen {gen} nothing'); continue
    combos=[]; picks=[]
    for q in range(40):
        pk={}
        for k in range(K):
            if not win[k]: continue
            if q==0: pk[k]=(0,1.)
            elif q==1: pk[k]=(0,.6)
            elif rng.random()<(.25+.6*(q%4)/3): pk[k]=(min(int(rng.exponential(.8)),len(win[k])-1),rng.choice([.6,1.,1.3]))
        combos.append(fix(x+sum((win[k][j][1]*s for k,(j,s) in pk.items()),np.zeros((6,n))))); picks.append(pk)
    f,l,wl=full(combos+[x]); best=f[-1]; f=f[:-1]; i=int(f.argmin()); acc=f[i]<best-.001
    if acc:
        best=f[i]; x=combos[i]
        for k,(j,s) in picks[i].items(): hist[k].append(win[k][j][1]*s)
        np.savez(work(tag),x=x,best=best,laps=l[i],walls=wl[i])
    say(f'gen {gen} {(time.time()-T0)/60:.0f}m wins {sum(map(bool,win))}/{K}','ACCEPT %d corners'%len(picks[i]) if acc else 'reject','score %.3f'%best,'laps',np.round(l[i],3),'walls',wl[i].astype(int),'sig %.2f'%sig.mean())
say('done %.3f'%best); pool.close()
