# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""The servers the cleanup talks to. Only `NasPlex` can delete a file; every other server is only read."""
import ipaddress
import json
import socket
import urllib.error
import urllib.parse
import urllib.request

PLEX_TV = "https://plex.tv"
PRODUCT = "Tribune Menage"
PAGE = 500
TIMEOUT = 30
SECRET_HEADERS = ("X-plex-token", "X-emby-token", "X-api-key", "Authorization", "X-emby-authorization")


class Panne(Exception):
    """Something can't be read. Whatever was going to be deleted isn't."""


class LectureSeule(Panne):
    """Plex couldn't delete the file itself."""


class Introuvable(Panne):
    """The server answered that the item doesn't exist."""


class _Redirections(urllib.request.HTTPRedirectHandler):
    """Follows a redirect of a read, and leaves the sign-in behind when it goes to another server."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if req.get_method() != "GET":
            return None
        new = super().redirect_request(req, fp, code, msg, headers, newurl)
        before, after = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(newurl)
        if new and (before.scheme, before.netloc) != (after.scheme, after.netloc):
            for name in SECRET_HEADERS:
                new.remove_header(name)
        return new


_opener = urllib.request.build_opener(_Redirections)


def appel(method, url, headers=None, body=None, limit=None, timeout=None):
    """(status, headers, data). Raises `Panne` when there is no answer, and never puts the address in the message."""
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(url, data=data, method=method)
    request.add_header("Accept", "application/json")
    if data is not None:
        request.add_header("Content-Type", "application/json")
    for name, value in (headers or {}).items():
        request.add_header(name, value)
    try:
        with _opener.open(request, timeout=timeout or TIMEOUT) as answer:
            return answer.status, answer.headers, answer.read(limit) if limit else answer.read()
    except urllib.error.HTTPError as error:
        with error:
            return error.code, error.headers, b""
    except (OSError, ValueError, urllib.error.URLError) as error:
        raise Panne(f"pas de réponse ({type(error).__name__})") from None
    except Exception as error:  # http.client's own errors: a truncated or unreadable answer
        raise Panne(f"réponse illisible ({type(error).__name__})") from None


def lire_json(method, url, headers=None, body=None, timeout=None):
    status, _, data = appel(method, url, headers, body, timeout=timeout)
    if status == 404:
        raise Introuvable("élément introuvable")
    if status in (401, 403):
        raise Panne("accès refusé, reconnecte ce serveur")
    if not 200 <= status < 300:
        raise Panne(f"erreur {status}")
    try:
        return json.loads(data)
    except ValueError:
        raise Panne("réponse illisible") from None


def adresse_publique(host):
    """The addresses of a name, when none of them is on the home network. `Panne` otherwise."""
    try:
        found = {info[4][0].split("%")[0] for info in socket.getaddrinfo(host, None)}
    except (OSError, UnicodeError):
        raise Panne("adresse introuvable") from None
    if not found or not all(ipaddress.ip_address(address).is_global for address in found):
        raise Panne("cette adresse est chez toi, or le gros serveur doit être ailleurs")
    return found


# --- One film or episode, whatever its server -------------------------------------------------------------------------

LANGUES = {"fr": "fra", "fre": "fra", "en": "eng", "ger": "deu", "de": "deu", "es": "spa", "it": "ita", "ja": "jpn",
           "pt": "por", "nl": "nld", "dut": "nld", "chi": "zho", "zh": "zho", "ko": "kor", "ru": "rus", "ar": "ara",
           "cze": "ces", "gre": "ell", "per": "fas", "rum": "ron", "slo": "slk", "ice": "isl", "alb": "sqi"}


def langue(code):
    code = (code or "").lower().split("-")[0]
    return None if code in ("", "und", "mis", "zxx", "unk") else LANGUES.get(code, code)


def rang(width, height):
    """2160, 1080, 720 or 480, and 0 when unknown. By width too: a wide film is 1920 x 800."""
    width, height = width or 0, height or 0
    if not width and not height:
        return 0
    for name, w, h in ((2160, 3200, 1800), (1080, 1800, 1000), (720, 1200, 700)):
        if width >= w or height >= h:
            return name
    return 480


def version(duration, width, height, streams, parts):
    """One file of an item. `streams` are (kind, language) with kind 'audio' or 'subtitle'."""
    return {"duree": duration, "rang": rang(width, height),
            "audio": sorted({l or "?" for k, l in streams if k == "audio"}),
            "sous": sorted({l for k, l in streams if k == "subtitle" and l}), "parts": parts}


# --- Plex -------------------------------------------------------------------------------------------------------------

def plex_headers(client, token=None):
    headers = {"X-Plex-Client-Identifier": client, "X-Plex-Product": PRODUCT, "X-Plex-Device-Name": PRODUCT}
    return headers | {"X-Plex-Token": token} if token else headers


def plex_code(client):
    """A code to type at plex.tv/link."""
    answer = lire_json("POST", f"{PLEX_TV}/api/v2/pins", plex_headers(client))
    return answer["id"], answer["code"]


def plex_jeton(client, pin):
    return lire_json("GET", f"{PLEX_TV}/api/v2/pins/{int(pin)}", plex_headers(client)).get("authToken")


def plex_serveurs(client, token):
    found = lire_json("GET", f"{PLEX_TV}/api/v2/resources?includeHttps=1&includeRelay=1", plex_headers(client, token))
    return [r for r in found if "server" in (r.get("provides") or "").split(",") and r.get("accessToken")]


def plex_ids(meta):
    """{'tmdb': '603'}. A source that names two ids is left out: it can't tell which film this is."""
    found = {}
    for guid in meta.get("Guid") or []:
        source, _, value = (guid.get("id") or "").partition("://")
        if source in ("tmdb", "imdb", "tvdb") and value:
            found.setdefault(source, set()).add(value)
    return {source: values.pop() for source, values in found.items() if len(values) == 1}


