import json,os,sys
from pathlib import Path
from PIL import Image
import numpy as np
from playwright.sync_api import sync_playwright
import lib,roster,seals,misc,tunnel
A=Path(__file__).resolve().parent.parent
for d in('branding','art_reference/optics','art_reference/stimulus','swatches','roster','seals','modals','svg'): (A/d).mkdir(parents=True,exist_ok=True)
M=[]; BUNDLE=('roster','seals','modals','swatches')   # only these ship in the app; see pubspec_assets.yaml
def add(id,cat,folder,rar=None,**k):
    p=A/folder/f'{id}.png'; im=Image.open(p); al=im.mode=='RGBA' and im.getchannel('A').getextrema()[0]<255
    M.append(dict(id=id,filename=p.name,category=cat,rarity=rar,dimensions=dict(width=im.width,height=im.height),hasAlpha=al,path=f'{folder}/{p.name}',bundled=folder in BUNDLE,**k))
svg256=lambda b:lib.svg(256,256,f'<g transform="translate(128 128)">{b}</g>')
with sync_playwright() as pw:
    b=pw.chromium.launch(); pg=b.new_page()
    def r(id,folder,s,opaque=False,keep=True,out=None):
        w,h=[int(s.split(f'{k}="')[1].split('"')[0]) for k in('width','height')]
        pg.set_viewport_size(dict(width=w,height=h)); pg.set_content('<style>body{margin:0}svg{display:block}</style>'+s)
        p=out or A/folder/f'{id}.png'; pg.screenshot(path=str(p),omit_background=not opaque)
        im=Image.open(p); im=im.convert('RGB' if opaque else 'RGBA'); im.save(p,optimize=True)
        if keep: (A/'svg'/f'{id}.svg').write_text(s)
        return im
    r('icon_play_512','branding',misc.icon(),True); add('icon_play_512','branding','branding')
    ov=r('','',misc.fg_overlay(742,250),keep=False,out='/tmp/ov.png')
    f=Image.fromarray(tunnel.feature()); f.paste(ov,(0,0),ov); f.save(A/'branding/feature_graphic_1024x500.png',optimize=True); add('feature_graphic_1024x500','branding','branding')
    r('favicon_web','branding',misc.favicon()); add('favicon_web','branding','branding')
    for n in('volt','cyan','gold','violet','crimson','solaris','chronos','ice'):
        c=getattr(lib,n.upper()); Image.fromarray(tunnel.optic(c)).save(A/f'art_reference/optics/optic_{n}.png',optimize=True); add('optic_'+n,'optic','art_reference/optics',accent=c)
        tunnel.swatch(c).save(A/f'swatches/swatch_{n}.png',optimize=True); add('swatch_'+n,'swatch','swatches',accent=c)
    F=dict(roster.files())
    for (id,nm,af,ra),ac in zip(roster.OPS,roster.ACC):
        r(id,'roster',F[id]); add(id,'operative','roster',ra,name=nm,affinity=af,accent=ac,baseId=id+'_base')
        r(id+'_base','roster',F[id+'_base']); add(id+'_base','operative_base','roster',ra,operativeId=id,zIndex=0)
    for id,slot,ra,_ in roster.LAYERS: id='outfit_'+id; r(id,'roster',F[id]); add(id,'outfit','roster',ra,slot=slot,zIndex=dict(outfit=1,rig=2,visor=3)[slot])
    for id,s,c in seals.files(): r(id,'seals',s); add(id,'seal','seals',accent=c)
    r('envelope_classified','modals',misc.envelope()); add('envelope_classified','modal','modals',accent=lib.GOLD)
    r('crate_reward','modals',misc.crate()); add('crate_reward','modal','modals',accent=lib.GOLD)
    for id,c,n in(('frame_first_witness',lib.CYAN,1),('frame_seven_day',lib.SOLARIS,7),('frame_thirty_day',lib.GOLD,30)): r(id,'modals',misc.frame(c,n)); add(id,'frame','modals',accent=c)
    for id,s in(('shapes_reference',misc.shapes()),('stimulus_fill_matrix',misc.fills())): r(id,'art_reference/stimulus',s); add(id,'reference','art_reference/stimulus')
    # arrow + keyline must sit fully inside every shape, in every direction
    esc=[]
    for sh in misc.SH:
        for w in misc.ROT:
            S_=np.array(r('','',svg256(lib.P(misc.SH[sh],lib.ICE)),keep=False,out='/tmp/q.png'))[...,3]; Q=np.array(r('','',svg256(misc.arrow(sh,w)),keep=False,out='/tmp/q.png'))[...,3]
            if ((Q>0)&(S_<255)).any(): esc.append(f'arrow {w} escapes {sh}')
json.dump(M,open(A/'manifest.json','w'),indent=2)
# ---- QA gates
alpha=lambda p:np.array(Image.open(A/p).convert('RGBA'))[...,3]
bb=lambda a:(lambda y,x:(int(x.min()),int(y.min()),int(x.max())+1,int(y.max())+1))(*np.nonzero(a>0))
fail=list(esc)
for e in M:
    a=alpha(e['path']); w,h=e['dimensions'].values()
    if e['category']=='frame' and a[96:416,96:416].any(): fail.append(e['id']+' cutout dirty')
    if e['category']=='modal':
        x=bb(a); print(e['id'],x)
        if x[0]<96 or x[1]<96 or x[2]>416 or x[3]>416: fail.append(e['id']+' padding')
    if e['category'] in('seal','frame') and (a[0].any() or a[:,0].any()): fail.append(e['id']+' clipped')
for l in(m for m in M if m.get('slot')=='outfit'):
    o=alpha(l['path'])
    for m in M[:]:
        if m['category']=='operative_base':
            b_=alpha(m['path']); leak=((b_>40)&(o<200)); leak[:, 256-90:256+90]=False; leak[:345]=False
            if leak.any(): fail.append(f"{m['id']} leaks past {l['id']}: {leak.sum()}px")
import validate_manifest; fail+=validate_manifest.check()
print('assets',len(M),'FAIL' if fail else 'QA OK',fail)
sys.exit(bool(fail))
