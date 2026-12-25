import numpy as np
from PIL import Image, ImageDraw, ImageFilter
W,H=300,650; S=W/393.0
T,G,R=58*S,9*S,16*S
def bg():
    x=np.linspace(0,1,W); y=np.linspace(0,1,H)
    u=np.clip(0.32*x[None,:]+0.68*y[:,None],0,1)
    st=np.array([[0.05,0.06,0.24],[0.16,0.11,0.40],[0.02,0.29,0.40]])
    pos=np.array([0,0.46,1.0]); img=np.zeros((H,W,3))
    for c in range(3): img[:,:,c]=np.interp(u,pos,st[:,c])
    return Image.fromarray((img*255).astype(np.uint8)).convert("RGBA")
base=bg()
cx,cy=W/2,H/2
gl=Image.new("RGBA",(W,H),(0,0,0,0)); d=ImageDraw.Draw(gl)
rad=170*S
d.ellipse([cx-rad,cy-rad,cx+rad,cy+rad],fill=(255,255,255,30))
base.alpha_composite(gl.filter(ImageFilter.GaussianBlur(rad*0.55)))
def tile(alpha,border):
    n=int(T*3)
    im=Image.new("RGBA",(n,n),(0,0,0,0)); dr=ImageDraw.Draw(im)
    dr.rounded_rectangle([3,3,n-3,n-3],radius=R*3,fill=(255,255,255,alpha),
                         outline=(255,255,255,border),width=4)
    sh=Image.new("RGBA",(n,n),(0,0,0,0)); ds=ImageDraw.Draw(sh)
    for i in range(n): ds.line([(0,i),(n,i)],fill=(255,255,255,int(52*(1-i/n))))
    im.alpha_composite(sh.filter(ImageFilter.GaussianBlur(n*0.03)))
    return im
TL=tile(30,150)
step=T+G; half=step/2
def ease(p):
    c1=1.9; return 1+(c1+1)*(p-1)**3+c1*(p-1)**2
def frame(t):
    im=base.copy(); d=ImageDraw.Draw(im)
    ch=(2*T+G)/2; rr=ch+42*S
    d.ellipse([cx-rr,cy-rr,cx+rr,cy+rr],outline=(255,255,255,22),width=1)
    a=(t/1.5*360)%360
    d.arc([cx-rr,cy-rr,cx+rr,cy+rr],a,a+70,fill=(255,255,255,130),width=max(1,int(1.6*S)))
    for i,(ix,iy) in enumerate([(-1,-1),(1,-1),(-1,1),(1,1)]):
        p=min(1,max(0,(t-0.02*i)/0.55)); e=ease(p)
        if p<=0: continue
        dx=ix*step*(1-e); dy=iy*step*(1-e); sc=0.7+0.3*e
        n=max(1,int(T*sc)); ti=TL.resize((n,n),Image.LANCZOS)
        px=cx+ix*half+dx; py=cy+iy*half+dy
        im.alpha_composite(ti,(int(px-n/2),int(py-n/2)))
    return im.convert("RGB")
fr=[frame(0.03*k) for k in range(50)]
fr[45].save("/var/minis/workspace/lc_launch_145_end.png")
fr[10].save("/var/minis/workspace/lc_launch_145_mid.png")
fr[10].save("/var/minis/attachments/lc_launch_145.gif",save_all=True,
            append_images=fr[11:],duration=32,loop=0)
print("ok")
import os
os.makedirs('/tmp/pv',exist_ok=True)
for k in range(90):
    frame(0.033*k).save('/tmp/pv/f%03d.png'%k)