class Plex:
    """A Plex server, read only."""

    def __init__(self, client, resource):
        self.id = resource["clientIdentifier"]
        self.nom = resource.get("name") or "Plex"
        self.a_moi = resource.get("owned") is True
        self.adresse_box = resource.get("publicAddress")
        self._headers = plex_headers(client, resource["accessToken"])
        self._base = self._trouver(client, resource.get("connections") or [])

    def _trouver(self, client, connections):
        # A relay is slow, and an address at home is of use only for a server of one's own.
        usable = [c for c in connections if self.a_moi or not c.get("local")]
        usable.sort(key=lambda c: (bool(c.get("relay")), not c.get("local")))
        bases = [c["uri"] for c in usable if c.get("uri")]
        # Some boxes refuse to resolve plex.direct names: at home, the plain address is the way in.
        bases += [f"http://{c['address']}:{c['port']}" for c in usable if c.get("local") and c.get("address") and c.get("port")]
        for base in bases:
            try:
                # Without the token: whoever answers has yet to say it is this server.
                answer = lire_json("GET", f"{base}/identity", plex_headers(client), timeout=8)
                if answer["MediaContainer"]["machineIdentifier"] == self.id:
                    return base
            except (Panne, KeyError, TypeError):
                continue
        raise Panne(f"« {self.nom} » ne répond pas")

    def _get(self, path, **query):
        url = self._base + path + ("?" + urllib.parse.urlencode(query) if query else "")
        answer = lire_json("GET", url, self._headers)
        if not isinstance(answer, dict) or not isinstance(answer.get("MediaContainer"), dict):
            raise Panne("réponse illisible")
        return answer["MediaContainer"]

    def _tout(self, path, complet=True, **query):
        items, start = [], 0
        while True:
            page = self._get(path, **query, **{"X-Plex-Container-Start": start, "X-Plex-Container-Size": PAGE})
            found = page.get("Metadata") or []
            items += found
            start += len(found)
            total = page.get("totalSize", page.get("size", 0))
            if start >= total:
                return items
            if not found:
                if complet:
                    raise Panne("liste incomplète")
                return items

    def sections(self):
        # Without an agent, a library holds home videos: that is where the TV recordings are.
        return [{"cle": str(d["key"]), "type": d["type"], "titre": d.get("title") or "",
                 "videos": d["type"] == "movie" and (d.get("agent") or "").endswith(".agents.none")}
                for d in self._get("/library/sections").get("Directory") or [] if d.get("type") in ("movie", "show")]

    def titres(self, section, complet=True):
        """The films of a library, or its shows."""
        kind = {"movie": 1, "show": 2}[section["type"]]
        return [self._titre(m, section) for m in
                self._tout(f"/library/sections/{section['cle']}/all", complet, type=kind, includeGuids=1)]

    def index(self):
        return [t for s in self.sections() for t in self.titres(s, complet=False)]

    def episodes(self, show):
        return [self._titre(m) for m in self._tout(f"/library/metadata/{show['cle']}/allLeaves", False, includeGuids=1)]

    def fiche(self, cle):
        """An item as it is now, its files checked on the disk."""
        found = self._get(f"/library/metadata/{urllib.parse.quote(cle, safe='')}", checkFiles=1, includeGuids=1).get("Metadata") or []
        if len(found) != 1:
            raise Introuvable("élément introuvable")
        meta = found[0]
        item = self._titre(meta)
        item["versions"] = [self._version(m, meta) for m in meta.get("Media") or []]
        return item

    @staticmethod
    def _titre(m, section=None):
        episode = m.get("type") == "episode"
        return {"cle": str(m["ratingKey"]), "type": m.get("type"), "titre": m.get("title") or "?", "annee": m.get("year"),
                "ids": plex_ids(m), "serie": str(m.get("grandparentRatingKey") or "") or None,
                "saison_cle": str(m.get("parentRatingKey") or "") or None if episode else None,
                "serie_titre": m.get("grandparentTitle"), "saison": m.get("parentIndex") if episode else None,
                "numero": m.get("index") if episode else None, "edition": m.get("editionTitle"),
                "vu_le": m.get("lastViewedAt") or 0, "vues": m.get("viewCount") or 0, "section": section["cle"] if section else str(m.get("librarySectionID") or ""),
                "fichiers": [[p.get("file"), p.get("size")] for media in m.get("Media") or [] for p in media.get("Part") or []]}

    @staticmethod
    def _version(media, meta):
        parts = media.get("Part") or []
        streams = [({2: "audio", 3: "subtitle"}.get(s.get("streamType")), langue(s.get("languageCode")))
                   for p in parts for s in p.get("Stream") or []]
        duration = (media.get("duration") or meta.get("duration") or 0) / 1000
        width, height = media.get("width"), media.get("height")
        return version(duration, width, height, streams,
                       [{"cle": p.get("key"), "taille": p.get("size"),
                         "present": p.get("exists") is not False and p.get("accessible") is not False} for p in parts])

    def extrait(self, item, ver, part, start):
        if not part["cle"]:
            raise Panne("fichier illisible")
        return self._octets(self._base + part["cle"], self._headers, start)

    @staticmethod
    def _octets(url, headers, start):
        status, _, data = appel("GET", url, headers | {"Range": f"bytes={start}-{start + 65535}"}, limit=65536)
        if status != 206 and not (status == 200 and start == 0):
            raise Panne(f"fichier illisible (erreur {status})")
        return data


