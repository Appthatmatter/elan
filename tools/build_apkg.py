#!/usr/bin/env python3
"""Builds "Elan CLB 7.apkg" from Resources/cards.json (the same content as the app's built-in deck).

Anki legacy package (collection.anki2, schema 11) so it opens in Anki AND in Élan.
One note type "Élan", one subdeck per section, named so that alphabetical order = learning order.
New cards are numbered in the order written by build_cards.py, and the deck options tell Anki to follow those numbers.
Reverse (EN → FR) cards are card 2 of the same note and come a few days after card 1.
French is read aloud by the phone's or computer's own voice ({{tts}} tags), so no sound files are needed.
"""
import hashlib, html, json, os, re, sqlite3, sys, tempfile, time, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
data = json.load(open(os.path.join(ROOT, "Resources", "cards.json"), encoding="utf-8"))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "Elan CLB 7.apkg")
DIAG = os.path.join(ROOT, "Resources", "Diagrams")
# Not "Élan CLB 7": Élan 2.0 clears unknown cards from decks with that name when it starts, which would remove the Base.
PARENT = "Élan · CLB 7"


def md(s):
    """Élan text → Anki HTML: **bold**, line breaks, escaping."""
    s = html.escape(s, quote=False)
    s = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", s)
    return s.replace("\n", "<br>")


def guid(key):
    return hashlib.sha1(key.encode()).hexdigest()[:10]


def csum(text):
    plain = re.sub(r"<[^>]+>", "", text)
    return int(hashlib.sha1(plain.encode()).hexdigest()[:8], 16)


def spoken(s):
    """Same cleaning as Speaker.clean in the app: only plain French is left for the voice."""
    s = s.replace("**", "")
    for p in [r"\((m\.|f\.|m\./f\.)\)", r"\(faux ami\)",
              r"\((the|spoken|writing|written|formal|informal|Québec|Quebec|France|fam\.|oral|écrit|after)[^)]*\)",
              r"\((e|le|ne|euse|trice|s)\)", r"\[[^\]]*\]", r"_{2,}",
              r"\+ (noun|infinitive|subjonctif|indicatif|conditionnel|adjective|nom)"]:
        s = re.sub(p, " ", s)
    s = re.sub(r"\bqqn\b", "quelqu'un", re.sub(r"\bqqch\b", "quelque chose", s))
    s = re.sub(r"(?i)\bj['’]en veux plus\b", "J'en veux plusse", s)
    s = re.sub(r"([.!?]) / ", r"\1 ", s)
    s = s.replace(" / ", ", ").replace("→", ", ").replace("·", ", ")
    s = re.sub(r"[\u2190-\u2bff\U0001f000-\U0001faff\ufe0f]", "", s)
    return html.escape(re.sub(r"\s+", " ", s).strip(), quote=False)


now = int(time.time())
MID = 1700000000002
decks_json = {"1": {"id": 1, "name": "Default", "mod": now, "usn": 0, "lrnToday": [0, 0], "revToday": [0, 0],
                    "newToday": [0, 0], "timeToday": [0, 0], "collapsed": False, "desc": "", "dyn": 0, "conf": 1,
                    "extendNew": 0, "extendRev": 0}}
did_for = {}
parent_id = 1700000000100
HOW = ("Study this deck, not the sections inside it: new cards then come in order, one section after the other. "
       "Say the answer in your head or out loud, then flip. Again = wrong, Good = right. "
       "Speaking and writing tasks are not in here on purpose: do them in a separate sitting.")
decks_json[str(parent_id)] = dict(decks_json["1"], id=parent_id, name=PARENT, desc=HOW)
rank_in_step = {}
for i, d in enumerate(sorted((d for d in data["decks"] if d["id"] != "99"), key=lambda d: d["order"])):
    did = parent_id + 201 + i
    rank_in_step[d["step"]] = rank_in_step.get(d["step"], 0) + 1
    label = f"{d['step']}.{rank_in_step[d['step']]:02d} · " + (d["id"] + " " if d["id"] != "B0" else "")
    did_for[d["id"]] = did
    decks_json[str(did)] = dict(decks_json["1"], id=did, name=f"{PARENT}::{label}{d['emoji']} {d['name']}")

