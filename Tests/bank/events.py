#!/usr/bin/env python3
"""Makes App/Resources/events.json, the event list, from a copy of https://github.com/projectpokemon/EventsGallery.
Only names and where each file is kept go in. The app fetches a file from there when it's picked.
Use: events.py folder commit"""
import json, os, re, struct, sys, urllib.parse
root, commit = sys.argv[1:3]
OPENS = {"Secret Key": "For Rotom's other forms", "Member Card": "For Darkrai", "Oak's Letter": "For Shaymin", "Enigma Stone": "For Latios or Latias", "Liberty Pass": "For Victini", "Yellow Forest Course": "Pokéwalker route", "Winner's Path Course": "Pokéwalker route"}
VER = {"BW": 0x300000, "B": 0x200000, "W": 0x100000, "B2W2": 0xC00000, "BWB2W2": 0xF00000}
out, seen = [], set()
def add(gen, games, name, note, path, bank):
    name = re.sub(r"\s*\((NA|UK|EU|AU|GamePlanet)\)", "", name); note = OPENS.get(name, note)   # the same event, handed out in different places
    if (gen, games, name, note) in seen: return
    seen.add((gen, games, name, note)); out.append([gen, games, name, note, path, bank])
def walk(d, ends):
    for p, ds, fs in os.walk(os.path.join(root, d)):
        ds.sort()
        for f in sorted(fs):
            if f.endswith(ends): yield os.path.relpath(os.path.join(p, f), root), f.rsplit(".", 1)[0]
def tidy(n):
    n = re.sub(r"\s*\((ENG|P|JPN|Hex Extracted)\)", "", n); n = re.sub(r"^(RBGY|RBY|RB|Y|GS|GSC|C|RSEFL|RS|E|FRLG|FL|EFL|XD|CXD)\s*-\s*", "", n)
    return re.sub(r"\s+", " ", n).strip()
for path, n in walk("Released/Gen 4/Wondercards/ENG", (".wc4",)):
    d = open(os.path.join(root, path), "rb").read(); games = struct.unpack_from("<I", d, 0x14C)[0]; i = struct.unpack_from("<H", d, 0x150)[0]
    if 100 <= i <= 152: games |= 0x1180
    n = tidy(re.sub(r"^\S+ \S+ - ", "", n)); item = n.startswith("Item "); n = n.removeprefix("Item ")
    add(4, games, n, OPENS.get(n, "Item") if item else "", path, 0 if item else 1)
add(4, 0x1D80, "Manaphy Egg", "Pokémon Ranger", "Released/Gen 4/hex extracted cards/ENG/DPPtHGSS - Manaphy Egg (Hex Extracted).pgt", 1)
assert os.path.exists(os.path.join(root, out[-1][4]))
for path, n in walk("Released/Gen 5/Wondercards/ENG", (".pgf",)):
    m = re.match(r"^\S+ (\w+)( \[LW\])? - (.*)$", n); n = tidy(m[3]); item = n.startswith("Item "); n = n.removeprefix("Item "); egg = n.endswith("Egg")
    n = n.replace("(Trainer) ", ""); s = re.match(r"^\((\d+)\) (.*)$", n); n = s[2] if s else n
    n = n.replace("Ｐヒルズ", "P Hills")
    add(5, VER[m[1]], n, OPENS.get(n, "Item") if item else "", path, 0 if item or egg else 1)
for gen, d, ends in ((1, "Released/Gen 1/Classic/International", ".pk1"), (2, "Released/Gen 2/Classic/ENG", ".pk2"), (3, "Released/Gen 3/ENG", ".pk3")):
    for path, n in walk(d, (ends,)):
        if "Post event" in path or "Not Hatched" in path or "Berry Glitch" in path: continue
        parts = path.split("/")[len(d.split("/")):-1]; n = tidy(n)
        n = re.sub(r"\s*\([^)]*\)", "", n); n = re.sub(r"\s+-\s+[0-9A-F]{4,}$", "", n); n = re.sub(r"^\d{3,5}\s*-?\s*", "", n).strip(); n = re.sub(r"PCNY[a-d] \d+", "PCNY", n)
        add(gen, 0, n, ("Pokémon Center New York" if gen == 2 and parts else parts[-1] if parts and parts[-1] not in ("Celebi", "Top 20") else parts[-2] if len(parts) > 1 else ""), path, 1)
base = "https://raw.githubusercontent.com/projectpokemon/EventsGallery/%s/" % commit
json.dump({"base": base, "events": out}, open(os.path.join(os.path.dirname(__file__), "../../App/Resources/events.json"), "w"), ensure_ascii=False, separators=(",", ":"))
print(len(out), "events", {g: sum(e[0] == g for e in out) for g in range(1, 6)})
