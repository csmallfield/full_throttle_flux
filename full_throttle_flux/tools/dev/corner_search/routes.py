"""Step 3, routes: routes.py <track> <alternates> <out>

Drives every alternate over full laps at 16 skill levels. Where the second way
through a zone is quicker it becomes the main line, and the old one the
alternate. Zone times alone flatter the alternates: always run this.
"""
import itertools, sys
from pool import *
tr,src,out=sys.argv[1:4]
path=line_path(tr)
z=np.load(work(src)); x=z['x']; n=x.shape[1]; b=load_line(path)
lo,hi=limits(b,x)
D=[np.clip(x+d,lo,hi)-x for d in z['d']]; S=[tuple(map(int,s)) for s in z['slots']]
SK=[1.0]+[round(.25+.05*i,3) for i in range(15)]; m=len(SK); pool=Pool(tr,path,20,'swap')
def ev(cs):
    ok,t,v,w=pool.run([(s,c) for c in cs for s in SK]); lap=np.where(ok,t[:,-1],200).reshape(-1,m); wl=w.sum(1).reshape(-1,m); return .3*lap[:,0]+.7*lap[:,1:].mean(1)+.02*wl.sum(1)*8/m,lap,wl
f,l,w=ev([x]+[x+d for d in D]); print('main: top %.3f mean %.3f walls %d'%(l[0,0],l[0].mean(),w[0].sum()))
for i,s in enumerate(S): print('zone %d %s: top %+.3f mean %+.3f walls %+d sep %.1f'%(s[0],'R' if s[1]>0 else 'L',l[i+1,0]-l[0,0],(l[i+1]-l[0]).mean(),w[i+1].sum()-w[0].sum(),z['sep'][i]))
zones=sorted({s[0] for s in S}); opts=[[None]+[i for i,s in enumerate(S) if s[0]==k and f[i+1]<f[0]+.05] for k in zones]
C=list(itertools.product(*opts))[:128]; f2,l2,w2=ev([x+sum((D[i] for i in c if i is not None),np.zeros((6,n))) for c in C]); i=int(f2.argmin()); best=C[i]
print('best combination',[S[j] for j in best if j is not None],'top %.3f mean %.3f walls %d'%(l2[i,0],l2[i].mean(),w2[i].sum())); nx=x+sum((D[j] for j in best if j is not None),np.zeros((6,n)))
# alternates of the new main: the old main where it was replaced, else the alternate that was not
sl=[];dd=[];sp=[]
for k,c in zip(zones,best):
    if c is not None: sl.append((k,-S[c][1])); dd.append(-D[c]); sp.append(z['sep'][c])
    for j,s in enumerate(S):
        if s[0]==k and j!=c: sl.append(s); dd.append(D[j]-(D[c] if c is not None else 0)); sp.append(z['sep'][j]+(z['sep'][c] if c is not None else 0))
f3,l3,w3=ev([nx]+[nx+d for d in dd])
np.savez(work(out),x=nx,laps=l3[0],walls=w3[0],slots=np.array(sl),d=np.stack(dd),sep=np.array(sp),loss=(l3[1:]-l3[0]).mean(1),wall=((w3[1:]-w3[0]).sum(1)*3/m).round())
for s,a,c,g in zip(sl,l3[1:],w3[1:],sp): print('  alternate zone %d %s: cost %+.3f walls %+d sep %.1f'%(s[0],'R' if s[1]>0 else 'L',(a-l3[0]).mean(),c.sum()-w3[0].sum(),g))
print('per skill',dict(zip(SK,zip(np.round(l3[0],2).tolist(),w3[0].astype(int).tolist())))); pool.close()
