# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""Pretend plex.tv, Plex, Emby and Seerr servers, for the tests only."""
import json
import re
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VIDEO = b"\x1a\x45\xdf\xa3" + b"\0" * 70000


def film(key, title, tmdb, w=1920, h=800, minutes=120, audio=("fra", "eng"), subs=(), size=5_000_000_000, **more):
    ids = {"tmdb": tmdb} if isinstance(tmdb, str) else tmdb or {}
    return {"key": key, "type": "movie", "title": title, "ids": ids, "w": w, "h": h, "s": minutes * 60, "audio": audio,
            "subs": subs, "size": size, "file": f"/media/films/{key}.mkv", "section": "1"} | more


def serie(key, title, tmdb, seasons, **more):
    """A show and its episodes, `seasons` being {1: 3}."""
    show = {"key": key, "type": "show", "title": title, "ids": {"tmdb": tmdb}, "section": "2"}
    return [show] + [film(f"{key}{s:02}{n:02}", f"Episode {n}", None, minutes=45, type="episode", show=key, showtitle=title,
                          season=s, number=n, section="2", seasonkey=f"{key}s{s}") | more
                     for s, count in seasons.items() for n in range(1, count + 1)]


class Faux:
    def __init__(self):
        self.appels, self.panne, self.muet = [], None, set()
        faux = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def _any(self):
                url = urllib.parse.urlsplit(self.path)
                query = dict(urllib.parse.parse_qsl(url.query))
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                faux.appels.append((self.command, url.path))
                if faux.panne or any(m in url.path for m in faux.muet):
                    status, answer = 500, {}
                else:
                    status, answer = faux.repondre(self.command, url.path, query, json.loads(body) if body else None, self.headers)
                data = answer if isinstance(answer, bytes) else json.dumps(answer).encode()
                self.send_response(status)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            do_GET = do_POST = do_DELETE = do_PUT = _any

        self.serveur = ThreadingHTTPServer(("127.0.0.1", 0), H)
        self.serveur.daemon_threads = True
        threading.Thread(target=self.serveur.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.serveur.server_port}"

    def fermer(self):
        self.serveur.shutdown()
        self.serveur.server_close()

    def supprimes(self):
        return [path for method, path in self.appels if method == "DELETE"]


