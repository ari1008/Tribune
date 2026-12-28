# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""The cleanup's web page: what is about to go, what stays, what went, and the settings."""
import hmac
import re
import secrets
import sys
import threading
import time
import urllib.parse
from datetime import datetime
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import serveurs
from menage import LECTURE_SEULE, ROBOT, Coffre, Veilleur
from serveurs import Panne

STYLE = """
:root{color-scheme:light dark;--fond:#f5f5f7;--carte:#fff;--texte:#1d1d1f;--doux:#5f5f66;--trait:#dcdce1;--action:#0a5fd0;--alerte:#b3261e;--ok:#1b7a3d}
@media(prefers-color-scheme:dark){:root{--fond:#111113;--carte:#1d1d20;--texte:#f2f2f4;--doux:#a5a5ad;--trait:#34343a;--action:#6cabff;--alerte:#ff8a80;--ok:#6bd492}}
*{box-sizing:border-box}body{margin:0;background:var(--fond);color:var(--texte);font:17px/1.45 system-ui,sans-serif}
main{max-width:44rem;margin:0 auto;padding:1.25rem 1rem 4rem}h1{font-size:1.6rem;margin:.5rem 0 1rem}h2{font-size:1.15rem;margin:0 0 .6rem}
section{background:var(--carte);border-radius:14px;padding:1rem;margin:0 0 1rem}p{margin:.4rem 0}.doux{color:var(--doux);font-size:.93rem}
.alerte{color:var(--alerte)}.ok{color:var(--ok)}ul{list-style:none;margin:0;padding:0}li{padding:.6rem 0;border-top:1px solid var(--trait);overflow-wrap:anywhere}
li:first-child{border-top:0}li span{display:block}label{display:block;margin:.8rem 0 .2rem}input,select,button{font:inherit;color:inherit}
input:not([type=checkbox]),select{width:100%;padding:.6rem;border:1px solid var(--trait);border-radius:9px;background:var(--fond)}
input[type=checkbox]{width:1.2rem;height:1.2rem;vertical-align:-.2rem;margin-right:.5rem}
button{min-height:44px;padding:.5rem 1rem;margin:.7rem .4rem 0 0;border:1px solid var(--trait);border-radius:10px;background:var(--fond);cursor:pointer}
button.fort{background:var(--action);border-color:var(--action);color:var(--carte);font-weight:600}a{color:var(--action)}
:focus-visible{outline:3px solid var(--action);outline-offset:2px}summary{cursor:pointer;font-weight:600}.code{font-size:2rem;letter-spacing:.25em;font-weight:700}
"""
ENTETES = {"Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
           "X-Content-Type-Options": "nosniff", "Referrer-Policy": "same-origin", "Cache-Control": "no-store"}
SESSION = 30 * 86400


def e(value):
    return escape(str(value), quote=True)


def taille(size):
    return f"{size / 1e9:.1f} Go".replace(".", ",") if size >= 1e8 else f"{size / 1e6:.0f} Mo"


def quand(stamp, heure=True):
    return time.strftime("%d/%m/%Y à %H:%M" if heure else "%d/%m/%Y", time.localtime(stamp))


def bouton(action, text, strong=False, **fields):
    hidden = "".join(f'<input type="hidden" name="{e(k)}" value="{e(v)}">' for k, v in fields.items())
    return f'<form method="post" action="{action}">{hidden}<button{" class=fort" if strong else ""}>{e(text)}</button></form>'


def pluriel(n, mot):
    return f"{n} {mot}{'s' if n > 1 else ''}"


def par_serie(rows):
    """(name, size, note) rows, the episodes of a show that share a note as one."""
    groups = {}
    for name, size, note in rows:
        found = re.fullmatch(r"(.+) S(\d{2,})E\d{2,}", name)
        groups.setdefault((f"{found[1]}, saison {int(found[2])}" if found else name, note, bool(found)), []).append((name, size))
    shown = []
    for (title, note, _), items in groups.items():
        total = sum(size or 0 for _, size in items)
        name = items[0][0] if len(items) == 1 else f"{title} ({pluriel(len(items), 'épisode')})"
        shown.append((name, ", ".join(x for x in (taille(total) if total else "", note) if x)))
    return shown


