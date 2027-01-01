# pops.py <exe> <tag> <a|b|c|low|climb>: flies six 20 s stretches at 10 fps (low passes: 5 s at 40) and reports patches that change suddenly (run from the project folder)
import subprocess,sys,os,glob,numpy as np
from PIL import Image
exe,tag=sys.argv[1],sys.argv[2]; jobs={"a":[(3,40),(7,60),(11,200),(42,250),(29,70),(13,20)],"b":list(zip(range(101,107),range(20,700,115))),"c":list(zip(range(107,113),range(710,1400,115))),"climb":[(1,325),(6,300),(42,70),(8,232),(12,192),(45,190)],"low":[(1,300),(6,275),(42,45),(8,200),(12,165),(45,160)]}[sys.argv[3]]
os.makedirs(f'shots/seq_{tag}',exist_ok=True); N=200
fps='40' if sys.argv[3]in("low","climb") else '10'        # close walls move a lot between frames
ps=[subprocess.Popen([exe,'/seq',str(s),str(t),str(N),fps,f'shots/seq_{tag}/{s}_']) for s,t in jobs]
for p in ps: p.wait()
tot=0; worst=[]
for s,t in jobs:
    F=np.stack([np.asarray(Image.open(f'shots/seq_{tag}/{s}_{i:04d}.png').convert('L').resize((43,18),Image.BOX),dtype=np.float32) for i in range(N)])
    for i in range(2,N-3):
        d=abs(F[i]-F[i-1]); base=np.maximum(abs(F[i-1]-F[i-2]),abs(F[i+1]-F[i]))     # a pop is a one-frame step
        hit=(d>14)&(d>3.5*base+4); k=int(hit.sum())
        if k>=3: tot+=1; y,x=np.argwhere(hit).mean(0); worst.append((k,s,i,int(x*20),int(y*20)))
worst.sort(reverse=True); print(tag,'frames with a sudden change:',tot,'of',len(jobs)*N); print(worst[:6])