class FauxPlex(Faux):
    def __init__(self, ident, items, owned):
        super().__init__()
        self.ident, self.items, self.owned = ident, {i["key"]: i for i in items}, owned
        self.collections, self.lecture, self.permis, self.illisibles, self.menteur = {}, [], 1, set(), False
        self.playlists, self.lecture_seule, self.videos = {}, False, []

    def resource(self, ip):
        return {"clientIdentifier": self.ident, "name": self.ident, "provides": "server", "owned": self.owned, "accessToken": "t-" + self.ident,
                "publicAddress": ip, "connections": [{"uri": self.url, "local": self.owned, "relay": False}]}

    def meta(self, i, full=False):
        m = {"ratingKey": i["key"], "type": i["type"], "title": i["title"], "librarySectionID": int(i["section"]),
             "Guid": [{"id": f"{k}://{v}"} for k, v in i["ids"].items()]}
        if i["type"] == "show":
            return m
        part = {"key": f"/library/parts/{i['key']}/file.mkv", "file": i["file"], "size": i["size"]}
        if full:
            part |= {"exists": i.get("exists", True), "accessible": True, "Stream": [{"streamType": 2, "languageCode": a} for a in i["audio"]] + [{"streamType": 3, "languageCode": a} for a in i["subs"]]}
        m |= {"duration": i["s"] * 1000, "Media": [{"duration": i["s"] * 1000, "width": i["w"], "height": i["h"], "Part": [part]}]}
        for ours, theirs in (("edition", "editionTitle"), ("seen", "lastViewedAt"), ("views", "viewCount"), ("show", "grandparentRatingKey"), ("showtitle", "grandparentTitle"),
                             ("season", "parentIndex"), ("number", "index"), ("seasonkey", "parentRatingKey")):
            if ours in i:
                m[theirs] = i[ours]
        return m

    def repondre(self, method, path, q, body, headers):
        box = lambda rows, **more: (200, {"MediaContainer": {"size": len(rows), "totalSize": len(rows), "Metadata": rows[int(q.get("X-Plex-Container-Start", 0)):][:int(q.get("X-Plex-Container-Size", 9999))]} | more})
        if path == "/identity":
            return 200, {"MediaContainer": {"machineIdentifier": self.ident}}
        if headers.get("X-Plex-Token") != "t-" + self.ident:
            return 401, {}
        if path == "/":
            return 200, {"MediaContainer": {"allowMediaDeletion": self.permis}}
        if path == "/library/sections":
            return 200, {"MediaContainer": {"Directory": [{"key": "1", "type": "movie", "title": "Films"}, {"key": "2", "type": "show", "title": "Séries"}] + self.videos}}
        if path == "/playlists":
            return box([{"ratingKey": f"p{n}", "title": t, "leafCount": len(keys)} for n, (t, keys) in enumerate(self.playlists.items())])
        if m := re.fullmatch(r"/playlists/p(\d)/items", path):
            return box([{"ratingKey": k} for k in list(self.playlists.values())[int(m[1])]])
        if path == "/status/sessions":
            return box([{"ratingKey": k} for k in self.lecture])
        if m := re.fullmatch(r"/library/sections/(\d)/all", path):
            kind = {"1": "movie", "2": "show", "4": "episode"}[q["type"]]
            return box([self.meta(i) for i in self.items.values() if i["type"] == kind and i["section"] == m[1]])
        if m := re.fullmatch(r"/library/sections/(\d)/collections", path):
            return box([{"ratingKey": f"c{m[1]}", "title": t, "childCount": len(keys)} for t, keys in self.collections.get(m[1], {}).items()])
        if m := re.fullmatch(r"/library/collections/c(\d)/children", path):
            return box([{"ratingKey": k} for k in next(iter(self.collections[m[1]].values()))])
        if m := re.fullmatch(r"/library/metadata/(\w+)/allLeaves", path):
            return box([self.meta(i) for i in self.items.values() if i.get("show") == m[1]])
        if m := re.fullmatch(r"/library/metadata/(\w+)", path):
            if m[1] not in self.items:
                return 404, {}
            if method == "DELETE":
                if not self.permis:
                    return 403, {}
                if self.lecture_seule:
                    return 400, {}
                if not self.menteur:
                    del self.items[m[1]]
                return 200, {}
            return box([self.meta(self.items[m[1]], True)])
        if m := re.fullmatch(r"/library/parts/(\w+)/file.mkv", path):
            return (404, {}) if m[1] in self.illisibles else (206, VIDEO[:65536])
        return 404, {}


class FauxPlexTV(Faux):
    def __init__(self, resources):
        super().__init__()
        self.resources, self.valide = resources, False

    def repondre(self, method, path, q, body, headers):
        if path == "/api/v2/pins":
            return 201, {"id": 7, "code": "ABCD"}
        if path == "/api/v2/pins/7":
            return 200, {"authToken": "compte" if self.valide else None}
        return (200, self.resources) if headers.get("X-Plex-Token") == "compte" else (401, {})


