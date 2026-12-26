from lib import *
eye='M-54 6 C-34 -26 -16 -34 0 -34 C16 -34 34 -26 54 6 C34 38 16 44 0 44 C-16 44 -34 38 -54 6Z'
def k(d,w=9,**a): return L(d,ICE,w,**a)
def eyeg(c):
    return P(eye,ICE)+f'<circle cx="0" cy="5" r="28" fill="#000"/>'+f'<circle cx="0" cy="5" r="17" fill="{c}"/>'
def sector(a0,a1,r0,r1):
    p=lambda r,a:(r*math.sin(math.radians(a)),-r*math.cos(math.radians(a)))
    a,b,c,d=p(r1,a0),p(r1,a1),p(r0,a1),p(r0,a0)
    return f'M{a[0]:.2f} {a[1]:.2f}A{r1} {r1} 0 0 1 {b[0]:.2f} {b[1]:.2f}L{c[0]:.2f} {c[1]:.2f}A{r0} {r0} 0 0 0 {d[0]:.2f} {d[1]:.2f}Z'
def cut(body,holes):
    m=uid(); return f'<mask id="{m}" maskUnits="userSpaceOnUse" x="-128" y="-128" width="256" height="256"><rect x="-128" y="-128" width="256" height="256" fill="#fff"/>{holes}</mask><g mask="url(#{m})">{body}</g>'
B='#000'
def sharp_eye(c): return cut(P(eye,ICE),f'<circle cy="5" r="26" fill="{B}"/>')+f'<circle cy="5" r="16" fill="{c}"/>'+k('M0 -60 V-48 M-40 -48 L-33 -38 M40 -48 L33 -38',8)
def streak_keeper(c):
    f='M4 -62 C10 -34 46 -18 46 18 C46 46 26 62 0 62 C-26 62 -46 46 -46 18 C-46 0 -36 -12 -28 -22 C-26 -10 -22 -4 -14 -2 C-18 -26 -10 -48 4 -62Z'
    i='M2 -8 C6 8 24 16 24 34 C24 48 14 56 0 56 C-14 56 -24 48 -24 34 C-24 24 -16 18 -12 12 C-8 18 -6 20 -2 20 C-4 10 -2 0 2 -8Z'
    return cut(P(f,ICE),P(i,B,stroke=B,stroke_width=8))+P(i,c)
def deep_diver(c): return k('M0 -28 V52 M-24 -14 H24',10)+k('M-46 16 C-42 42 -24 54 0 56 C24 54 42 42 46 16',10)+k('M-56 26 L-46 14 L-34 24 M56 26 L46 14 L34 24',8)+f'<circle cy="-45" r="13" fill="none" stroke="{c}" stroke-width="9"/>'
def zero_blink(c): return cut(P('M0 -58 C32 -58 44 -38 44 -8 C44 26 24 60 0 60 C-24 60 -44 26 -44 -8 C-44 -38 -32 -58 0 -58Z',ICE),both(f'<circle cx="19" cy="-8" r="16" fill="{B}"/>'))+both(f'<circle cx="19" cy="-8" r="9" fill="{c}"/>')
def colour_watch(c): return ''.join(P(sector(a+4,a+56,25,56),c if a==0 else ICE,opacity=1) for a in range(0,360,60))+f'<circle r="11" fill="{ICE}"/>'
def shape_eye(c):
    t=poly((0,-58),(36,4),(-36,4)); sq='M-54 6 H-8 V52 H-54Z'
    h=lambda x:P(x,B,stroke=B,stroke_width=14,stroke_linejoin='round')
    return cut(P(sq,ICE)+f'<circle cx="31" cy="29" r="25" fill="{ICE}"/>',h(t))+P(t,c)
def direction_sense(c):
    a=poly((0,-62),(22,-34),(8,-34),(8,-15),(-8,-15),(-8,-34),(-22,-34))
    return ''.join(f'<g transform="rotate({r})">{P(a,c if r==0 else ICE)}</g>' for r in(0,90,180,270))+P(poly((0,-9),(9,0),(0,9),(-9,0)),ICE)
def multi_card_master(c):
    r='M-22 -38 H22 Q28 -38 28 -32 V32 Q28 38 22 38 H-22 Q-28 38 -28 32 V-32 Q-28 -38 -22 -38Z'
    g=lambda t,x:f'<g transform="{t}">{x}</g>'
    h=P(r,B,stroke=B,stroke_width=12)
    t1,t2,t3='translate(-22 -10) rotate(-20)','translate(0 -4)','translate(22 6) rotate(20)'
    return cut(g(t1,P(r,ICE)),g(t2,h))+cut(g(t2,P(r,ICE)),g(t3,h))+g(t3,P(r,c))
def case_ace(c):
    f='M-52 -40 H-14 L-4 -28 H52 V46 H-52Z'
    s='M0 -18 C8 -4 28 4 28 18 C28 30 14 34 6 26 L12 38 H-12 L-6 26 C-14 34 -28 30 -28 18 C-28 4 -8 -4 0 -18Z'
    t='<g transform="translate(0 1) scale(.86)">'; return cut(P(f,ICE,stroke=ICE,stroke_width=6,stroke_linejoin='round'),t+P(s,B,stroke=B,stroke_width=9)+'</g>')+t+P(s,c)+'</g>'
def veteran(c): return P(star(34,14.5,0,-28),c)+k('M-42 14 L0 34 L42 14 M-42 38 L0 58 L42 38',11,j='miter',cap='butt')
def prestige_star(c):
    cr='M-54 -34 L-28 -8 L0 -50 L28 -8 L54 -34 L44 30 H-44Z'
    st=star(21,9,0,12)
    return cut(P(cr,ICE,stroke=ICE,stroke_width=5,stroke_linejoin='round'),P(st,B,stroke=B,stroke_width=9))+P(st,c)+k('M-40 48 H40',10)
S=[(sharp_eye,CYAN),(streak_keeper,SOLARIS),(deep_diver,CYAN),(zero_blink,GOLD),(colour_watch,VIOLET),(shape_eye,VOLT),(direction_sense,CYAN),(multi_card_master,CHRONOS),(case_ace,GOLD),(veteran,CRIMSON),(prestige_star,GOLD)]
def badge(c):
    # shared hex: Ice ring, accent cap on the two top-lit edges
    q=[(112*math.sin(a*math.pi/3),-112*math.cos(a*math.pi/3)) for a in range(6)]
    mix=lambda a,b,t:(a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t)
    l,r=mix(q[0],q[5],.55),mix(q[0],q[1],.55); l2,r2=mix(q[0],q[5],.68),mix(q[0],q[1],.68)
    pt=lambda p:f'{p[0]:.2f} {p[1]:.2f}'
    return (k('M'+pt(r2)+''.join(' L'+pt(p) for p in q[1:])+' L'+pt(l2),8,j='miter',cap='butt')+L(f'M{pt(l)} L{pt(q[0])} L{pt(r)}',c,8,j='miter',cap='butt')
      +L(hexagon(97),ICE,2,opacity=.35,j='miter'))
def files():
    for f,c in S: yield 'seal_'+f.__name__,svg(256,256,f'<g transform="translate(128 128)">{badge(c)}<g transform="scale(1.08)">{f(c)}</g></g>'),c
