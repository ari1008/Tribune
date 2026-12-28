# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""What makes a copy on the NAS safe to delete. No network here."""
import unicodedata

# The first bytes of the containers a film comes in.
_DEBUTS = ((0, b"\x1a\x45\xdf\xa3"), (4, b"ftyp"), (0, b"RIFF"), (0, b"\x00\x00\x01\xba"), (0, b"\x30\x26\xb2\x75"),
           (0, b"\x47"), (4, b"\x47"))


def normalise(name):
    """A collection's name without its case, its accents or its extra spaces."""
    plain = "".join(c for c in unicodedata.normalize("NFKD", name) if not unicodedata.combining(c))
    return " ".join(plain.casefold().split())


def est_video(data):
    return len(data) > 1024 and any(data[at:at + len(mark)] == mark for at, mark in _DEBUTS)


def meme_titre(a, b):
    """True when the ids agree, None when they contradict each other, False when nothing ties the two."""
    shared = a.keys() & b.keys()
    same = [source for source in shared if a[source] == b[source]]
    if not same:
        return False
    return True if len(same) == len(shared) else None


def meme_episode(a, b):
    if a["saison"] is None or a["numero"] is None or (a["saison"], a["numero"]) != (b["saison"], b["numero"]):
        return False
    return None if meme_titre(a["ids"], b["ids"]) is not True and a["ids"].keys() & b["ids"].keys() else True


def durees_proches(a, b, kind):
    """A longer cut, a sample or the wrong episode doesn't last as long."""
    return bool(a and b) and abs(a - b) <= max(a, b) * (0.10 if kind == "episode" else 0.05)


def manque(nas, autre, kind, options):
    """Why the other server's file can't stand in for the NAS's versions, or None when it can."""
    if not nas:
        return "copie du NAS illisible"
    if not all(durees_proches(v["duree"], autre["duree"], kind) for v in nas):
        return "durée différente"
    if options["qualite"]:
        mine = max(v["rang"] for v in nas)
        if not mine or not autre["rang"]:
            return "qualité inconnue"
        if mine > autre["rang"]:
            return f"meilleure qualité sur le NAS ({mine}p contre {autre['rang']}p)"
    if options["langue"]:
        audio = {l for v in nas for l in v["audio"]}
        if "?" in audio or not audio:
            return "langue inconnue sur le NAS"
        lost = audio - set(autre["audio"])
        if lost:
            return "langue absente du gros serveur (" + ", ".join(sorted(lost)) + ")"
        if any("fra" in v["sous"] for v in nas) and "fra" not in autre["audio"] and "fra" not in autre["sous"]:
            return "sous-titres français absents du gros serveur"
    return None
