"""Step 2, alternates: alternates.py <track> <line> <minutes> <out> [workers] [candidates]

For every braking zone and side: the fastest way through that stays a
pass-width (4.6 m) off the main line up to the slowest point.
"""
import sys, time
from pool import *
T0=time.time(); tr,base,limit,tag=sys.argv[1],sys.argv[2],float(sys.argv[3]),sys.argv[4]
W=int(sys.argv[5]) if len(sys.argv)>5 else 20; Q=int(sys.argv[6]) if len(sys.argv)>6 else 80
path=line_path(tr)
b=load_line(path); x=np.load(work(base))['x']; n=x.shape[1]
log=open(f'{T}/{tag}.log','a')
def say(*a):
    s=' '.join(str(q) for q in a); print(s,flush=True); log.write(s+'\n'); log.flush()
rng=np.random.default_rng(1); pool=Pool(tr,path,W,tag); ds=pool.L/n; M=pool.marks; PASS=4.6
lo,hi=limits(b,x)
sm=np.convolve(np.r_[x[1],x[1],x[1]],np.ones(9)/9,'same')[n:2*n]; slow=sm<TOP-4
Z=[]; i=0
while i<n:
    if slow[i]:
        j=i
        while j<n and slow[j]: j+=1
        if Z and (i-Z[-1][1])*ds<60: Z[-1][1]=j
        else: Z.append([i,j])
        i=j
    else: i+=1
Z=[z for z in Z if (z[1]-z[0])*ds>25]; K=len(Z); pos=np.arange(n)
def bump(c,h):
    d=(pos-c+n/2)%n-n/2; return np.where(np.abs(d)<h,.5+.5*np.cos(np.pi*np.clip(d/h,-1,1)),0)
def plateau(a,c,r):
    e=np.maximum(np.maximum(a-pos,pos-c),0); return np.where(e<r,.5+.5*np.cos(np.pi*np.clip(e/r,0,1)),0)
fix=lambda y:np.clip(y,lo,hi)
core=[np.arange(max(0,int(a-40/ds)),a+int(sm[a:c].argmin())+1) for a,c in Z]   # braking up to the slowest point: where a pass is made
slots=[(k,s) for k in range(K) for s in (-1,1)]; best={}; D={}; sig={}
room={(k,s):float(np.mean(np.clip(s*((hi if s>0 else lo)[0,core[k]]-x[0,core[k]]),0,None))) for k,s in slots}
slots=[z for z in slots if room[z]>=2.5]
for k,s in slots:
    a,c=Z[k]; d=np.zeros((6,n)); d[0]=s*5.5*plateau(core[k][0],core[k][-1],90/ds); d[1]=-6*plateau(a,c,40/ds); D[k,s]=d; best[k,s]=1e9; sig[k,s]=1.
say(f'== {tr} zones',[(int(a*ds),int(c*ds)) for a,c in Z],'usable sides',[(k,s,round(room[k,s],1)) for k,s in slots])
SK=[1.0,.75,.5]; m=len(SK); STEP=np.array([1.2,6,.3,.12,8,1.5])
sep=lambda y,k,s:float(np.mean(np.clip(s*(y[0,core[k]]-x[0,core[k]]),0,PASS)))
span=lambda k:(max(0,int((core[k][0]*ds-100)/50)),min(M-1,int(np.ceil((Z[k][1]*ds+250)/50))))
info={}; gen=0
while gen==0 or time.time()-T0<limit*60:
    gen+=1; use=[]; C=[x]
    for q in range(Q):
        pk={}
        for z in rng.permutation(len(slots)):
            k,s=slots[z]
            if any(abs(k-j)<=1 for j in pk): continue
            d=D[k,s].copy()
            if best[k,s]<1e9 or rng.random()<.7:
                a,c=core[k][0]-int(60/ds),Z[k][1]
                for _ in range(rng.integers(1,4)):
                    ch=rng.choice(6,p=[.38,.34,.1,.08,.06,.04]); d[ch]+=bump(rng.integers(a,c),np.exp(rng.uniform(np.log(18),np.log(110)))/ds)*rng.normal()*STEP[ch]*sig[k,s]
            pk[k]=(s,d)
        use.append(pk); C.append(fix(x+sum(d for s,d in pk.values())))
    ok,t,v,w=pool.run([(s,c) for c in C for s in SK]); t=t.reshape(-1,m,M); v=v.reshape(-1,m,M); w=w.reshape(-1,m,M); imp=set()
    for q in range(Q):
        for k,(s,d) in use[q].items():
            a,e=span(k)
            if t[q+1,:,e].min()<=0: continue
            loss=((t[q+1,:,e]-t[q+1,:,a])-(t[0,:,e]-t[0,:,a])); wall=w[q+1,:,a:e+1].sum()-w[0,:,a:e+1].sum(); sp=sep(C[q+1],k,s)
            f=loss.mean()+.02*max(wall,0)+.25*max(PASS-.3-sp,0)-.02*(v[q+1,:,e]-v[0,:,e]).mean()
            if f<best[k,s]-.001: best[k,s]=f; D[k,s]=d; info[k,s]=(loss,int(wall),sp); imp.add((k,s))
    for z in slots: sig[z]=np.clip(sig[z]*(1.1 if z in imp else .95),.15,1.5)
    np.savez(work(tag),x=x,zones=np.array(Z),slots=np.array(slots),d=np.stack([D[z] for z in slots]),sep=np.array([info[z][2] if z in info else 0 for z in slots]),loss=np.array([info[z][0].mean() if z in info else 9 for z in slots]),wall=np.array([info[z][1] if z in info else 0 for z in slots]))
    say(f'gen {gen} {(time.time()-T0)/60:.0f}m improved {len(imp)}/{len(slots)}',' '.join('%d%s:%+.2fs/%.1fm/w%d'%(k,'R' if s>0 else 'L',info[k,s][0].mean(),info[k,s][2],info[k,s][1]) if (k,s) in info else f'{k}?' for k,s in slots))
pool.close(); say('done')
