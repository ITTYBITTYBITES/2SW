from lib import *
C=lambda n,b:svg(n,n,f'<g transform="translate({n/2} {n/2})">{b}</g>')
def mark(simple=False):
    """Witness prism: faceted almond eye + triangular prism iris."""
    w=26 if simple else 14
    e=poly((-146,0),(-78,-70),(0,-98),(78,-70),(146,0),(78,70),(0,98),(-78,70)) if simple else poly((-156,0),(-84,-68),(0,-98),(84,-68),(156,0),(84,68),(0,98),(-84,68))
    h=62 if simple else 66
    A,Bp,Cc,O=(0,-h),(h,h*.72),(-h,h*.72),(0,h*.16)
    t=P(poly(A,Bp,Cc),CYAN)
    if not simple: t+=P(poly(A,Bp,O),'#0A9DB8')+P(poly(Bp,Cc,O),'#066377')+P(poly(A,O,Cc),CYAN)+P(poly((0,-h),(-6,-h+16),(-h+14,h*.72-8),(-h,h*.72)),ICE)
    return e,w,t
def icon():
    e,w,t=mark(); g,df=lg(SURFACE,CANVAS)
    r=blur(L(e,CYAN,18)+P(poly((0,-66),(66,47),(-66,47)),CYAN),16)
    ticks=''.join(f'<path d="M0 -176 V-162" transform="rotate({a})" stroke="{CYAN}" stroke-width="3" opacity=".45"/>' for a in range(0,360,15) if a%90)
    return C(512,df+f'<rect x="-256" y="-256" width="512" height="512" fill="{CANVAS}"/><circle r="198" fill="url(#{g})"/><g opacity=".55">{r}</g>'
      +f'<circle r="140" fill="none" stroke="{CYAN}" stroke-width="2" opacity=".22"/>'+ticks+P(e,CANVAS)+L(e,CYAN,w,j='miter')+t+f'<circle r="198" fill="none" stroke="{VOLT}" stroke-width="10"/>')
def favicon():
    e,w,t=mark(True)
    return C(256,f'<g transform="scale(.6)"><circle r="194" fill="{CANVAS}"/><circle r="192" fill="none" stroke="{VOLT}" stroke-width="22"/>{L(e,CYAN,w,j="miter")}{t}</g>')
def envelope():
    g,df=lg(S4,S1); g2,d2=lg('#46597A',S2)
    b=P('M-150 -92 H150 L158 -84 V104 L150 112 H-150 L-158 104 V-84Z',f'url(#{g})')
    b+=P(poly((-158,104),(-158,-84),(0,30)),S2)+P(poly((158,104),(158,-84),(0,30)),S2)+P('M-154 108 L-20 8 H20 L154 108 L150 112 H-150Z',S3)+L('M-152 108 L-20 8 M152 108 L20 8',ICE,2,opacity=.28)
    paper=P('M-128 -120 H128 V20 H-128Z','#5B7194')+P('M-128 -120 H128 V-116 H-128Z',ICE,opacity=.75)
    flap='M-158 -84 L-150 -92 H150 L158 -84 L12 32 Q0 41 -12 32Z'
    c=uid()
    f=P(flap,f'url(#{g2})')+P('M-150 -92 H40 L-60 -4 L-158 -84Z',ICE,opacity=.06)+L('M-157 -83 L-12 32 Q0 41 12 32 L157 -83',ICE,3,opacity=.7)
    seal=P(''.join(f'{"M" if i==0 else "L"}{(41+2.4*math.cos(i*math.pi/4))*math.cos(i*math.pi/60):.2f} {(41+2.4*math.cos(i*math.pi/4))*math.sin(i*math.pi/60):.2f}' for i in range(120))+'Z',GOLD)
    seal+=f'<circle r="30" fill="#D99500"/><path d="M-29 6 A30 30 0 0 1 29 6" fill="none" stroke="#8F6000" stroke-width="3"/>'+P('M-20 0 L-9 -11 H9 L20 0 L9 11 H-9Z','none',stroke='#4A3200',stroke_width=5,stroke_linejoin='round')+'<circle r="5" fill="#4A3200"/>'
    return C(512,df+d2+paper+b+f+L('M-150 -91 H150',ICE,3,cap='butt')+L('M-158 -84 V104 L-150 112 H150 L158 104 V-84',ICE,2,opacity=.28)+f'<g transform="translate(0 30)">{seal}</g>')
