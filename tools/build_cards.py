#!/usr/bin/env python3
"""Turn the human-editable card files in content/*.txt into Resources/cards.json for the app.

Card line format:  emoji | front | back | example FR | example EN | notes
  - '**x**' = bold, ' // ' = new line in notes, '[img:file.png]' = diagram
  - a line starting with '!' is a lesson (rule) card
  - a line starting with '>' is an EN -> FR card (front = English, back = French) in a grammar deck
  - '@deck <name>' and '@type <vocab|phrase|grammar|production>' set the current deck
Run:  python3 tools/build_cards.py
"""
import glob, hashlib, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "content")
OUT = os.path.join(ROOT, "Resources", "cards.json")
DIAG = os.path.join(ROOT, "Resources", "Diagrams")

# The staircase. New cards follow this order exactly, one section at a time, in the app and in the .apkg.
STEPS = [
    ("", "", []),   # step 0 was the "how to use" guide; exam tasks and advice live in the Exam tab, not between cards
    ("Base", "Base", ["B0"]),
    ("Écrire juste : homophones, articles, genre, passé", "Spelling, articles, gender, past", ["29", "30", "35", "03"]),
    ("Pronoms, accords, pièges, verbes", "Pronouns, agreement, traps, verbs", ["04", "36", "25", "22"]),
    ("Connecteurs, oral, quotidien, production", "Connectors, speaking, everyday phrases", ["05", "06", "31", "28"]),
    ("Futur, subjonctif, écrit", "Future, subjunctive, writing", ["01", "02", "07"]),
    ("Mots B2, écoute, nombres", "B2 words, listening, numbers", ["34", "27", "37", "33"]),
    ("Grands thèmes", "Main themes", ["10", "11", "12", "13", "17", "18"]),
    ("Tout le reste", "Everything else", ["08", "09", "26", "16", "14", "15", "19", "20", "21", "23", "32", "24"]),
]
STEP_OF = {code: i for i, (_, _, codes) in enumerate(STEPS) for code in codes}
PLACE = {code: i for i, code in enumerate(c for _, _, codes in STEPS for c in codes)}
# A section's EN -> FR cards wait until at least this many new cards separate them from their FR -> EN card:
# 3 days at 25 new cards a day, 2.5 days at 30. Until then the next section of the same group comes first.
LAG = 75
# Listening pairs (le / les, vu / vous): the English side already prints the French sounds, so a reverse card tests nothing.
NO_REVERSE = {"37"}

# Reworded fronts keep the id of the first version, so nobody loses progress: new front -> old front.
KEEP = {
    "C'est pas grave. (spoken: which word is missing?)": 'the missing "ne"',
    "On va au cinéma ce soir ? (spoken: who is « on »?)": "on = nous (spoken)",
    "Tu viens-tu avec nous ? (spoken, Québec: why « tu » twice?)": 'the "-tu" question',
    "— Merci ! — Bienvenue ! (spoken, Québec)": "bienvenue (after merci)",
    "She said she would come the next day.": "She said she would come tomorrow.",
}


def gender(front):
    f = front.strip()
    low = f.lower()
    if "(m./f.)" in f:
        return ""
    if "/" in low:
        arts = re.findall(r"(?:^|/\s*)(le|la|un|une)\s", low)
        if len({a in ("le", "un") for a in arts}) > 1:
            return ""
    if "(m.)" in f:
        return "m"
    if "(f.)" in f:
        return "f"
    if low.startswith(("un(e)", "le/la", "un/une")):
        return ""
    if low.startswith(("le ", "un ")):
        return "m"
    if low.startswith(("la ", "une ")):
        return "f"
    return ""


SMALL = {"le", "la", "les", "l'", "un", "une", "de", "du", "des", "à", "au", "aux", "en", "et", "/", "se", "s'", "d'"}


def mask(fr):
    fr = re.sub(r"\s*\((m\.|f\.|m\./f\.)\)", "", fr).replace("**", "")
    tail = ""
    if " + " in fr:
        fr, tail = fr.split(" + ", 1)
        tail = " + " + tail

    def m(w):
        out, first = [], True
        for ch in w:
            if ch.isalpha():
                out.append(ch if first else "_")
                first = False
            else:
                out.append(ch)
                if ch in "'’-":
                    first = True
        return "".join(out)

    res = [w if w.lower() in SMALL else m(w) for w in fr.split()]
    if len(res) > 7:
        res = res[:4] + ["…"]
    return " ".join(res) + tail


def low_start(fr):
    """English titles must not be read by the French voice."""
    return fr.lower().startswith(("the ", "how ", "why "))


def cid(*parts):
    return hashlib.sha1("::".join(parts).encode()).hexdigest()[:12]