class NasPlex(Plex):
    """The NAS: the one server whose files can be deleted."""

    def __init__(self, client, resource):
        super().__init__(client, resource)
        if not self.a_moi:
            raise Panne(f"« {self.nom} » ne t'appartient pas : rien n'y sera supprimé")

    def suppression_permise(self):
        value = self._get("/").get("allowMediaDeletion")
        return value in (True, 1, "1")

    def tous_les_episodes(self, section):
        return [self._titre(m, section) for m in
                self._tout(f"/library/sections/{section['cle']}/all", type=4, includeGuids=1)]

    def collection(self, section, normalise, nom):
        """The keys kept by the collection of that name in a library, or None when it has none."""
        rows = self._tout(f"/library/sections/{section['cle']}/collections")
        return self._contenu(rows, "/library/collections/{}/children", "childCount", normalise, nom)

    def playlist(self, normalise, nom):
        """The keys kept by the owner's playlist of that name, or None. Plex shows nobody else's playlists."""
        return self._contenu(self._tout("/playlists", playlistType="video"), "/playlists/{}/items", "leafCount", normalise, nom)

    def _contenu(self, rows, path, count, normalise, nom):
        kept = [r for r in rows if normalise(r.get("title") or "") == normalise(nom)]
        if not kept:
            return None
        keys = set()
        for row in kept:
            children = self._tout(path.format(row["ratingKey"]))
            if row.get(count) is not None and len(children) < int(row[count]):
                raise Panne(f"« {nom} » n'a pas pu être lu en entier")
            keys |= {str(c["ratingKey"]) for c in children}
        return keys

    def en_lecture(self):
        rows = self._get("/status/sessions").get("Metadata") or []
        return {str(r["ratingKey"]) for r in rows if r.get("ratingKey")}

    def supprimer(self, cle):
        """Deletes a film or an episode, and its files. Raises unless the server then says it is gone."""
        if not self.a_moi:
            raise Panne("ce serveur ne t'appartient pas")
        status, _, _ = appel("DELETE", f"{self._base}/library/metadata/{urllib.parse.quote(cle, safe='')}", self._headers, timeout=120)
        if status == 403:
            raise Panne("Plex refuse la suppression : autorise-la dans ses réglages")
        if status in (400, 500):
            # What Plex answers when the disk refuses, a read-only folder above all.
            raise LectureSeule("Plex n'a pas pu effacer le fichier")
        if not 200 <= status < 300:
            raise Panne(f"Plex n'a pas supprimé (erreur {status})")
        try:
            left = self.fiche(cle)
        except Introuvable:
            return
        if left["versions"] and not any(p["present"] for v in left["versions"] for p in v["parts"]):
            return  # in Plex's trash, its files gone
        raise Panne("Plex dit avoir supprimé, mais l'élément est encore là")


