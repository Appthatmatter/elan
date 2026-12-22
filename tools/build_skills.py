#!/usr/bin/env python3
"""MacApp/Content/skills_*.txt -> MacApp/Resources/skills.json, with checks."""
import json, re, sys, hashlib, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
out, cur, errs = [], None, []
def bad(m): errs.append(m)
for f in sorted((root/'MacApp/Content').glob('skills_*.txt')):
    for n, raw in enumerate(f.read_text(encoding='utf-8').splitlines(), 1):
        line = raw.strip()
        if not line: continue
        tag, rest = line[0], line[1:].strip(); at = f'{f.name}:{n}'
        if tag == '#':
            p = [x.strip() for x in rest.split('|')]
            if len(p) != 5: bad(at+' header'); continue
            cur = dict(id=p[0], fr=p[1], en=p[2], level=p[3], weight=int(p[4]), lesson=[], examples=[], items=[]); out.append(cur)
        elif tag == '>': cur['lesson'].append(rest)
        elif tag == '+':
            a, b = rest.split(' = ', 1); cur['examples'].append(dict(fr=a, en=b))
        elif tag in '?~!':
            if ' :: ' not in rest: bad(at+' no why'); continue
            body, why = rest.rsplit(' :: ', 1); p = [x.strip() for x in body.split('|')]
            stem = p[0]; it = dict(kind={'?':'choice','~':'type','!':'translate'}[tag], prompt=stem, why=why)
            if tag == '?':
                if len(p) != 4: bad(at+f' {len(p)-1} options')
                it['answers'] = [p[1]]; it['options'] = p[1:]
                if len(set(p[1:])) != len(p)-1: bad(at+' duplicate options')
            else:
                if len(p) != 2: bad(at+' parts')
                it['answers'] = [x.strip() for x in p[1].split(' ; ')]; it['options'] = []
            if tag == '~' and '___' not in stem: bad(at+' no blank')
            it['id'] = hashlib.sha1((cur['id']+tag+stem+p[1]).encode()).hexdigest()[:10]
            cur['items'].append(it)
        else: bad(at+' ?? '+line[:40])
ids = [i['id'] for s in out for i in s['items']]
if len(set(ids)) != len(ids): bad('duplicate item ids')
if len({s['id'] for s in out}) != len(out): bad('duplicate skills')
for s in out:
    if len(s['items']) < 7: bad(f"{s['id']} only {len(s['items'])} items")
if errs: print('\n'.join(errs)); sys.exit(1)
dest = root/'MacApp/Resources'; dest.mkdir(exist_ok=True)
(dest/'skills.json').write_text(json.dumps(out, ensure_ascii=False, indent=0), encoding='utf-8')
print(len(out), 'skills', len(ids), 'items', {k: sum(i['kind']==k for s in out for i in s['items']) for k in ('choice','type','translate')})