class FauxEmby(Faux):
    def __init__(self, items):
        super().__init__()
        self.items = {i["key"]: i for i in items}

    def row(self, i):
        r = {"Id": i["key"], "Name": i["title"], "Type": {"movie": "Movie", "show": "Series", "episode": "Episode"}[i["type"]],
             "ProviderIds": {k.capitalize(): v for k, v in i["ids"].items()}, "SeriesId": i.get("show"), "ParentIndexNumber": i.get("season"), "IndexNumber": i.get("number")}
        if i["type"] != "show":
            r["MediaSources"] = [{"Id": "ms" + i["key"], "Size": i["size"], "RunTimeTicks": i["s"] * 10_000_000, "MediaStreams":
                                  [{"Type": "Video", "Width": i["w"], "Height": i["h"]}] + [{"Type": "Audio", "Language": a} for a in i["audio"]]}]
        return r

    def repondre(self, method, path, q, body, headers):
        if path == "/System/Info/Public":
            return 200, {"Id": "emby-gros", "ServerName": "Gros Emby"}
        if path == "/Users/AuthenticateByName":
            return (200, {"AccessToken": "e", "User": {"Id": "u"}}) if body["Pw"] == "bon" else (401, {})
        if headers.get("X-Emby-Token") != "e":
            return 401, {}
        rows = None
        if path == "/Users/u/Items":
            rows = [i for i in self.items.values() if i["type"] != "episode"]
        elif m := re.fullmatch(r"/Shows/(\w+)/Episodes", path):
            rows = [i for i in self.items.values() if i.get("show") == m[1]]
        if rows is not None:
            start = int(q["StartIndex"])
            return 200, {"Items": [self.row(i) for i in rows][start:start + int(q["Limit"])], "TotalRecordCount": len(rows)}
        if m := re.fullmatch(r"/Users/u/Items/(\w+)", path):
            return (200, self.row(self.items[m[1]])) if m[1] in self.items else (404, {})
        return (206, VIDEO[:65536]) if path.startswith("/Videos/") else (404, {})


class FauxTautulli(Faux):
    """`vues` is {rating key: [(when it stopped, watched_status, who)]}, `who` being 1, the owner, when left out; a key it doesn't name was finished long ago."""

    def __init__(self, serveur, debut):
        super().__init__()
        self.ident, self.debut, self.vues, self.garde, self.sections = serveur, debut, {}, 1, {"1": 1, "2": 1}

    def repondre(self, method, path, q, body, headers):
        if headers.get("X-Api-Key") != "t":
            return 401, {"response": {"result": "error", "message": "Invalid apikey", "data": {}}}
        if q["cmd"] == "get_server_info":
            return 200, {"response": {"result": "success", "data": {"pms_identifier": self.ident}}}
        if q["cmd"] == "get_users":
            return 200, {"response": {"result": "success", "data": [{"user_id": "1", "is_admin": 1}, {"user_id": "2", "is_admin": 0}]}}
        if q["cmd"] == "get_users_table":
            rows = [{"user_id": 1, "friendly_name": "Maman", "keep_history": self.garde}]
        elif q["cmd"] == "get_libraries_table":
            rows = [{"section_id": int(k), "keep_history": v} for k, v in self.sections.items()]
        else:
            rows = [{"rating_key": int(q["rating_key"]), "date": when - 9, "stopped": when, "watched_status": status, "user_id": who[0] if who else 1}
                    for when, status, *who in self.vues.get(q["rating_key"], [(self.debut - 40 * 86400, 1)])]
        start = int(q["start"])
        return 200, {"response": {"result": "success", "data": {"recordsFiltered": len(rows), "data": rows[start:start + int(q["length"])]}}}


class FauxSeerr(Faux):
    def __init__(self, requests=()):
        super().__init__()
        self.requests, self.dates = {r["id"]: r for r in requests}, "2020-01-01"

    def repondre(self, method, path, q, body, headers):
        if headers.get("X-Api-Key") != "k":
            return 403, {}
        path = path.removeprefix("/api/v1")
        if path == "/auth/me":
            return 200, {"permissions": 2}
        if path == "/request":
            rows = list(self.requests.values())
            return 200, {"pageInfo": {"results": len(rows)}, "results": rows[int(q["skip"]):][:int(q["take"])]}
        if re.fullmatch(r"/tv/\d+/season/\d+", path):
            return 200, {"episodes": [{"episodeNumber": n, "airDate": self.dates} for n in (1, 2)]}
        if method == "DELETE":
            kind, ident = path[1:].split("/")
            self.requests = {k: r for k, r in self.requests.items() if (k if kind == "request" else r["media"]["id"]) != int(ident)}
            return 204, b""
        return 404, {}


def demande(ident, tmdb, media=None, kind="movie", status=5, seasons=(), **more):
    return {"id": ident, "is4k": False, "seasons": [{"seasonNumber": s} for s in seasons],
            "media": {"id": media or ident + 100, "tmdbId": int(tmdb), "mediaType": kind, "status": status, "externalServiceId": None} | more.pop("media_plus", {})} | more