# --- Emby and Jellyfin ------------------------------------------------------------------------------------------------

def emby_connexion(client, url, user, password):
    """Signs in, and returns what to keep: never the password."""
    parts = urllib.parse.urlsplit(url.strip().rstrip("/"))
    if parts.scheme not in ("http", "https") or not parts.hostname or parts.username:
        raise Panne("écris l'adresse en entier, avec https://")
    adresse_publique(parts.hostname)
    base = f"{parts.scheme}://{parts.netloc}{parts.path}"
    sign = f'MediaBrowser Client="{PRODUCT}", Device="NAS", DeviceId="{client}", Version="1"'
    answer = lire_json("POST", f"{base}/Users/AuthenticateByName", {"Authorization": sign, "X-Emby-Authorization": sign},
                       {"Username": user, "Pw": password})
    info = lire_json("GET", f"{base}/System/Info/Public")
    return {"genre": "emby", "url": base, "jeton": answer["AccessToken"], "utilisateur": answer["User"]["Id"],
            "id": info["Id"], "nom": info.get("ServerName") or "Emby"}


class Emby:
    """An Emby or Jellyfin server, read only."""

    def __init__(self, saved):
        self.id, self.nom, self._base, self._user = saved["id"], saved["nom"], saved["url"], saved["utilisateur"]
        self.adresses = adresse_publique(urllib.parse.urlsplit(self._base).hostname)
        self._headers = {"X-Emby-Token": saved["jeton"]}
        if lire_json("GET", f"{self._base}/System/Info/Public").get("Id") != self.id:
            raise Panne(f"« {self.nom} » n'est plus le même serveur, reconnecte-le")

    def _tout(self, path, **query):
        items = []
        while True:
            page = lire_json("GET", f"{self._base}/{path}?" + urllib.parse.urlencode(query | {"StartIndex": len(items), "Limit": PAGE}), self._headers)
            found = page.get("Items") or []
            items += found
            if not found or len(items) >= page.get("TotalRecordCount", 0):
                return items

    def index(self):
        rows = self._tout(f"Users/{self._user}/Items", Recursive="true", IncludeItemTypes="Movie,Series", Fields="ProviderIds")
        return [self._titre(r) for r in rows if r.get("LocationType") != "Virtual"]

    def episodes(self, show):
        rows = self._tout(f"Shows/{show['cle']}/Episodes", UserId=self._user, Fields="ProviderIds")
        # A double episode is one item that stands for two: only its first number is known here.
        return [self._titre(r) for r in rows if r.get("LocationType") != "Virtual" and not r.get("IsMissing")]

    def fiche(self, cle):
        row = lire_json("GET", f"{self._base}/Users/{self._user}/Items/{urllib.parse.quote(cle, safe='')}", self._headers)
        item = self._titre(row)
        item["versions"] = []
        for source in row.get("MediaSources") or []:
            streams = source.get("MediaStreams") or []
            video = next((s for s in streams if s.get("Type") == "Video"), {})
            item["versions"].append(version(
                (source.get("RunTimeTicks") or row.get("RunTimeTicks") or 0) / 10_000_000, video.get("Width"), video.get("Height"),
                [({"Audio": "audio", "Subtitle": "subtitle"}.get(s.get("Type")), langue(s.get("Language"))) for s in streams],
                [{"cle": source.get("Id"), "taille": source.get("Size"), "present": True}]))
        return item

    @staticmethod
    def _titre(r):
        ids = {k.lower(): str(v) for k, v in (r.get("ProviderIds") or {}).items() if v and k.lower() in ("tmdb", "imdb", "tvdb")}
        return {"cle": str(r["Id"]), "type": {"Movie": "movie", "Series": "show", "Episode": "episode"}.get(r.get("Type")),
                "titre": r.get("Name") or "?", "annee": r.get("ProductionYear"), "ids": ids, "serie": r.get("SeriesId"),
                "serie_titre": r.get("SeriesName"), "saison": r.get("ParentIndexNumber"), "numero": r.get("IndexNumber")}

    def extrait(self, item, ver, part, start):
        query = urllib.parse.urlencode({"static": "true", "MediaSourceId": part["cle"] or ""})
        return Plex._octets(f"{self._base}/Videos/{urllib.parse.quote(item['cle'], safe='')}/stream?{query}", self._headers, start)


