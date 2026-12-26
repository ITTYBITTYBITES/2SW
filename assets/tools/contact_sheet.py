"""Labelled overview of every asset + sample loadouts (review only, do not ship)."""
import json; from pathlib import Path; from playwright.sync_api import sync_playwright
A=Path(__file__).resolve().parent.parent; M=json.load(open(A/'manifest.json'))
G={}; [G.setdefault(m['category'],[]).append(m) for m in M]; R={m['id']:m['path'] for m in M}
im=lambda *ps:'<div class=b>'+''.join(f'<img src="{(A/p).as_uri()}">' for p in ps)+'</div>'
sec=lambda t,n,c:f'<h2>{t}</h2><div class=g style="grid-template-columns:repeat({n},1fr)">{c}</div>'
cells=lambda k:''.join(f'<figure>{im(m["path"])}<figcaption>{m["id"]}{" · "+m["rarity"] if m["rarity"] else ""}</figcaption></figure>' for m in G[k])
sl=lambda s:[m['id'] for m in G['outfit'] if m['slot']==s]; o,v,r=sl('outfit'),sl('visor'),sl('rig')
lo=''.join(f'<figure>{im(*[R[x] for x in (G["operative_base"][i%5]["id"],o[(i+i//4)%4],r[(i*3+1)%4],v[(i+2+i//4)%4])])}<figcaption>op_0{i%5+1} stacked loadout</figcaption></figure>' for i in range(10))
h='''<style>body{margin:0;padding:36px;width:1528px;background:#0D1320;color:#8A9BA8;font:13px Inter,Arial,sans-serif}h2{color:#F2F7FA;font-size:16px;margin:30px 0 12px;padding-top:14px;border-top:1px solid #E8F6FF26}.g{display:grid;gap:14px;align-items:end}figure{margin:0;min-width:0}.b{position:relative}img{width:100%;display:block}.b img+img{position:absolute;inset:0}figcaption{margin-top:6px;overflow-wrap:anywhere}</style>'''
h+=sec('Branding',3,cells('branding'))+sec('Optics',8,cells('optic'))+sec('Rig swatches',8,cells('swatch'))+sec('Signature portraits',5,cells('operative'))+sec('Modular bases',5,cells('operative_base'))+sec('Modular layers',4,cells('outfit'))+sec('Loadouts composited from the layers',5,lo)+sec('Seals',11,cells('seal'))+sec('Modals and frames',5,cells('modal')+cells('frame'))+sec('Stimulus reference',2,cells('reference'))
p=Path('/tmp/cs.html'); p.write_text(h)
with sync_playwright() as pw:
    b=pw.chromium.launch(); g=b.new_page(viewport=dict(width=1600,height=900)); g.goto(p.as_uri()); g.screenshot(path=str(A/'contact_sheet.png'),full_page=True)
