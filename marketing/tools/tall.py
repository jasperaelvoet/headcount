import sys
from PIL import Image, ImageFilter
import numpy as np
TOP,BOT=int(sys.argv[1]),int(sys.argv[2])
im=Image.open("../photo/pano.jpg").convert("RGB"); a=np.asarray(im).astype(np.float32); h,w,_=a.shape
H=TOP+h+BOT; rng=np.random.default_rng(7)
strip=a[:36].mean(axis=0); k=301; pad=np.pad(strip,((k//2,k//2),(0,0)),mode="edge"); ker=np.ones(k)/k
smooth=np.stack([np.convolve(pad[:,c],ker,mode="valid") for c in range(3)],axis=1)
grain=a[:60]-np.asarray(im.crop((0,0,w,60)).filter(ImageFilter.GaussianBlur(6))).astype(np.float32)
reps=int(np.ceil(TOP/60))+1
tex=np.concatenate([grain[::(1 if i%2==0 else -1)] for i in range(reps)],axis=0)[:TOP]; tex=np.roll(tex,977,axis=1)*0.9
yy=np.linspace(1,0,TOP)[:,None,None]
top=smooth[None,:,:]*(1-0.10*yy)+tex+rng.normal(0,0.6,(TOP,w,1))
a2=a.copy(); fade=260; f=np.linspace(0,1,fade)[:,None,None]**1.6; floor=np.array([26,25,24],np.float32)
a2[h-fade:]=a2[h-fade:]*(1-f)+floor*f
bot=np.ones((BOT,w,3),np.float32)*floor+rng.normal(0,1.0,(BOT,w,1))
o=Image.fromarray(np.concatenate([top,a2,bot],axis=0).clip(0,255).astype(np.uint8))
band=o.crop((0,TOP-8,w,TOP+8)).filter(ImageFilter.GaussianBlur(2)); o.paste(band,(0,TOP-8))
o.save("../group/tall.jpg",quality=93); print(o.size)