decks, cards, seen = [], [], {}
# In learning order, so a word that is in two sections is taught in the one that comes first.
for path in sorted(glob.glob(os.path.join(SRC, "*.txt")), key=lambda p: PLACE[os.path.basename(p)[:2]]):
    fname = os.path.basename(path)
    code = fname[:2]
    dname, typ = None, None
    rev_for_deck = []
    for ln, raw in enumerate(open(path, encoding="utf-8"), 1):
        line = raw.rstrip("\n")
        if not line.strip() or line.startswith("#"):
            continue
        if line.startswith("@deck "):
            dname = line[6:].strip()
            # "01 🧱 Futur & Conditionnel" -> emoji + title
            m = re.match(r"^\w\w\s+(\S+)\s+(.*)$", dname)
            decks.append({"id": code, "emoji": m.group(1) if m else "", "name": m.group(2) if m else dname,
                          "order": PLACE[code], "step": STEP_OF[code]})
            continue
        if line.startswith("@type "):
            typ = line[6:].strip()
            decks[-1]["kind"] = typ
            continue
        norev = line.startswith("!")
        prod = line.startswith(">")
        if norev or prod:
            line = line[1:]
        parts = [p.strip() for p in line.split("|")]
        if len(parts) < 3 or len(parts) > 6:
            sys.exit(f"Bad field count {fname}:{ln}")
        parts += [""] * (6 - len(parts))
        emo, fr, en, exfr, exen, note = parts
        if not fr or not en:
            sys.exit(f"Empty field {fname}:{ln}")
        key = re.sub(r"\s+", " ", KEEP.pop(fr, fr).lower())
        if key in seen:
            print(f"  duplicate skipped: {fname}:{ln} '{fr}' (already in {seen[key]})")
            continue
        seen[key] = fname
        imgs = re.findall(r"\[img:([^\]]+)\]", note)
        note = re.sub(r"\[img:[^\]]+\]", "", note)
        notes = [p.strip() for p in note.split("//") if p.strip()]
        for i in imgs:
            if not os.path.exists(os.path.join(DIAG, i)):
                sys.exit(f"Missing diagram {i}")
        image = imgs[0] if imgs else ""
        note_id = cid(code, key)
        is_french_front = typ in ("vocab", "phrase") or code == "27" or "(faux ami)" in fr
        # Numbers written in words are ear training: let the voice say them.
        if code == "33" and re.match(r"(soixante|quatre-vingt|mille|deux mille|dans quinze|un millier)", key):
            is_french_front = True
        if low_start(fr):
            is_french_front = False
        if typ == "production" or prod:
            cards.append({"id": cid("prod", key), "note": note_id, "deck": code, "kind": "prod", "emoji": emo,
                          "front": fr, "back": en, "exFR": "", "exEN": "", "notes": notes, "gender": "",
                          "image": "", "hint": "", "speakFront": False})
            continue
        if norev:
            cards.append({"id": cid("lesson", key), "note": note_id, "deck": code, "kind": "lesson", "emoji": emo,
                          "front": fr, "back": en, "exFR": exfr, "exEN": exen, "notes": notes, "gender": "",
                          "image": image, "hint": "", "speakFront": False})
            continue
        cards.append({"id": cid("rec", key), "note": note_id, "deck": code, "kind": "rec", "emoji": emo,
                      "front": fr, "back": en, "exFR": exfr, "exEN": exen, "notes": notes,
                      "gender": gender(fr) if typ == "vocab" else "", "image": image, "hint": "",
                      "speakFront": bool(is_french_front and not norev)})
        if typ in ("vocab", "phrase") and code not in NO_REVERSE and " vs " not in fr and not norev and "___" not in fr and not image:
            rev_for_deck.append({"id": cid("rev", key), "note": note_id, "deck": "99", "kind": "rev", "emoji": emo,
                                 "front": fr, "back": en, "exFR": exfr, "exEN": exen, "notes": notes,
                                 "gender": gender(fr) if typ == "vocab" else "", "image": "", "hint": mask(fr),
                                 "speakFront": False})
    cards.extend(rev_for_deck)

decks.append({"id": "99", "emoji": "🔁", "name": "Inverse · EN → FR (produire)", "order": 99, "step": len(STEPS), "kind": "reverse"})
assert not KEEP, f"unused id aliases: {list(KEEP)}"

# Order of introduction (card ids), used by the app and by build_apkg.py.
home = {c["note"]: c["deck"] for c in cards if c["kind"] != "rev"}
fwd, rev = {}, {}
for c in cards:
    (rev if c["kind"] == "rev" else fwd).setdefault(home[c["note"]], []).append(c["id"])
order = []
for _, _, codes in STEPS:
    waiting = []   # (section, position of its first FR -> EN card)
    for code in codes:
        if rev.get(code):
            waiting.append((code, len(order)))
        order += fwd[code]
        for item in list(waiting):
            if len(order) - item[1] >= LAG:
                order += rev[item[0]]
                waiting.remove(item)
    for item in waiting:   # a group is always finished before the next one starts
        order += rev[item[0]]
assert len(order) == len(cards) == len(set(order)), "every card must be in the order exactly once"

json.dump({"version": 2, "decks": decks, "cards": cards, "order": order,
           "steps": [{"fr": f, "en": e} for f, e, _ in STEPS]}, open(OUT, "w", encoding="utf-8"), ensure_ascii=False,
          separators=(",", ":"))
assert len({d["id"] for d in decks}) == len(decks), "duplicate deck ids"
ids = [c["id"] for c in cards]
assert len(ids) == len(set(ids)), "duplicate ids"
print(f"{len(decks)} decks, {len(cards)} cards -> {OUT} ({os.path.getsize(OUT)//1024} KB)")
