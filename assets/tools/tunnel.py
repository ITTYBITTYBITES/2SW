"""Tunnel plates in float space, ordered-dithered to 8-bit so dark glows do not band."""
import numpy as np
hexv=lambda h:np.array([int(h[i:i+2],16) for i in(1,3,5)],np.float32)
def dither(a):
    b=np.array([[0]]);
    for _ in range(3): b=np.block([[4*b,4*b+2],[4*b+3,4*b+1]])
    h,w=a.shape[:2]; t=(np.tile(b,(h//8+1,w//8+1))[:h,:w]+.5)/64
    return np.floor(np.clip(a,0,254.99)+t[...,None]).astype(np.uint8)
def tunnel(w,h,cx,cy,radii,main,cols,ang=None,rails=True,base=None,fade=None,spokes=24,core=1.,lw=1.):
    """radii: rings outer->inner. cols: list of (hex, weightfn(x,y,r)) tints."""
    y,x=np.mgrid[0:h,0:w].astype(np.float32); x+=.5-cx; y+=.5-cy
    r=np.hypot(x,y)+1e-3; up=-y/r
    key=.62+.38*up                                   # top-centre key light
    I=np.zeros_like(r); R0,Ri=radii[0],radii[-1]
    line=lambda d,hw:np.clip(hw+.5-np.abs(d),0,1)
    for i,R in enumerate(radii):
        m=i in main; hw=lw*(R/110 if m else max(.6,R/420)); d=r-R
        I+=line(d,hw)*(1. if m else .34)*key
        if m: I+=(.30*np.exp(-np.abs(d)/(R*.05))+.10*np.exp(-np.abs(d)/(R*.2)))*key
    th=np.arctan2(y,x); s=2*np.pi/spokes; da=((th+s/2)%s-s/2)
    ramp=np.clip((r-Ri)/(R0-Ri),0,1.6)
    I+=line(da*r,.7*lw)*(.05+.20*ramp)*(r>Ri)*(r<R0*1.9)
    if rails:                                        # converging floor lane
        n=np.array([.62,.785])
        dist=np.abs(np.abs(x)*n[1]-y*n[0]); on=(y>0)*np.clip((r-radii[main[0]])/6,0,1)
        hw=lw*(1.2+r/300); I+=on*(np.clip(hw+.5-dist,0,1)*.9+.22*np.exp(-dist/(10+r*.03)))
    I+=core*(.26*np.exp(-(r/(Ri*2.6))**2)+.13*np.exp(-r/(R0*.55)))
    I*=np.clip(1.25-r/(R0*2.4),.12,1)
    if fade is not None: I*=fade(x+cx,y+cy)
    I=np.clip(I,0,1)[...,None]
    W=[f(x,y,r)[...,None] for _,f in cols]; tint=sum(hexv(c)*k for (c,_),k in zip(cols,W))/sum(W)
    v=np.clip(1-r/(R0*2.2),0,1)[...,None]
    bg=hexv('#05070A')*(1-v)+hexv('#0D1320')*v if base is None else base(x+cx,y+cy)
    return dither(bg*(1-I)+tint*I)
def optic(c):
    radii=[620*.74**i for i in range(10)]
    return tunnel(1080,1920,540,960,radii,(1,3),[(c,lambda x,y,r:np.ones_like(r))])
def feature():
    cx=742; radii=[430*.74**i for i in range(9)]
    sm=lambda t:np.clip(t,0,1)**2*(3-2*np.clip(t,0,1))
    def base(x,y):
        t=sm((x-120)/600)[...,None]; return hexv('#05070A')*(1-t)+hexv('#0D1320')*t
    return tunnel(1024,500,cx,250,radii,(1,3),[('#00E5FF',lambda x,y,r:sm((x/r+.75)/1.5)+.001),('#9D4EDD',lambda x,y,r:1-sm((x/r+.75)/1.5)+.001)],base=base,fade=lambda x,y:sm((x-400)/170),core=.8)
def swatch(c,n=192,ss=4):
    """Centre crop of the optic plate, line weights boosted so rings survive ~40dp. Square; app applies ClipOval."""
    from PIL import Image
    N=n*ss; radii=[N*.62*.7**i for i in range(6)]
    im=tunnel(N,N,N/2,N/2,radii,(1,2),[(c,lambda x,y,r:np.ones_like(r))],spokes=12,lw=2.6)
    return Image.fromarray(im).resize((n,n),Image.LANCZOS)
