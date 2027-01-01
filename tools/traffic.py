# Mirrors the street traffic block of splat.hlsl and checks every pair of vehicles for overlap.
import numpy as np, itertools
HALF,LAG,KERB,MAXLAG,RAMP,GAP,STOP,Q,P=18,.8,1.4,4.6,4,10,6,4,96
rx=lambda i: 0. if i%64==33 else 19. if i%4==0 else 7.
rz=lambda j: 12. if j%5==0 else 6.
sx=lambda i: 13. if i%64==33 else rx(i)
lc=lambda h: 4 if h>15 else 3 if h>10 else 1
off=lambda h,l:(l+.5)/lc(h)*(h-3)
def leg(u,lag,kind):
    D=HALF-MAXLAG; x=max(u-lag,0)
    if kind==1:
        v=1/(HALF-lag-RAMP/2); return .5*v/RAMP*x*x if x<RAMP else v*(x-RAMP/2)
    if kind==2:
        t=u/HALF; return HALF/(HALF-lag-RAMP/2)*t*(1-t)**2+t*t*(3-2*t)
    x=min(x,D); v=1/(D-RAMP)
    return .5*v/RAMP*x*x if x<RAMP else v*(x-RAMP/2) if x<D-RAMP else 1-.5*v/RAMP*(D-x)**2
def turn(u,own,into,nxt):
    R,T1,T2,A=8,5.2,12,1.15; o1=off(own,lc(own)-1); o2=off(into,lc(into)-1)
    L1=into+STOP-o2-R; arc=R*np.pi/2; L2=P-nxt-STOP-o1-R; s1=.5*A*T1*T1; D=L1+arc+L2-s1; assert L1>=0
    if u<T1: s=.5*A*u*u
    else: x=min((u-T1)/T2,1); s=s1+D*(A*T1*T2/D*x*(1-x)**2+x*x*(3-2*x))
    if s<L1: return (-into-STOP+s,o1),(1,0)
    if s<L1+arc: a=(s-L1)/R; return (-o2-R+R*np.sin(a),o1+R-R*np.cos(a)),(np.cos(a),np.sin(a))
    return (-o2,o1+R+s-L1-arc),(0,1)
def scene(n,u,I,J):      # -> id, x, z, dirx, dirz, length
    out=[]
    for alongZ in(1,0):
        for line in(I if alongZ else J):
            if alongZ and line%64==33: continue
            hf=rx(line) if alongZ else rz(line)
            for k in(range(J[0]-1,J[-1]+2) if alongZ else range(I[0]-1,I[-1]+2)):
                if (line+k+n)%2!=(0 if alongZ else 1): continue
                for sd in(-1,1):
                    k2=k+sd; h=rz if alongZ else sx; kd=0 if alongZ else 1 if k2%64==33 else 2 if k%64==33 else 0
                    for l in range(lc(hf)):
                        kb=l==lc(hf)-1
                        for q in range(Q):
                            sp=q+kb; a=k*P-sd*(h(k)+STOP+sp*GAP); b=k2*P-sd*(h(k2)+STOP+sp*GAP)
                            s=a+(b-a)*leg(u,LAG*sp+KERB*kb,kd); o=off(hf,l)*(-sd if alongZ else sd)
                            i=('s',alongZ,line,k-sd*n,sd,l,q); L=7.8
                            out.append((i,line*P+o,s,0,sd,L) if alongZ else (i,s,line*P+o,sd,0,L))
    for i,j in itertools.product(I,J):
        if i%64 in(32,33): continue
        par=(i+j)&1; mv=(n+par)%2==0; m=(n+par)>>1; X0,X1,Z0,Z1=rx(i),rx(i+1),rz(j),rz(j+1)
        for c,(w,F) in enumerate([((X1,Z1,X0),(0,1)),((Z1,X0,Z0),(-1,0)),((X0,Z0,X1),(0,-1)),((Z0,X1,Z1),(1,0))]):
            (f,r),(hf_,hr)=turn(u if mv else HALF,*w); R=(-F[1],F[0])
            out.append((('t',i,j,(c-m)%4),(i+(c in(0,3)))*P+F[0]*f+R[0]*r,(j+(c<2))*P+F[1]*f+R[1]*r,F[0]*hf_+R[0]*hr,F[1]*hf_+R[1]*hr,5.6))
    return out