css = ".card{font-family:-apple-system,Helvetica,Arial;font-size:22px;text-align:center;color:#111;background:#fff}" \
      ".ex{font-size:18px;color:#333;margin-top:14px}.ex i{color:#666}.notes{font-size:16px;color:#555;text-align:left;margin-top:14px}" \
      "img{max-width:100%}"
model = {
    "id": MID, "name": "Élan", "type": 0, "mod": now, "usn": 0, "sortf": 0, "did": parent_id, "tags": [], "vers": [],
    "css": css, "latexPre": "", "latexPost": "", "latexsvg": False, "req": [[0, "any", [0]]],
    "flds": [{"name": n, "ord": i, "sticky": False, "rtl": False, "font": "Arial", "size": 20, "media": []}
             for i, n in enumerate(["Front", "Back", "Example", "Notes", "Image", "Hint", "Audio", "AudioBack"])],
    "tmpls": [{"name": "Card", "ord": 0, "did": None, "bqfmt": "", "bafmt": "",
               "qfmt": "{{Front}}{{#Audio}}<br>{{tts fr_CA:Audio}}{{/Audio}}",
               "afmt": "{{FrontSide}}<hr id=answer>{{Back}}"
                       "{{#Example}}<div class=ex>{{Example}}</div>{{/Example}}"
                       "{{#Notes}}<div class=notes>{{Notes}}</div>{{/Notes}}"
                       "{{#Image}}<div>{{Image}}</div>{{/Image}}"
                       "{{#AudioBack}}<div>{{tts fr_CA:AudioBack}}</div>{{/AudioBack}}"},
              {"name": "EN → FR", "ord": 1, "did": None, "bqfmt": "", "bafmt": "",
               "qfmt": "{{#Hint}}{{Back}}<br><div class=ex>{{Hint}}</div>{{/Hint}}",
               "afmt": "{{FrontSide}}<hr id=answer>{{Front}}{{#Audio}} {{tts fr_CA:Audio}}{{/Audio}}"
                       "{{#Example}}<div class=ex>{{Example}}</div>{{/Example}}"
                       "{{#Notes}}<div class=notes>{{Notes}}</div>{{/Notes}}"}],
}

CONF = 1700000000500   # its own preset: "Default" would be ignored in favour of the one already in Anki
for did, d in decks_json.items():
    if did != "1":
        d["conf"] = CONF
dconf = {str(CONF): {"id": CONF, "name": "Élan CLB 7", "mod": now, "usn": 0, "maxTaken": 60, "autoplay": True, "timer": 0,
               "replayq": True, "dyn": False,
               # New cards strictly by number (ascending position), never reshuffled; reviews mix all sections.
               "newGatherPriority": 1, "newSortOrder": 1, "newMix": 0,
               "new": {"delays": [1, 10], "ints": [1, 4, 0], "initialFactor": 2500, "order": 1, "perDay": 30,
                       # Off: with it, Anki would skip a card and start the next section to fill the day.
                       "bury": False, "separate": True},
               "lapse": {"delays": [10], "mult": 0, "minInt": 1, "leechFails": 8, "leechAction": 1},
               "rev": {"perDay": 300, "ease4": 1.3, "fuzz": 0.05, "minSpace": 1, "ivlFct": 1, "maxIvl": 36500,
                       "bury": True, "hardFactor": 1.2}}}