def crate():
    b=P('M-138 -20 H138 V122 L128 132 H-128 L-138 122Z',S2)+P('M-138 -20 H138 V4 H-138Z',S0,opacity=.6)
    pan=both(P('M44 14 H122 V112 H44Z',S1)+L('M44 14 H122',ICE,2,opacity=.3)+P('M56 30 L110 96 H86 L56 60Z',S3))
    ribs=both(P('M-152 -20 H-126 V136 H-152Z',S4)+P('M-152 -20 H-148 V136 H-152Z',S5)+P('M-154 112 H-108 V138 H-154Z',S5)+P('M-154 112 H-108 V115 H-154Z',ICE,opacity=.6))
    top=P('M-126 -116 H126 L156 -60 H-156Z',S5)+P('M-104 -106 H104 L120 -72 H-120Z',S4)+L('M-126 -115 H126',ICE,4,cap='butt')
    lid=P('M-156 -60 H156 V-26 H-156Z',S3)+P('M-156 -60 H156 V-56 H-156Z',ICE,opacity=.55)+both(P('M-156 -60 H-122 V-26 H-156Z',S4))
    seam=blur(P('M-146 -28 H146 V-18 H-146Z',CYAN),4)+P('M-150 -25 H150 V-19 H-150Z',CYAN)
    latch=P('M-30 -46 H30 L36 -40 V24 L22 38 H-22 L-36 24 V-40Z',S0)+P('M-25 -42 H25 L31 -36 V22 L19 33 H-19 L-31 22 V-36Z',GOLD)+P('M-31 -4 H31 V22 L19 33 H-19 L-31 22Z','#C98A00')+P(poly((0,-22),(14,2),(-14,2)),S0)+P('M-12 14 H12 V20 H-12Z',S0)
    handle=both(L('M-60 -90 H-24',S0,8))
    return C(512,b+pan+ribs+top+lid+seam+latch+L('M-100 134 H100',GOLD,3,opacity=.8,cap='butt'))
def frame(c,n):
    """Border-only. All ink lives in the outer 96px band; ticks count the milestone (1 / 7 / 30)."""
    ch=lambda r,k:f'M{-r+k} {-r}H{r-k}L{r} {-r+k}V{r-k}L{r-k} {r}H{-r+k}L{-r} {r-k}V{-r+k}Z'
    s=L(ch(228,28),c,3,j='miter')+L(ch(214,24),ICE,1.5,opacity=.28,j='miter')
    # bright top edge = key light
    s+=L('M-90 -228 H90',ICE,3,cap='butt')
    cor=lambda d,w=5:''.join(f'<g transform="scale({x} {y})">{L(d,c,w,j="miter",cap="butt")}</g>' for x in(1,-1) for y in(1,-1))
    s+=cor('M150 -240 H206 L240 -206 V-150')
    if n==1:
        s+=P(poly((0,210),(16,226),(0,242),(-16,226)),CANVAS)+P(poly((0,212),(14,226),(0,240),(-14,226)),c)
    if n==7:
        s+=''.join(P(poly((x,218),(x+10,228),(x,238),(x-10,228)),c) for x in range(-102,103,34))+cor('M170 -202 H190 L202 -190 V-170',3)
    if n==30:
        s+=''.join(L(f'M{x} 220 V236',c,5,cap='butt') for x in [(-14.5+i)*9 for i in range(30)])+cor('M126 -202 H190 L202 -190 V-126',3)+cor('M182 -190 L190 -182',4)
        s+=P('M-34 -222 L-40 -248 L-18 -236 L0 -254 L18 -236 L40 -248 L34 -222Z',c)+both(L('M52 -240 H140',c,3,cap='butt'))
    return C(512,s)
SH={'square':poly((-80,-80),(80,-80),(80,80),(-80,80)),'circle':'M-80 0A80 80 0 1 0 80 0A80 80 0 1 0 -80 0Z','triangle':poly((0,-80),(80,80),(-80,80)),'diamond':poly((0,-80),(80,0),(0,80),(-80,0)),'hexagon':poly((-80,0),(-40,-69.28),(40,-69.28),(80,0),(40,69.28),(-40,69.28)),'bar':poly((-80,-32),(80,-32),(80,32),(-80,32))}
# ---- stimulus arrow: INSIDE the shape. Units: shape box = 160x160 centred on 0,0; arrow points right.
ARROW=poly((-40,-7),(13.1,-7),(-.95,-21.05),(8.95,-30.95),(39.9,0),(8.95,30.95),(-.95,21.05),(13.1,7),(-40,7))
OUTLINE=6                                   # canvas-dark keyline outside the arrow; constant weight, not scaled with the arrow
ROT={'left':180,'right':0,'up':-90,'down':90}
PLACE={'triangle':(30,.85),'bar':(0,.58)}    # (y offset, scale); every other shape is (0, 1)
FILLS={'RED':'#FF3B5C','VOLT':VOLT,'CYAN':CYAN,'GOLD':GOLD,'VIOLET':VIOLET,'ICE':ICE}
def arrow(shape,way,fill=ICE):
    dy,k=PLACE.get(shape,(0,1.))
    return f'<g transform="translate(0 {dy}) rotate({ROT[way]}) scale({k})">{P(ARROW,CANVAS,stroke=CANVAS,stroke_width=2*OUTLINE/k,stroke_linejoin="round")}{P(ARROW,fill)}</g>'
def stim(shape,way,fill): return P(SH[shape],fill)+arrow(shape,way)
def grid(rows):
    W=256; return svg(W*6,W*len(rows),''.join(f'<g transform="translate({i*W+128} {j*W+128})">{x}</g>' for j,r in enumerate(rows) for i,x in enumerate(r)))
def shapes(): return grid([[stim(s,w,ICE) for s in SH] for w in ROT])
def fills(): return grid([[stim(s,list(ROT)[(i+j)%4],f) for i,s in enumerate(SH)] for j,f in enumerate(FILLS.values())])
def fg_overlay(cx,cy): return svg(1024,500,f'<g transform="translate({cx} {cy-6}) scale(.95)">{stim("triangle","left",CYAN)}</g>')