def people(n,u,I,J):     # crossings, as in life.hlsl: x, z of everyone on the road or waiting midway
    out=[]
    for i,j in itertools.product(I,J):
        lo=(rx(i),rz(j)); hi=(P-rx(i+1),P-rz(j+1))
        for c in range(4):
            over=c<2; end=c&1; a,b=i+(over and end),j+((not over) and end)
            if a%64 in(32,33,34) or i%64 in(32,33): continue
            h=lo[1] if over else lo[0]; side=(hi[0]-1.05 if end else lo[0]+1.05) if over else (hi[1]-1.05 if end else lo[1]+1.05)
            qs=(1 if end else -1) if over else (-1 if end else 1); go=(n+a+b+(not over))%2==0; wide=h>15
            for stage in range(2 if wide else 1):
                for who in(0,.5,1):
                    if go:
                        w=h if wide else 2*h; v=max(1.45,w/12.6); t0=1.5 if wide else 3.5 if h>10 else 4.5; d=min(max((u-t0-.9*who)*v,0),w)+(h if stage else 0)
                    elif stage: d=h
                    else: continue
                    z=qs*(h+.35)-qs*(d+.7*min(max(d/h*.5,0),1))
                    for al in(-.45,.45):
                        q=(side+al,z) if over else (z,side+al); out.append((i*P+q[0],j*P+q[1],1,0,.5))
    return out
def gap(A,B):            # separation of two oriented boxes (negative = overlap)
    best=np.full(len(A),-1e9); d=B[:,:2]-A[:,:2]
    for S in(A,B):
        for ax in(S[:,2:4],np.stack([-S[:,3],S[:,2]],1)):
            e=sum(V[:,4]/2*abs((ax*V[:,2:4]).sum(1))+.95*abs(ax[:,0]*-V[:,3]+ax[:,1]*V[:,2]) for V in(A,B))
            best=np.maximum(best,abs((d*ax).sum(1))-e)
    return best
worst={}; prev={}; prevv={}; amax=vmax=jump=0; dt=.1
for name,I,J in[('city',range(3,6),range(4,7)),('avenue x boulevard',range(7,10),range(9,11)),('river bridge',range(31,35),range(4,6))]:
    prev.clear(); prevv.clear(); mn=(9e9,); foot=(9e9,)
    for n in range(4):
        for u in np.arange(0,HALF-1e-9,dt):
            sc=scene(n,u,I,J); M=np.array([c[1:] for c in sc]); ix,jx=np.triu_indices(len(M),1)
            near=np.hypot(*(M[ix,:2]-M[jx,:2]).T)<12; ix,jx=ix[near],jx[near]
            if len(ix):
                gp=gap(M[ix],M[jx]); w=gp.argmin()
                if gp[w]<mn[0]: mn=(round(gp[w],2),n,round(u,1),sc[ix[w]][0],sc[jx[w]][0])
            W=np.array(people(n,u,I,J))
            if len(W):
                a_,b_=np.nonzero(np.hypot(W[:,None,0]-M[None,:,0],W[:,None,1]-M[None,:,1])<7)
                if len(a_):
                    d=M[b_,:2]-W[a_,:2]; f=M[b_,2:4]; x=abs((d*f).sum(1))-M[b_,4]/2; y=abs(d[:,0]*-f[:,1]+d[:,1]*f[:,0])-.95
                    g=np.where((x>0)&(y>0),np.hypot(np.maximum(x,0),np.maximum(y,0)),np.maximum(x,y))-.25; w=g.argmin()
                    if g[w]<foot[0]: foot=(round(float(g[w]),2),n,round(float(u),1),tuple(np.round(W[a_[w],:2],1)),sc[b_[w]][0])
            for c in sc:
                x=np.array(c[1:3])
                if c[0] in prev:
                    v=(x-prev[c[0]])/dt; s=np.hypot(*v); jump=max(jump,s*dt); vmax=max(vmax,s)
                    if c[0] in prevv: amax=max(amax,np.hypot(*(v-prevv[c[0]]))/dt)
                    prevv[c[0]]=v
                prev[c[0]]=x
    print(f'{name}: tightest gap {mn}'); print(f'   people to vehicles: {foot}')
print(f'top speed {vmax*3.6:.0f} km/h, peak acceleration {amax:.1f} m/s2, largest move per {dt}s {jump:.2f} m')