tmp = tempfile.mkdtemp()
db_path = os.path.join(tmp, "collection.anki2")
db = sqlite3.connect(db_path)
db.executescript("""
CREATE TABLE col (id integer primary key, crt integer not null, mod integer not null, scm integer not null, ver integer not null,
  dty integer not null, usn integer not null, ls integer not null, conf text not null, models text not null, decks text not null,
  dconf text not null, tags text not null);
CREATE TABLE notes (id integer primary key, guid text not null, mid integer not null, mod integer not null, usn integer not null,
  tags text not null, flds text not null, sfld integer not null, csum integer not null, flags integer not null, data text not null);
CREATE TABLE cards (id integer primary key, nid integer not null, did integer not null, ord integer not null, mod integer not null,
  usn integer not null, type integer not null, queue integer not null, due integer not null, ivl integer not null,
  factor integer not null, reps integer not null, lapses integer not null, left integer not null, odue integer not null,
  odid integer not null, flags integer not null, data text not null);
CREATE TABLE revlog (id integer primary key, cid integer not null, usn integer not null, ease integer not null, ivl integer not null,
  lastIvl integer not null, factor integer not null, time integer not null, type integer not null);
CREATE TABLE graves (usn integer not null, oid integer not null, type integer not null);
""")
conf = {"nextPos": len(data["order"]) + 1, "estTimes": True, "activeDecks": [1], "sortType": "noteFld", "timeLim": 0, "sortBackwards": False,
        "addToCur": True, "curDeck": 1, "newSpread": 0, "dueCounts": True, "curModel": str(MID), "collapseTime": 1200}
db.execute("INSERT INTO col VALUES (1,?,?,?,11,0,0,0,?,?,?,?,?)",
           (now - now % 86400, now * 1000, now * 1000, json.dumps(conf), json.dumps({str(MID): model}),
            json.dumps(decks_json), json.dumps(dconf), "{}"))

position = {cid: i + 1 for i, cid in enumerate(data["order"])}
rev_of = {c["note"]: c for c in data["cards"] if c["kind"] == "rev"}
images, n = set(), 0
used_ids = set()
for c in data["cards"]:
    if c["deck"] not in did_for or c["kind"] == "rev":
        continue
    n += 1
    # Ids come from the card itself, not from its position: a later version of the deck keeps the same ids,
    # so re-importing it can never attach progress to the wrong card.
    nid = 1600000000000 + int(hashlib.sha1(c["id"].encode()).hexdigest()[:9], 16)
    assert nid not in used_ids, "id collision"
    used_ids.add(nid)
    ex = ""
    if c["exFR"]:
        ex = md(c["exFR"]) + (f"<br><i>{md(c['exEN'])}</i>" if c["exEN"] else "")
    notes = "<br>".join(md(x) for x in c["notes"])
    if c["gender"]:
        notes = (f"Genre : {'masculin' if c['gender'] == 'm' else 'féminin'}" + ("<br>" + notes if notes else ""))
    img = ""
    if c["image"]:
        images.add(c["image"])
        img = f'<img src="{c["image"]}">'
    front, back = c["front"], c["back"]
    if c["kind"] == "lesson":
        front = "📘 " + front
    rev = rev_of.get(c["note"]) if c["kind"] == "rec" else None
    fields = [md(front), md(back), ex, notes, img, md(rev["hint"] or "→ FR") if rev else "",
              spoken(c.get("say") or front) if c["speakFront"] else "",
              spoken(back if c["kind"] == "prod" else c["exFR"]) if c["kind"] != "lesson" else ""]
    flds = "\x1f".join(fields)
    db.execute("INSERT INTO notes VALUES (?,?,?,?,0,?,?,?,?,0,'')",
               (nid, guid(c["id"]), MID, now, f" elan {c['kind']} ", flds, re.sub(r"<[^>]+>", "", fields[0]), csum(fields[0])))
    db.execute("INSERT INTO cards VALUES (?,?,?,0,?,0,0,0,?,0,0,0,0,0,0,0,0,'')",
               (nid * 10, nid, did_for[c["deck"]], now, position[c["id"]]))
    if rev:
        n += 1
        db.execute("INSERT INTO cards VALUES (?,?,?,1,?,0,0,0,?,0,0,0,0,0,0,0,0,'')",
                   (nid * 10 + 1, nid, did_for[c["deck"]], now, position[rev["id"]]))
db.commit()
db.close()

media_map = {}
with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(db_path, "collection.anki2")
    for i, name in enumerate(sorted(images)):
        z.write(os.path.join(DIAG, name), str(i))
        media_map[str(i)] = name
    z.writestr("media", json.dumps(media_map))
print(f"{n} cards, {len(did_for)} decks, {len(images)} images -> {OUT} ({os.path.getsize(OUT) // 1024} KB)")
