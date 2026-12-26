"""Shared tokens + SVG helpers. All art uses a single top-centre key light."""
import itertools, math
CANVAS,SURFACE='#05070A','#0D1320'
VOLT,CYAN,GOLD,CRIMSON='#CCFF00','#00E5FF','#FFB703','#FF2A55'
VIOLET,SOLARIS,CHRONOS,ICE,GREY='#9D4EDD','#FF8C42','#E03A8A','#E8F6FF','#8A9BA8'
S0,S1,S2,S3,S4,S5='#0A0F1A','#141D2D','#1E2B40','#2A3B54','#3A4E6A','#50678A'
RARITY={'COMMON':GREY,'RARE':CYAN,'EPIC':VIOLET,'LEGENDARY':GOLD}
_n=itertools.count()
def uid(): return f'i{next(_n)}'
def svg(w,h,body): return f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{body}</svg>'
def P(d,fill='none',**k):
    a=' '.join(f'{x.replace("_","-")}="{v}"' for x,v in k.items())
    return f'<path d="{d}" fill="{fill}" {a}/>'
def L(d,c,w,**k): return P(d,stroke=c,stroke_width=w,stroke_linejoin=k.pop('j','round'),stroke_linecap=k.pop('cap','round'),**k)
def poly(*p): return 'M'+' L'.join(f'{x:.2f} {y:.2f}' for x,y in p)+'Z'
def both(s): return s+f'<g transform="scale(-1 1)">{s}</g>'
def sym(start,*segs):
    """Closed left/right symmetric path from its right half (x>=0). segs: (x,y) line or 6-tuple cubic."""
    d=f'M{start[0]} {start[1]}'; pts=[start]
    for s in segs:
        d+=(' L' if len(s)==2 else ' C')+' '.join(map(str,s)); pts.append(s[-2:])
    if pts[-1][0]!=0: d+=f' L{-pts[-1][0]} {pts[-1][1]}'
    for i in range(len(segs)-1,-1,-1):
        s,e=segs[i],pts[i]
        d+=(f' L{-e[0]} {e[1]}' if len(s)==2 else f' C{-s[2]} {s[3]} {-s[0]} {s[1]} {-e[0]} {e[1]}')
    return d+'Z'
def piece(d,fill,inner='',rim=None,dy=5,sx=.985,o=1):
    """Flat shape + clipped inner planes + crisp rim on up-facing edges (shape minus itself nudged down)."""
    c,m=uid(),uid()
    s=P(d,fill)
    if inner: s+=f'<clipPath id="{c}"><path d="{d}"/></clipPath><g clip-path="url(#{c})">{inner}</g>'
    if rim:
        s+=(f'<mask id="{m}" maskUnits="userSpaceOnUse" x="-512" y="-20" width="1024" height="600"><path d="{d}" fill="#fff"/>'
            f'<path d="{d}" fill="#000" transform="translate(0 {dy}) scale({sx} 1)"/></mask>'
            f'<rect x="-512" y="-20" width="1024" height="600" fill="{rim}" opacity="{o}" mask="url(#{m})"/>')
    return s
def blur(body,s):
    f=uid()
    return f'<filter id="{f}" x="-100%" y="-100%" width="300%" height="300%" filterUnits="objectBoundingBox" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="{s}"/></filter><g filter="url(#{f})">{body}</g>'
def lg(a,b,x1=0,y1=0,x2=0,y2=1,oa=1,ob=1):
    i=uid(); return i,f'<linearGradient id="{i}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}"><stop stop-color="{a}" stop-opacity="{oa}"/><stop offset="1" stop-color="{b}" stop-opacity="{ob}"/></linearGradient>'
def hexagon(r,cx=0,cy=0): return poly(*[(cx+r*math.sin(k*math.pi/3),cy-r*math.cos(k*math.pi/3)) for k in range(6)])
def star(r,q,cx=0,cy=0,n=5): return poly(*[(cx+(r if k%2==0 else q)*math.sin(k*math.pi/n),cy-(r if k%2==0 else q)*math.cos(k*math.pi/n)) for k in range(2*n)])