def liste(rows, empty):
    if not rows:
        return f'<p class="doux">{e(empty)}</p>'
    return "<ul>" + "".join(f'<li><span>{e(a)}</span><span class="doux">{e(b)}</span></li>' for a, b in rows) + "</ul>"


class Site:
    """The pages, apart from how they are served."""

    def __init__(self, coffre, veilleur, mot_de_passe):
        self.coffre, self.veilleur, self._secret = coffre, veilleur, mot_de_passe.encode()
        self.sessions, self._garde, self._essais = {}, threading.Lock(), []
        self.pin = None

    # --- Signing in to the page ---

    def entrer(self, password):
        """A new session, or None. Ten wrong passwords close the door for ten minutes."""
        with self._garde:
            now = time.time()
            self._essais = [t for t in self._essais if now - t < 600]
            if len(self._essais) >= 10:
                return None
            if not hmac.compare_digest(password.encode(), self._secret):
                self._essais.append(now)
                return None
            session = secrets.token_urlsafe(32)
            self.sessions = {s: end for s, end in self.sessions.items() if end > now} | {session: now + SESSION}
            return session

    def connu(self, session):
        return self.sessions.get(session, 0) > time.time()

    # --- Pages ---

    def porte(self, wrong=False):
        return f"""<h1>Ménage du NAS</h1><section><form method="post" action="/entrer">
<label for="m">Mot de passe</label><input id="m" name="mot" type="password" autocomplete="current-password" required autofocus>
{'<p class="alerte" role="alert">Ce mot de passe ne marche pas.</p>' if wrong else ''}<button class="fort">Entrer</button></form></section>"""

    def pret(self):
        c = self.coffre.config
        return bool(c.get("plex_jeton") and c.get("nas") and c.get("gros"))

    def accueil(self, message=""):
        with self.coffre.lock:
            c, state = self.coffre.config, self.coffre.etat
            waiting, kept, journal = list(state["attente"].values()), list(state["gardes"]), list(state["journal"][:200])
            collections = dict(state["collections"])
        options, on = c["options"], bool(c.get("actif"))
        out = [f"<h1>Ménage du NAS</h1>{message}"]
        if not self.pret():
            out.append('<section><h2>Pas encore réglé</h2><p>Relie ton Plex et le gros serveur pour commencer.</p><p><a href="/reglages">Ouvrir les réglages</a></p></section>')
            return "".join(out)
        if on:
            block = f'<h2 class="ok">Allumé</h2><p>Prochain passage : {self.veilleur.prochaine().strftime("%d/%m à %H:%M")}. Un titre est effacé {e(options["delai"])} jours après avoir été trouvé.</p>' + bouton("/arreter", "Tout arrêter", True)
        else:
            block = f'<h2>Éteint</h2><p>La liste se met à jour chaque nuit, mais rien n\'est effacé.</p><p class="doux">Si tu l\'allumes, les titres ci-dessous seront effacés du NAS après {e(options["delai"])} jours. Un fichier effacé ne revient pas.</p>' + bouton("/allumer", "Allumer le ménage", True)
        if self.veilleur.en_cours:
            block += '<p class="doux">Vérification en cours. Recharge la page dans un moment.</p>'
        else:
            block += bouton("/verifier", "Vérifier maintenant")
        if state.get("dernier"):
            block += f'<p class="doux">Dernière vérification : {quand(state["dernier"])}</p>'
        block += "".join(f'<p class="alerte" role="alert">{e(m)}</p>' for m in state.get("messages") or [])
        if not c.get("tautulli"):
            block += '<p class="alerte">Tautulli n\'est pas relié. Sans lui, je ne sais pas ce que la famille a regardé, donc rien n\'est effacé.</p>'
        if state.get("lecture_seule"):
            block += f'<p class="alerte" role="alert">{e(LECTURE_SEULE)}.</p>'
        out.append(f"<section>{block}</section>")

        missing = [(k, v) for k, v in collections.items() if not v["trouvee"] and k not in state["rien_a_garder"]]
        rows = [f'<li><span>{e(v["titre"])}</span><span class="doux">' + (f'{pluriel(v["nombre"], "titre")} à garder' if v["trouvee"] else "Pas de collection") + "</span></li>" for v in collections.values()]
        block = f'<h2>À ne jamais effacer</h2><p class="doux">Dans Plex, mets un film ou une série dans une collection nommée «&nbsp;{e(options["collection"])}&nbsp;». Fais-le dans chaque bibliothèque. Une playlist Plex du même nom marche aussi, si c\'est le propriétaire du NAS qui la crée.</p><ul>{"".join(rows)}</ul>'
        playlist = state.get("playlist")
        if playlist and playlist["trouvee"]:
            block += f'<p class="doux">Playlist : {pluriel(playlist["nombre"], "vidéo")} à garder</p>'
        elif playlist:
            block += '<p class="alerte">La playlist a disparu, donc rien n\'est effacé.</p>' + bouton("/playlist", "Je n'utilise plus la playlist")
        for key, value in missing:
            block += f'<p class="alerte">{e(value["titre"])} : collection absente, donc rien n\'y sera effacé.</p>' + bouton("/rien", f"Je n'ai rien à garder dans {value['titre']}", section=key)
        out.append(f"<section>{block}</section>")

        def rows_of(kinds):
            rows = []
            for w in sorted((w for w in waiting if w["genre"] in kinds and not w.get("pas_fini")), key=lambda w: w["depuis"]):
                start = max(w["depuis"], c.get("active_depuis") or 0, (c.get("enregistrements_depuis") or 0) if w["genre"] == "enregistrement" else 0)
                when = f"à partir du {quand(start + options['delai'] * 86400, False)}" if on else "quand tu l'allumeras"
                rows.append((w["nom"], w["taille"], when))
            return rows
        files, total = rows_of(("movie", "episode")), sum(w["taille"] for w in waiting if not w.get("pas_fini") and w["genre"] != "enregistrement")
        out.append(f'<section><h2>Bientôt effacés du NAS ({len(files)})</h2>' + (f'<p class="doux">{taille(total)} à gagner</p>' if files else "") + liste(par_serie(files), "Rien pour l'instant.") + "</section>")
        asked = rows_of(("demande",))
        out.append(f"<section><h2>Demandes bientôt retirées ({len(asked)})</h2>" + (liste(par_serie(asked), "Aucune pour l'instant.") if c.get("seerr") else '<p class="doux">Seerr n\'est pas relié.</p>') + "</section>")
        out.append(self._enregistrements(options, state, rows_of(("enregistrement",)), [k for k in kept if k.get("genre") == "enregistrement"]))
        kept = [k for k in kept if k.get("genre") != "enregistrement"]
        robots = sum(k["raison"] == ROBOT for k in kept)
        if robots:
            out.append(f'<section><h2>Radarr et Sonarr</h2><p>{pluriel(robots, "fichier")} en double {"restent" if robots > 1 else "reste"} sur le NAS, car Radarr ou Sonarr les suit et les retéléchargerait. Si presque toutes les demandes passent par eux, le ménage effacera donc peu de choses.</p></section>')
        out.append(f"<section><details><summary>Gardés, même si le gros serveur les a ({len(kept)})</summary>" + liste(par_serie([(k["nom"], 0, k["raison"]) for k in kept]), "Aucun.") + "</details></section>")
        out.append(f"<section><details><summary>Déjà retirés ({len(state['journal'])})</summary>" + liste(
            par_serie([(j["nom"], j["taille"], quand(j["date"], False) + {"demande": ", demande", "enregistrement": ", enregistrement"}.get(j["genre"], "")) for j in journal]), "Rien encore.") + "</details></section>")
        out.append('<p><a href="/reglages">Réglages</a></p>')
        return "".join(out)

    @staticmethod
    def _enregistrements(options, state, going, kept):
        chosen = (state.get("videos") or {}).get(options["enregistrements"])
        if not options["enregistrements"]:
            return '<section><h2>Enregistrements télé</h2><p class="doux">Suppression éteinte : ils restent tous. Pour l\'allumer, choisis leur bibliothèque dans les réglages.</p></section>'
        if not chosen:
            return '<section><h2>Enregistrements télé</h2><p class="alerte">Leur bibliothèque n\'a pas été trouvée, donc rien n\'y est effacé. Vérifie les réglages.</p></section>'
        return (f'<section><h2>Enregistrements télé bientôt effacés ({len(going)})</h2><p class="doux">Vus en entier, et plus regardés depuis {e(options["enregistrements_jours"])} jours.</p>'
                + liste(par_serie(going), "Rien pour l'instant.")
                + f"<details><summary>Enregistrements gardés ({len(kept)})</summary>" + liste(par_serie([(k["nom"], 0, k["raison"]) for k in kept]), "Aucun.") + "</details></section>")

    def reglages(self, message=""):
        c, options = self.coffre.config, self.coffre.config["options"]
        out = [f"<h1>Réglages</h1>{message}"]
        if self.pin:
            block = f'<p>Ouvre <a href="https://plex.tv/link" target="_blank" rel="noopener noreferrer">plex.tv/link</a> et tape ce code :</p><p class="code">{e(self.pin[1])}</p>' + bouton("/plex/fini", "C'est fait", True)
        elif c.get("plex_jeton"):
            block = '<p class="ok">Ton compte Plex est relié.</p>' + bouton("/plex/code", "Relier un autre compte")
        else:
            block = "<p>Relie le compte Plex qui possède ton NAS.</p>" + bouton("/plex/code", "Relier Plex", True)
        out.append(f"<section><h2>1. Plex</h2>{block}</section>")
        if c.get("plex_jeton"):
            out.append(f"<section>{self._serveurs()}</section>")
        saved = c.get("tautulli") or {}
        out.append(f"""<section><h2>3. Tautulli</h2><p class="doux">{'Relié.' if saved else "Il dit ce que chaque personne a regardé. Sans lui, rien n'est effacé."}</p>
<form method="post" action="/tautulli"><label for="tu">Adresse</label><input id="tu" name="url" value="{e(saved.get('url', ''))}" placeholder="http://192.168.1.20:8181" required>
<label for="tk">Clé d'API (Tautulli, Settings, Web Interface)</label><input id="tk" name="cle" type="password" autocomplete="off" required><button>Relier Tautulli</button></form></section>""")
        saved = c.get("seerr") or {}
        out.append(f"""<section><h2>4. Seerr</h2><p class="doux">{'Relié.' if saved else 'Pour retirer aussi les demandes. Tu peux passer cette étape.'}</p>
<form method="post" action="/seerr"><label for="su">Adresse</label><input id="su" name="url" value="{e(saved.get('url', ''))}" placeholder="http://192.168.1.20:5055" required>
<label for="sk">Clé d'API (Seerr, Paramètres, Général)</label><input id="sk" name="cle" type="password" autocomplete="off" required><button>Relier Seerr</button></form></section>""")
        videos = self.coffre.etat.get("videos") or {}
        pick = lambda key, text: f'<option value="{e(key)}"{" selected" if key == options["enregistrements"] else ""}>{e(text)}</option>'
        if options["enregistrements"] and options["enregistrements"] not in videos:
            videos = videos | {options["enregistrements"]: "Bibliothèque introuvable"}
        recordings = f"""<label for="r">Effacer les enregistrements télé déjà vus</label><select id="r" name="enregistrements">{pick("", "Non, tout garder")}{"".join(pick(k, "Oui, dans " + t) for k, t in videos.items())}</select>
<p class="doux">{"Un enregistrement part seulement si quelqu'un l'a fini et si personne ne l'a laissé en cours." if videos else "Crée d'abord dans Plex une bibliothèque « Autres vidéos », puis touche « Vérifier maintenant »."}</p>
<label for="rj">Jours à garder un enregistrement après l'avoir regardé (1 à 365)</label><input id="rj" name="enregistrements_jours" type="number" min="1" max="365" value="{e(options['enregistrements_jours'])}" required>"""
        check = lambda key: " checked" if options[key] else ""
        out.append(f"""<section><h2>5. Règles</h2><form method="post" action="/options">
<label for="d">Jours d'attente avant d'effacer (3 à 60)</label><input id="d" name="delai" type="number" min="3" max="60" value="{e(options['delai'])}" required>
<label for="v">Jours à garder un titre après l'avoir regardé (1 à 365)</label><input id="v" name="apres_vu" type="number" min="1" max="365" value="{e(options['apres_vu'])}" required>
{recordings}
<label for="n">Fichiers effacés par nuit, au plus (1 à 200)</label><input id="n" name="max_par_nuit" type="number" min="1" max="200" value="{e(options['max_par_nuit'])}" required>
<label for="h">Heure du passage (0 à 23)</label><input id="h" name="heure" type="number" min="0" max="23" value="{e(options['heure'])}" required>
<label for="k">Collection à ne jamais effacer</label><input id="k" name="collection" value="{e(options['collection'])}" maxlength="80" required>
<label><input type="checkbox" name="qualite"{check('qualite')}>Garder ma copie si elle est en meilleure qualité</label>
<label><input type="checkbox" name="langue"{check('langue')}>Garder ma copie si une langue manque sur le gros serveur</label><button>Enregistrer</button></form></section>
<p><a href="/">Retour</a></p>""")
        return "".join(out)

    def _serveurs(self):
        c = self.coffre.config
        try:
            found = serveurs.plex_serveurs(c["client"], c["plex_jeton"])
        except Panne as error:
            return f'<h2>2. Serveurs</h2><p class="alerte">Plex : {e(error)}</p>'
        big = c.get("gros") or {}
        option = lambda r, chosen: f'<option value="{e(r["clientIdentifier"])}"{" selected" if r["clientIdentifier"] == chosen else ""}>{e(r.get("name"))}</option>'
        mine = "".join(option(r, c.get("nas")) for r in found if r.get("owned") is True)
        others = "".join(option(r, big.get("id")) for r in found if r.get("owned") is False)
        out = "<h2>2. Serveurs</h2>"
        out += f'<form method="post" action="/nas"><label for="a">Le NAS à nettoyer</label><select id="a" name="id">{mine}</select><button>Choisir ce NAS</button></form>' if mine else '<p class="alerte">Ce compte ne possède aucun serveur Plex.</p>'
        out += f'<p class="doux">Gros serveur : {e(big["nom"])}. Il est seulement lu, jamais modifié.</p>' if big else ""
        if others:
            out += f'<form method="post" action="/gros"><label for="b">Le gros serveur, en Plex</label><select id="b" name="id">{others}</select><button>Choisir ce Plex</button></form>'
        out += """<details><summary>Le gros serveur est un Emby ou un Jellyfin</summary><form method="post" action="/emby"><label for="u">Adresse</label><input id="u" name="url" placeholder="https://..." required>
<label for="i">Nom d'utilisateur</label><input id="i" name="nom" autocomplete="off" required><label for="p">Mot de passe (il n'est pas gardé)</label><input id="p" name="mot" type="password" autocomplete="off"><button>Relier ce serveur</button></form></details>"""
        return out

    # --- Actions ---

    def changer_serveurs(self, **changes):
        """A new server starts over: turned off, with nothing waiting."""
        with self.coffre.lock:
            self.coffre.config.update(changes, actif=False)
            self.coffre.etat.update(attente={}, gardes=[], collections={}, rien_a_garder=[], playlist=None, lecture_seule=False, videos={})
            # Another server's libraries have other numbers.
            if "nas" in changes:
                self.coffre.config["options"]["enregistrements"] = ""
            self.coffre.sauver()

    def agir(self, path, form):
        """Does what a button asks, and returns the page to show next."""
        c = self.coffre.config
        if path in ("/plex/fini", "/nas", "/gros", "/emby", "/seerr", "/tautulli", "/options") and self.veilleur.en_cours:
            raise Panne("une vérification est en cours, réessaie dans un moment")
        if path == "/allumer":
            if not self.pret():
                raise Panne("finis d'abord les réglages")
            with self.coffre.lock:
                if not c.get("actif"):
                    c.update(actif=True, active_depuis=time.time())
                    self.coffre.sauver()
        elif path == "/arreter":
            with self.coffre.lock:
                c["actif"] = False
                self.coffre.sauver()
        elif path == "/verifier":
            self.veilleur.en_cours = True
            self.veilleur.demande.set()
        elif path == "/rien":
            with self.coffre.lock:
                key = form.get("section", "")
                known = self.coffre.etat["collections"].get(key)
                if known and not known["trouvee"] and key not in self.coffre.etat["rien_a_garder"]:
                    self.coffre.etat["rien_a_garder"].append(key)
                    self.coffre.sauver()
        elif path == "/playlist":
            with self.coffre.lock:
                if not (self.coffre.etat.get("playlist") or {"trouvee": True})["trouvee"]:
                    self.coffre.etat["playlist"] = None
                    self.coffre.sauver()
        elif path == "/plex/code":
            self.pin = serveurs.plex_code(c["client"])
            return "/reglages"
        elif path == "/plex/fini":
            token = serveurs.plex_jeton(c["client"], self.pin[0]) if self.pin else None
            if not token:
                raise Panne("Plex n'a pas encore reçu le code")
            self.pin = None
            self.changer_serveurs(plex_jeton=token, nas=None)
            return "/reglages"
        elif path in ("/nas", "/gros"):
            wanted = path == "/nas"
            found = next((r for r in serveurs.plex_serveurs(c["client"], c["plex_jeton"])
                          if r["clientIdentifier"] == form.get("id") and r.get("owned") is wanted), None)
            if not found:
                raise Panne("ce serveur n'est plus dans la liste")
            if wanted:
                self.changer_serveurs(nas=found["clientIdentifier"])
            else:
                self.changer_serveurs(gros={"genre": "plex", "id": found["clientIdentifier"], "nom": found.get("name") or "Plex"})
            return "/reglages"
        elif path == "/emby":
            self.changer_serveurs(gros=serveurs.emby_connexion(c["client"], form.get("url", ""), form.get("nom", ""), form.get("mot", "")))
            return "/reglages"
        elif path == "/tautulli":
            saved = {"url": form.get("url", "").strip().rstrip("/"), "cle": form.get("cle", "").strip()}
            if not saved["url"].startswith(("http://", "https://")):
                raise Panne("écris l'adresse de Tautulli en entier, avec http://")
            if not c.get("nas"):
                raise Panne("choisis d'abord le NAS")
            serveurs.Tautulli(saved).verifier(c["nas"])
            with self.coffre.lock:
                c["tautulli"] = saved
                self.coffre.sauver()
            return "/reglages"
        elif path == "/seerr":
            saved = {"url": form.get("url", "").strip().rstrip("/"), "cle": form.get("cle", "").strip()}
            if not saved["url"].startswith(("http://", "https://")):
                raise Panne("écris l'adresse de Seerr en entier, avec http://")
            serveurs.Seerr(saved).verifier()
            with self.coffre.lock:
                c["seerr"] = saved
                self.coffre.sauver()
            return "/reglages"
        elif path == "/options":
            self._options(form)
            return "/reglages"
        else:
            raise Panne("action inconnue")
        return "/"

    def _options(self, form):
        limits = {"delai": (3, 60), "apres_vu": (1, 365), "enregistrements_jours": (1, 365), "max_par_nuit": (1, 200), "heure": (0, 23)}
        try:
            new = {key: int(form.get(key, "")) for key in limits}
        except ValueError:
            raise Panne("un nombre n'est pas valable") from None
        name = " ".join(form.get("collection", "").split())
        if not name or any(not low <= new[key] <= high for key, (low, high) in limits.items()):
            raise Panne("une valeur n'est pas valable")
        with self.coffre.lock:
            options = self.coffre.config["options"]
            library = form.get("enregistrements", "")
            if library != options["enregistrements"]:
                if library and library not in (self.coffre.etat.get("videos") or {}):
                    raise Panne("cette bibliothèque n'est pas une bibliothèque de vidéos personnelles")
                # Turned on, or moved to another library: the whole wait starts now.
                self.coffre.config["enregistrements_depuis"] = time.time()
                options["enregistrements"] = library
            if name != options["collection"]:
                self.coffre.etat.update(collections={}, rien_a_garder=[], playlist=None)
            options.update(new, collection=name, qualite="qualite" in form, langue="langue" in form)
            self.coffre.sauver()