# --- Tautulli: who watched what, for the whole family -------------------------------------------------------------------

class Tautulli:
    def __init__(self, saved):
        self._base, self._headers = saved["url"].rstrip("/") + "/api/v2", {"X-Api-Key": saved["cle"]}

    def _get(self, command, **query):
        answer = lire_json("GET", f"{self._base}?" + urllib.parse.urlencode({"cmd": command} | query), self._headers).get("response") or {}
        if answer.get("result") != "success":
            raise Panne("Tautulli refuse de répondre")
        return answer.get("data")

    def _table(self, command, **query):
        rows = []
        while True:
            page = self._get(command, start=len(rows), length=PAGE, **query)
            found = page["data"]
            rows += found
            if len(rows) >= page["recordsFiltered"]:
                return rows
            if not found:
                raise Panne("l'historique de Tautulli est incomplet")

    def verifier(self, nas):
        if (self._get("get_server_info") or {}).get("pms_identifier") != nas:
            raise Panne("Tautulli suit un autre serveur que le NAS")

    def suivies(self):
        """The libraries whose history is kept for everyone, by key."""
        for user in self._table("get_users_table"):
            if int(user["keep_history"]) != 1:
                raise Panne(f"Tautulli ne garde pas l'historique de {user.get('friendly_name') or 'quelqu’un'}")
        return {str(s["section_id"]) for s in self._table("get_libraries_table") if int(s["keep_history"]) == 1}

    def proprietaire(self):
        """The NAS owner's id, whose marks in Plex count as having watched. None when Tautulli doesn't say."""
        found = [str(u["user_id"]) for u in self._get("get_users") or [] if int(u.get("is_admin") or 0) == 1]
        return found[0] if len(found) == 1 else None

    def lectures(self, cle):
        """Each time anyone played an item: (when it stopped, whether it was watched to the end, who)."""
        rows = self._table("get_history", rating_key=cle, grouping=0, include_activity=0, include_archived=1)
        return [(int(r.get("stopped") or r["date"]), float(r["watched_status"]) == 1, None if r.get("user_id") is None else str(r["user_id"])) for r in rows if str(r["rating_key"]) == cle]


# --- Seerr ------------------------------------------------------------------------------------------------------------

class Seerr:
    def __init__(self, saved):
        self._base, self._headers = saved["url"].rstrip("/") + "/api/v1", {"X-Api-Key": saved["cle"]}

    def verifier(self):
        me = lire_json("GET", f"{self._base}/auth/me", self._headers)
        # 2 is Seerr's administrator, 16 the right to manage requests.
        if not int(me.get("permissions") or 0) & (2 | 16):
            raise Panne("cette clé ne peut pas gérer les demandes")

    def demandes(self):
        found = []
        while True:
            page = lire_json("GET", f"{self._base}/request?take=100&skip={len(found)}&filter=all&sort=added", self._headers)
            rows = page.get("results") or []
            found += rows
            if not rows or len(found) >= (page.get("pageInfo") or {}).get("results", 0):
                return found

    def saison(self, tmdb, number):
        return lire_json("GET", f"{self._base}/tv/{int(tmdb)}/season/{int(number)}", self._headers).get("episodes") or []

    def _supprimer(self, path):
        status, _, _ = appel("DELETE", f"{self._base}/{path}", self._headers)
        if status not in (204, 404):
            raise Panne(f"Seerr n'a pas supprimé la demande (erreur {status})")

    def supprimer_demande(self, ident):
        self._supprimer(f"request/{int(ident)}")

    def oublier_titre(self, ident):
        """Forgets a title, its requests with it, so it no longer shows as available."""
        self._supprimer(f"media/{int(ident)}")
