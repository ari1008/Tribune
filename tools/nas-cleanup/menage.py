# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""Deletes from the NAS the films and episodes the big server also has, and their Seerr requests.
When asked, it also deletes the TV recordings the family has finished with.

Whatever can't be read, checked or understood is kept."""
import json
import os
import threading
import time
import uuid
from datetime import date, datetime, timedelta

from regles import est_video, manque, meme_episode, meme_titre, normalise
from serveurs import Emby, Introuvable, LectureSeule, NasPlex, Panne, Plex, Seerr, Tautulli, plex_serveurs

JOUR = 86400
DEFAUTS = {"delai": 7, "apres_vu": 30, "max_par_nuit": 20, "qualite": True, "langue": True, "collection": "Ne pas supprimer", "heure": 4,
           "enregistrements": "", "enregistrements_jours": 30}
NUITS_MINIMUM = 3
ROBOT = "suivi par Radarr ou Sonarr, qui le retéléchargerait"
LECTURE_SEULE = ("Plex n'a pas pu effacer un fichier : le dossier des films est sans doute en lecture seule pour lui. "
                 "Dans le fichier Docker, la ligne des films de Plex ne doit pas finir par « :ro », et Plex doit avoir le droit d'écrire dans ce dossier")


class Coffre:
    """The settings and the state, each in one file that is replaced whole."""

    def __init__(self, folder):
        self.folder, self.lock = folder, threading.RLock()
        self.config = self._lire("reglages.json", {})
        self.etat = self._lire("etat.json", {})
        if "client" not in self.config:
            self.config["client"] = str(uuid.uuid4())
        self.config["options"] = DEFAUTS | self.config.get("options", {})
        for key, empty in (("attente", {}), ("gardes", []), ("journal", []), ("collections", {}), ("rien_a_garder", [])):
            self.etat.setdefault(key, empty)
        self.sauver()

    def _lire(self, name, empty):
        try:
            with open(os.path.join(self.folder, name), encoding="utf-8") as file:
                return json.load(file)
        except FileNotFoundError:
            return empty

    def sauver(self):
        with self.lock:
            for name, value in (("reglages.json", self.config), ("etat.json", self.etat)):
                path = os.path.join(self.folder, name)
                with open(os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as file:
                    json.dump(value, file, ensure_ascii=False, indent=1)
                    file.flush()
                    os.fsync(file.fileno())
                os.replace(path + ".new", path)


def nom(item):
    if item["type"] == "episode":
        return f"{item['serie_titre'] or '?'} S{item['saison'] or 0:02}E{item['numero'] or 0:02}"
    return item["titre"] + (f" ({item['annee']})" if item.get("annee") else "")


class Passage:
    """One night's work, on servers read afresh."""

    def __init__(self, coffre, maintenant=None):
        self.coffre, self.config, self.etat = coffre, coffre.config, coffre.etat
        self.options = dict(self.config["options"])
        self.maintenant = maintenant or time.time()
        self.jour = date.fromtimestamp(self.maintenant).isoformat()
        self.avant = dict(self.etat["attente"])
        self._episodes = {}
        self.demandes = []

    # --- Reading ---

    def ouvrir(self):
        config = self.config
        if not config.get("plex_jeton") or not config.get("nas") or not config.get("gros"):
            raise Panne("les réglages ne sont pas finis")
        resources = {r["clientIdentifier"]: r for r in plex_serveurs(config["client"], config["plex_jeton"])}
        if config["nas"] not in resources:
            raise Panne("le Plex du NAS n'est plus dans ton compte")
        self.nas = NasPlex(config["client"], resources[config["nas"]])
        big = config["gros"]
        if big["genre"] == "plex":
            if big["id"] not in resources:
                raise Panne("le gros serveur n'est plus dans ton compte Plex")
            if resources[big["id"]].get("owned") is not False:
                raise Panne("le gros serveur doit être celui de quelqu'un d'autre")
            self.gros = Plex(config["client"], resources[big["id"]])
            addresses = {self.gros.adresse_box} - {None}
        else:
            self.gros = Emby(big)
            addresses = self.gros.adresses
        # The NAS seen a second time would make every film look like a double.
        if self.gros.id == self.nas.id or self.nas.adresse_box in addresses:
            raise Panne("le gros serveur et le NAS sont au même endroit")
        self.seerr = Seerr(config["seerr"]) if config.get("seerr") else None
        self.tautulli = Tautulli(config["tautulli"]) if config.get("tautulli") else None

    def lire_nas(self):
        self.sections = self.nas.sections()
        self.films, self.episodes, self.series = [], [], {}
        self.enregistrements, everything = [], []
        with self.coffre.lock:
            self.etat["videos"] = {s["cle"]: s["titre"] for s in self.sections if s["videos"]}
        for section in self.sections:
            titles = self.nas.titres(section)
            everything += titles
            if section["videos"]:
                # Home videos are never doubles. Only the library chosen for the recordings is looked at.
                if section["cle"] == self.options["enregistrements"]:
                    self.enregistrements = titles
            elif section["type"] == "movie":
                self.films += titles
            else:
                self.series |= {t["cle"]: t for t in titles}
                self.episodes += self.nas.tous_les_episodes(section)
        self.par_fichier = {}
        # Every library counts here, home videos too: a file may be in two of them.
        for item in everything + self.episodes:
            for path, _ in item["fichiers"]:
                self.par_fichier.setdefault(path, set()).add(item["cle"])

    def lire_collections(self):
        """What must stay, by library. `None` for a library that hasn't said, whose files all stay."""
        self.proteges = {s["cle"]: self._collection(s) for s in self.sections}
        self.liste = self._playlist()

    def _playlist(self):
        """What the playlist keeps. It is optional, but once seen, its absence is a mistake: `None`, and all stays."""
        kept = self.nas.playlist(normalise, self.options["collection"])
        with self.coffre.lock:
            if kept is not None:
                self.etat["playlist"] = {"nombre": len(kept), "trouvee": True}
                return kept
            if self.etat.get("playlist"):
                self.etat["playlist"]["trouvee"] = False
                return None
            return set()

    def _collection(self, section):
        name, known = self.options["collection"], self.etat["collections"]
        kept = self.nas.collection(section, normalise, name)
        with self.coffre.lock:
            if kept is not None:
                known[section["cle"]] = {"titre": section["titre"], "nombre": len(kept), "trouvee": True}
                # Once there has been a collection, its absence is a mistake and not an answer.
                if section["cle"] in self.etat["rien_a_garder"]:
                    self.etat["rien_a_garder"].remove(section["cle"])
                return kept
            known[section["cle"]] = {"titre": section["titre"], "nombre": 0, "trouvee": False}
            return set() if section["cle"] in self.etat["rien_a_garder"] else None

    def est_protege(self, item):
        kept = self.proteges.get(item["section"])
        if kept is None:
            return f"la collection « {self.options['collection']} » manque dans cette bibliothèque"
        if self.liste is None:
            return f"la playlist « {self.options['collection']} » a disparu"
        if (kept | self.liste) & {item["cle"], item["serie"], item["saison_cle"]}:
            return f"dans « {self.options['collection']} »"
        return None

    def lire_gros(self):
        self.par_id = {}
        for title in self.gros.index():
            for source, value in title["ids"].items():
                self.par_id.setdefault((title["type"], source, value), []).append(title)

    def memes(self, title):
        """The big server's titles that share an id with this one, and whether one contradicts it."""
        found, doubt = {}, False
        for source, value in title["ids"].items():
            for other in self.par_id.get((title["type"], source, value), []):
                same = meme_titre(title["ids"], other["ids"])
                doubt |= same is None
                if same:
                    found[other["cle"]] = other
        return list(found.values()), doubt

    def episodes_du_gros(self, show):
        if show["cle"] not in self._episodes:
            self._episodes[show["cle"]] = self.gros.episodes(show)
        return self._episodes[show["cle"]]

    def candidats(self, item):
        """The big server's copies of an item, by id and never by name."""
        if item["type"] == "movie":
            return self.memes(item)
        # Specials are numbered differently from one server to the next.
        if not item["saison"] or item["serie"] not in self.series:
            return [], False
        shows, doubt = self.memes(self.series[item["serie"]])
        found = []
        for show in shows:
            for other in self.episodes_du_gros(show):
                same = meme_episode(item, other)
                doubt |= same is None
                if same:
                    found.append(other)
        return found, doubt

    def lisible(self, item, ver):
        """Reads the start and the middle of every file: listed isn't enough."""
        if not ver["parts"]:
            return False
        try:
            for part in ver["parts"]:
                if not part["present"] or not part["taille"] or part["taille"] < 1_000_000:
                    return False
                if not est_video(self.gros.extrait(item, ver, part, 0)) or not self.gros.extrait(item, ver, part, part["taille"] // 2):
                    return False
        except Panne:
            return False
        return True

    # --- Deciding ---

    def verdict(self, item, candidates, doubt, lire=True):
        """(why it stays, or None; the NAS's own sheet). Reads both sheets afresh, and with `lire` the other file too."""
        reason = self.est_protege(item)
        if reason:
            return reason, None
        if doubt:
            return "les deux serveurs ne sont pas d'accord sur le titre", None
        if any(len(self.par_fichier.get(path, ())) != 1 for path, _ in item["fichiers"]) or not item["fichiers"]:
            return "fichier commun à plusieurs épisodes", None
        if item["type"] == "movie" and item["edition"]:
            return f"édition spéciale ({item['edition']})", None
        if self.suivi_par_un_robot(item):
            return ROBOT, None
        mine = self.nas.fiche(item["cle"])
        if mine["fichiers"] != item["fichiers"] or not all(p["present"] for v in mine["versions"] for p in v["parts"]):
            return "le fichier du NAS vient de changer", mine
        reasons = []
        for other in candidates:
            try:
                sheet = self.gros.fiche(other["cle"])
            except Introuvable:
                continue
            for ver in sheet["versions"]:
                why = manque(mine["versions"], ver, item["type"], self.options)
                if why is None and (not lire or self.lisible(sheet, ver)):
                    return None, mine
                reasons.append(why or "la copie du gros serveur ne se lit pas")
        return (reasons[0] if reasons else "la copie du gros serveur a disparu"), mine

    def pas_fini(self, item, mine):
        """Why a title still has to be watched, or was too lately. By anyone in the family; unknown keeps it."""
        if not self.tautulli:
            return "Tautulli n'est pas relié, impossible de savoir qui l'a vu"
        if item["section"] not in self.suivies:
            return "Tautulli ne garde pas l'historique de cette bibliothèque"
        plays = [(when, whole) for when, whole, _ in self.tautulli.lectures(item["cle"])]
        # The owner can also mark a title watched without playing it.
        ended = [when for when, whole in plays if whole] + ([mine["vu_le"]] if mine["vues"] and mine["vu_le"] else [])
        if not ended:
            return "commencé, jamais terminé" if plays or mine["vu_le"] else "jamais regardé"
        free = max([when for when, _ in plays] + [mine["vu_le"]]) + self.options["apres_vu"] * JOUR
        if self.maintenant < free:
            return f"regardé il y a moins de {self.options['apres_vu']} jours, gardé jusqu'au {date.fromtimestamp(free):%d/%m/%Y}"
        return None

    # --- TV recordings: nothing to do with the big server ---

    def verdict_enregistrement(self, item):
        """(why a recording stays, or None; the NAS's own sheet)."""
        reason = self.est_protege(item)
        if reason:
            return reason, None
        # A film Plex has recognised isn't a recording: the wrong library may have been chosen.
        if item["type"] != "movie" or item["ids"]:
            return "reconnu comme un film, pas comme un enregistrement", None
        if not item["fichiers"] or any(len(self.par_fichier.get(path, ())) != 1 for path, _ in item["fichiers"]):
            return "fichier commun à plusieurs vidéos", None
        mine = self.nas.fiche(item["cle"])
        if mine["section"] != item["section"] or mine["fichiers"] != item["fichiers"] or not all(p["present"] for v in mine["versions"] for p in v["parts"]):
            return "le fichier du NAS vient de changer", mine
        return None, mine

    def enregistrement_utile(self, item, mine):
        """Why a recording is still needed: nobody has finished it, someone is in the middle of it, or it was too lately."""
        if not self.tautulli:
            return "Tautulli n'est pas relié, impossible de savoir qui l'a vu"
        if item["section"] not in self.suivies:
            return "Tautulli ne garde pas l'historique de cette bibliothèque"
        plays = self.tautulli.lectures(item["cle"])
        started, finished = {who for _, _, who in plays}, {who for _, whole, who in plays if whole}
        if None in started:
            return "Tautulli ne dit pas qui l'a regardé"
        marked = bool(mine["vues"] and mine["vu_le"])
        if marked and self.proprietaire is not None:
            finished.add(self.proprietaire)
        if not finished and not marked:
            return "commencé, jamais terminé" if started or mine["vu_le"] else "jamais regardé"
        if started - finished:
            return "quelqu'un l'a commencé sans le finir"
        days = self.options["enregistrements_jours"]
        free = max([when for when, _, _ in plays] + [mine["vu_le"]]) + days * JOUR
        if self.maintenant < free:
            return f"regardé il y a moins de {days} jours, gardé jusqu'au {date.fromtimestamp(free):%d/%m/%Y}"
        return None

    def trier_enregistrements(self, waiting, work):
        """What the recordings library can lose, and why the rest stays."""
        kept = []
        for item in self.enregistrements:
            reason, mine = self.verdict_enregistrement(item)
            if reason:
                kept.append({"nom": item["titre"], "raison": reason, "genre": "enregistrement"})
                continue
            key = f"{self.nas.id}/{item['cle']}/" + "|".join(sorted(p or "" for p, _ in item["fichiers"]))
            waiting[key] = self.compter(key, {"nom": item["titre"], "taille": sum(s or 0 for _, s in mine["fichiers"]), "genre": "enregistrement"})
            # As for a double, the wait runs meanwhile: a recording goes 30 days after it was watched, not 37.
            needed = self.enregistrement_utile(item, mine)
            if needed:
                waiting[key]["pas_fini"] = True
                kept.append({"nom": item["titre"], "raison": needed, "genre": "enregistrement"})
                continue
            work.append((key, item, None))
        return kept

    def suivi_par_un_robot(self, item):
        ids = item["ids"] if item["type"] == "movie" else self.series[item["serie"]]["ids"]
        kind = "movie" if item["type"] == "movie" else "tv"
        return any(self._robot(r) for r in self.demandes if self._est(r, kind, ids))

    @staticmethod
    def _robot(request):
        media = request.get("media") or {}
        return any(media.get(k) is not None for k in ("externalServiceId", "externalServiceId4k"))

    @staticmethod
    def _est(request, kind, ids):
        media = request.get("media") or {}
        return media.get("mediaType") == kind and any(
            value and str(value) == ids.get(source) for source, value in (("tmdb", media.get("tmdbId")), ("tvdb", media.get("tvdbId"))))

    # --- The night ---

    def compter(self, key, entry):
        """Adds tonight to a title's wait. A title that isn't found one night starts again."""
        old = self.avant.get(key)
        nights = old["nuits"] + (old["derniere"] != self.jour) if old else 1
        # What Plex once refused to delete goes last, so it never holds back the rest.
        if old and old.get("refus"):
            entry |= {"refus": True}
        return entry | {"depuis": old["depuis"] if old else self.maintenant, "nuits": nights, "derniere": self.jour}

    def echeance(self, entry):
        """When a title may go: the whole delay after it was found, and after the cleanup was turned on."""
        start = max(entry["depuis"], self.config.get("active_depuis") or self.maintenant)
        if entry["genre"] == "enregistrement":
            start = max(start, self.config.get("enregistrements_depuis") or self.maintenant)
        return start + self.options["delai"] * JOUR

    def mur(self, entry):
        return bool(self.config.get("actif")) and entry["nuits"] >= NUITS_MINIMUM and self.maintenant >= self.echeance(entry)

    def lancer(self):
        self.ouvrir()
        if self.seerr:
            self.seerr.verifier()
            self.demandes = self.seerr.demandes()
        if self.tautulli:
            self.tautulli.verifier(self.nas.id)
            self.suivies = self.tautulli.suivies()
            self.proprietaire = self.tautulli.proprietaire() if self.options["enregistrements"] else None
        self.lire_nas()
        self.lire_collections()
        self.lire_gros()
        waiting, kept, work = {}, [], []
        # The requests' wait stays written until their turn comes, in case the night stops before it.
        asked = {k: v for k, v in self.avant.items() if v["genre"] == "demande"}
        for item in self.films + self.episodes:
            candidates, doubt = self.candidats(item)
            if not candidates and not doubt:
                continue
            key = f"{self.nas.id}/{item['cle']}/" + "|".join(sorted(p or "" for p, _ in item["fichiers"]))
            # The big server's file is read the first night, then again right before deleting: not every night.
            reason, mine = self.verdict(item, candidates, doubt, lire=key not in self.avant)
            if reason:
                kept.append({"nom": nom(item), "raison": reason})
                continue
            size = sum(s or 0 for _, s in mine["fichiers"])
            waiting[key] = self.compter(key, {"nom": nom(item), "taille": size, "genre": item["type"]})
            # The double's wait runs while the family finishes watching.
            unseen = self.pas_fini(item, mine)
            if unseen:
                waiting[key]["pas_fini"] = True
                kept.append({"nom": nom(item), "raison": unseen})
                continue
            work.append((key, item, candidates))
        kept += self.trier_enregistrements(waiting, work)
        self.effaces, errors = set(), []
        if work and not any(e.get("refus") for e in waiting.values()):
            self.etat["lecture_seule"] = False
        due = sorted((w for w in work if self.mur(waiting[w[0]])), key=lambda w: (waiting[w[0]].get("refus", False), waiting[w[0]]["depuis"]))
        self._noter(waiting | asked, kept)
        if due and not self.nas.suppression_permise():
            errors.append("Plex n'autorise pas la suppression : coche « Autoriser la suppression de médias » dans ses réglages, page Bibliothèque")
            due = []
        for key, item, candidates in due[:self.options["max_par_nuit"]]:
            if not self.config.get("actif"):
                errors.append("arrêté pendant le passage")
                break
            try:
                reason = self.effacer(item, candidates)
            except LectureSeule:
                self.etat["lecture_seule"] = waiting[key]["refus"] = True
                continue
            except Panne as error:
                # One failure may be the disk or the network: the rest waits for tomorrow.
                errors.append(f"{nom(item)} : {error}")
                break
            entry = waiting.pop(key)
            if reason:
                kept.append({"nom": entry["nom"], "raison": reason, "genre": entry["genre"]})
            else:
                self.effaces.add(item["cle"])
                self._journal("enregistrement" if entry["genre"] == "enregistrement" else "fichier", entry["nom"], entry["taille"], [p for p, _ in item["fichiers"]])
            self._noter(waiting | asked, kept)
        if self.seerr:
            self.nettoyer_demandes(waiting, kept, errors)
        self._noter(waiting, kept)
        return errors

    def effacer(self, item, candidates):
        """Checks everything once more on the spot, then deletes. Returns why it stays, or None once gone."""
        section = next(s for s in self.sections if s["cle"] == item["section"])
        self.proteges[section["cle"]] = self._collection(section)
        self.liste = self._playlist()
        if candidates is None:
            reason, mine = self.verdict_enregistrement(item)
            reason = reason or self.enregistrement_utile(item, mine)
        else:
            reason, mine = self.verdict(item, candidates, False)
            reason = reason or self.pas_fini(item, mine)
        if reason:
            return reason
        if item["cle"] in self.nas.en_lecture():
            return "en cours de lecture"
        if not self.config.get("actif"):
            return "arrêté pendant le passage"
        self.nas.supprimer(item["cle"])
        return None

    # --- Requests ---

    def nettoyer_demandes(self, waiting, kept, errors):
        """Removes the requests for what the big server has and the NAS no longer does."""
        groups = {}
        for request in self.demandes:
            media = request.get("media") or {}
            if media.get("id") and media.get("tmdbId") and media.get("mediaType") in ("movie", "tv"):
                groups.setdefault(media["id"], []).append(request)
        removed = 0
        for media_id, requests in groups.items():
            ready = []
            for request in requests:
                try:
                    title = None if self._robot(request) else self.demande_inutile(request)
                except Panne as error:
                    errors.append(f"demande : {error}")
                    continue
                if not title:
                    continue
                key = f"demande/{request['id']}"
                waiting[key] = self.compter(key, {"nom": title, "taille": 0, "genre": "demande"})
                # The request of a film deleted tonight goes with it.
                if self.config.get("actif") and (self.vient_de_partir(request) or self.mur(waiting[key])):
                    ready.append((key, request, title))
            if not ready or removed >= self.options["max_par_nuit"] or not self.config.get("actif"):
                continue
            try:
                available = (requests[0]["media"].get("status") or 0) in (4, 5) or (requests[0]["media"].get("status4k") or 0) in (4, 5)
                if available and len(ready) == len(requests) and not self.sur_le_nas(requests[0]):
                    self.seerr.oublier_titre(media_id)
                else:
                    for _, request, _ in ready:
                        self.seerr.supprimer_demande(request["id"])
            except Panne as error:
                errors.append(str(error))
                return
            for key, _, title in ready:
                waiting.pop(key)
                removed += 1
                self._journal("demande", title, 0, [])

    def _titres_du_nas(self, request):
        kind = request["media"]["mediaType"]
        titles = self.films if kind == "movie" else self.series.values()
        return {t["cle"] for t in titles if self._est(request, kind, t["ids"])}

    def sur_le_nas(self, request, seasons=None):
        """What the NAS still has of a requested title, or of some of its seasons."""
        keys = self._titres_du_nas(request)
        if request["media"]["mediaType"] == "movie":
            return keys - self.effaces
        return {e["cle"] for e in self.episodes if e["serie"] in keys and (seasons is None or e["saison"] in seasons)} - self.effaces

    def vient_de_partir(self, request):
        keys = self._titres_du_nas(request)
        seasons = {s.get("seasonNumber") for s in request.get("seasons") or []}
        return bool(keys & self.effaces) or any(
            e["cle"] in self.effaces and e["serie"] in keys and e["saison"] in seasons for e in self.episodes)

    def demande_inutile(self, request):
        """The name of a request the big server answers in full, or None."""
        media = request["media"]
        kind = "movie" if media["mediaType"] == "movie" else "show"
        shows = [t for t in self.par_id.get((kind, "tmdb", str(media["tmdbId"])), [])]
        if not shows:
            return None
        if kind == "movie":
            if self.sur_le_nas(request):
                return None
            return next((nom(t) for t in shows if self.convient(t, request)), None)
        seasons = {s["seasonNumber"] for s in request.get("seasons") or []}
        if not seasons or 0 in seasons or self.sur_le_nas(request, seasons):
            return None
        for show in shows:
            episodes = self.episodes_du_gros(show)
            if all(self.saison_complete(request, episodes, n) for n in seasons):
                return f"{show['titre']}, saison " + ", ".join(map(str, sorted(seasons)))
        return None

    def saison_complete(self, request, episodes, number):
        wanted = self.seerr.saison(request["media"]["tmdbId"], number)
        # A season still on the air isn't finished with.
        if not wanted or any(not e.get("airDate") or e["airDate"][:10] > self.jour for e in wanted):
            return False
        mine = {e["numero"]: e for e in episodes if e["saison"] == number}
        numbers = [e["episodeNumber"] for e in wanted]
        return set(numbers) <= mine.keys() and all(self.convient(mine[n], request) for n in {min(numbers), max(numbers)})

    def convient(self, item, request):
        """Whether the big server's copy is what was asked for: it plays, in French, and in 4K for a 4K request."""
        try:
            sheet = self.gros.fiche(item["cle"])
        except Introuvable:
            return False
        for ver in sheet["versions"]:
            if request.get("is4k") and ver["rang"] < 2160:
                continue
            if self.options["langue"] and "fra" not in ver["audio"] + ver["sous"]:
                continue
            if self.lisible(sheet, ver):
                return True
        return False

    # --- Notes ---

    def _noter(self, waiting, kept):
        with self.coffre.lock:
            self.etat["attente"], self.etat["gardes"] = dict(waiting), list(kept)
            self.coffre.sauver()

    def _journal(self, kind, name, size, files):
        with self.coffre.lock:
            self.etat["journal"] = [{"date": self.maintenant, "genre": kind, "nom": name, "taille": size, "fichiers": files}] + self.etat["journal"][:1999]
            self.coffre.sauver()


class Veilleur(threading.Thread):
    """Runs the night's work once a day, and when asked."""

    def __init__(self, coffre):
        super().__init__(daemon=True)
        self.coffre, self.demande, self.en_cours = coffre, threading.Event(), False

    def prochaine(self, now=None):
        now = now or datetime.now()
        then = now.replace(hour=self.coffre.config["options"]["heure"], minute=0, second=0, microsecond=0)
        return then if then > now else then + timedelta(days=1)

    def run(self):
        while True:
            self.demande.wait(max(1.0, (self.prochaine() - datetime.now()).total_seconds()))
            self.demande.clear()
            self.passer()

    def passer(self):
        self.en_cours = True
        etat = self.coffre.etat
        try:
            errors = Passage(self.coffre).lancer()
        except Panne as error:
            errors = [f"Rien n'a été effacé : {error}."]
        except Exception as error:  # an answer of a shape never seen: stop, and say so
            errors = [f"Arrêt sur une erreur imprévue ({type(error).__name__})."]
            print(f"erreur imprévue : {type(error).__name__}: {error}", flush=True)
        finally:
            self.en_cours = False
        with self.coffre.lock:
            etat["dernier"], etat["messages"] = time.time(), errors
            self.coffre.sauver()


if __name__ == "__main__":
    import page
    page.demarrer(os.environ.get("MENAGE_DONNEES", "/data"), os.environ.get("MENAGE_MOT_DE_PASSE", ""), int(os.environ.get("MENAGE_PORT", "8765")))
