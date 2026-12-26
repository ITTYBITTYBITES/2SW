"""Validate manifest.json: schema + files on disk. Usage: python3 validate_manifest.py  (needs jsonschema, pillow)"""
import json,re,sys
from pathlib import Path
from PIL import Image
from jsonschema import Draft202012Validator
A=Path(__file__).resolve().parent.parent
def check():
    M=json.load(open(A/'manifest.json')); S=json.load(open(A/'manifest.schema.json')); Draft202012Validator.check_schema(S)
    e=[f'{list(x.path)}: {x.message}' for x in Draft202012Validator(S).iter_errors(M)]
    ids=[m['id'] for m in M]; I=set(ids)
    if len(I)!=len(ids): e.append('duplicate ids')
    for m in M:
        p=A/m['path']
        if not p.is_file(): e.append(f"{m['id']}: missing file"); continue
        if p.name!=m['filename'] or p.stem!=m['id']: e.append(f"{m['id']}: id/filename/path disagree")
        im=Image.open(p); al=im.mode=='RGBA' and im.getchannel('A').getextrema()[0]<255
        if im.size!=(m['dimensions']['width'],m['dimensions']['height']): e.append(f"{m['id']}: dimensions wrong")
        if al!=m['hasAlpha']: e.append(f"{m['id']}: hasAlpha wrong")
        for k in('baseId','operativeId'):
            if k in m and m[k] not in I: e.append(f"{m['id']}: {k} dangling")
    for d in('roster','seals','modals','swatches','branding','art_reference'):
        for f in(A/d).rglob('*.png'):
            if f.stem not in I: e.append(f'{f.relative_to(A)}: not in manifest')
    return e
if __name__=='__main__':
    e=check(); print('MANIFEST OK' if not e else '\n'.join(e)); sys.exit(bool(e))
