#!/usr/bin/env python3
"""Example sentences and words from the Élan deck, for dictation and weak-word practice on the Mac."""
import json, re, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
d = json.load(open(root/'Resources/cards.json', encoding='utf-8'))
plain = lambda s: re.sub(r'\s+', ' ', s.replace('**', '')).strip()
VOC = {f'{i:02d}' for i in list(range(5, 27)) + [34]}
sent, words, seen = [], [], set()
for c in d['cards']:
    if c['kind'] != 'rec': continue
    fr, en = plain(c['exFR']), plain(c['exEN'])
    if fr and en and 15 <= len(fr) <= 95 and not re.search(r'/|___|→|\[', fr) and fr not in seen:
        seen.add(fr); sent.append(dict(id=c['id'], fr=fr, en=en))
    if c['deck'] in VOC and c['deck'] != '25':
        f, b = plain(c['front']), plain(c['back'])
        if len(f) <= 45 and len(b) <= 60 and not re.search(r'[?_→]|\bvs\b', f): words.append(dict(id=c['id'], fr=f, en=b))
(root/'MacApp/Resources/deck.json').write_text(json.dumps(dict(sentences=sent, words=words), ensure_ascii=False), encoding='utf-8')
print(len(sent), 'sentences', len(words), 'words'); print(sent[5], words[5])