def gestionnaire(site):
    class Page(BaseHTTPRequestHandler):
        server_version, sys_version, timeout = "menage", "", 30

        def log_message(self, *_):
            pass

        def _session(self):
            for piece in (self.headers.get("Cookie") or "").split(";"):
                name, _, value = piece.strip().partition("=")
                if name == "menage":
                    return value
            return ""

        def _montrer(self, body, status=200):
            data = f'<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Ménage du NAS</title><style>{STYLE}</style></head><body><main>{body}</main></body></html>'.encode()
            self.send_response(status)
            for name, value in ENTETES.items():
                self.send_header(name, value)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _aller(self, path, cookie=None):
            self.send_response(303)
            self.send_header("Location", path)
            if cookie:
                self.send_header("Set-Cookie", f"menage={cookie}; Path=/; HttpOnly; SameSite=Strict; Max-Age={SESSION}")
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_GET(self):
            path = urllib.parse.urlsplit(self.path).path
            if path not in ("/", "/reglages"):
                return self._montrer("<h1>Page introuvable</h1>", 404)
            if not site.connu(self._session()):
                return self._montrer(site.porte())
            self._montrer(site.accueil() if path == "/" else site.reglages())

        def do_POST(self):
            path = urllib.parse.urlsplit(self.path).path
            length = self.headers.get("Content-Length") or "0"
            if not length.isdigit() or int(length) > 20_000:
                return self._montrer("<h1>Envoi refusé</h1>", 413)
            form = dict(urllib.parse.parse_qsl(self.rfile.read(int(length)).decode("utf-8", "replace"), keep_blank_values=True))
            # Another site can't press these buttons.
            origin = self.headers.get("Origin")
            if not origin or urllib.parse.urlsplit(origin).netloc != self.headers.get("Host"):
                return self._montrer("<h1>Envoi refusé</h1>", 403)
            if path == "/entrer":
                session = site.entrer(form.get("mot", ""))
                return self._aller("/", session) if session else self._montrer(site.porte(True), 403)
            if not site.connu(self._session()):
                return self._montrer(site.porte(), 403)
            try:
                self._aller(site.agir(path, form))
            except (Panne, KeyError, TypeError, ValueError) as error:
                text = str(error) if isinstance(error, Panne) else "réponse inattendue"
                note = f'<p class="alerte" role="alert">Ça n\'a pas marché : {e(text)}.</p>'
                self._montrer(site.accueil(note) if path in ("/allumer", "/arreter", "/verifier", "/rien", "/playlist") else site.reglages(note), 400)

    return Page


def demarrer(folder, password, port):
    if len(password) < 8:
        sys.exit("MENAGE_MOT_DE_PASSE doit faire au moins 8 caractères.")
    coffre = Coffre(folder)
    veilleur = Veilleur(coffre)
    veilleur.start()
    print(f"Ménage du NAS prêt sur le port {port}, {'allumé' if coffre.config.get('actif') else 'éteint'}.", flush=True)
    ThreadingHTTPServer(("", port), gestionnaire(Site(coffre, veilleur, password))).serve_forever()
