#!/usr/bin/env python3
"""Refresh RivuletCore/Catalog/FilmAwards.json: the films that won an Oscar, a César, a Golden Globe or a main
prize at Cannes, and the shows that won a Primetime Emmy or a Golden Globe.

    python3 Scripts/film-awards.py

Run it once the year's ceremonies are over. The data is Wikidata's (CC0): an award is recorded on the
title, or on the person with the title it was for. Titles carry the ids servers know them by.
"""
import json
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

PATH = "RivuletCore/Catalog/FilmAwards.json"
# Every award of a ceremony; at Cannes, the official jury's prizes, Un Certain Regard and the Caméra d'Or.
AWARDS = {
    "oscar": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q19020 .",
    "cesar": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q174389 .",
    "cannes": "VALUES ?award { wd:Q179808 wd:Q844804 wd:Q164200 wd:Q510175 wd:Q978420 wd:Q840286 wd:Q586140 wd:Q17354954 wd:Q775091 }",
    "globes": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q1011547 .",
}
SHOW_AWARDS = {
    "emmy": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q1044427 .",
    "globes": AWARDS["globes"],
}
QUERY = """SELECT DISTINCT ?film ?imdb ?tmdb WHERE {
  { SELECT DISTINCT ?award WHERE { %s } }
  { ?film wdt:P166 ?award } UNION { ?won ps:P166 ?award ; pq:P1686 ?film }
  ?film wdt:P345 ?imdb . FILTER(STRSTARTS(?imdb, "tt"))
  OPTIONAL { ?film wdt:P4947 ?tmdb }
}"""
# A show is what TMDB or TheTVDB numbers as one: their numbers for films are others.
SHOW_QUERY = """SELECT DISTINCT ?show ?imdb ?tmdb ?tvdb WHERE {
  { SELECT DISTINCT ?award WHERE { %s } }
  { ?show wdt:P166 ?award } UNION { ?won ps:P166 ?award ; pq:P1686 ?show }
  { ?show wdt:P4983 ?tmdb } UNION { ?show wdt:P4835 ?tvdb }
  OPTIONAL { ?show wdt:P345 ?imdb . FILTER(STRSTARTS(?imdb, "tt")) }
}"""


def rows(query):
    url = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(query)
    request = urllib.request.Request(url, headers={"User-Agent": "film-awards-list/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=60) as reply:
                return json.load(reply)["results"]["bindings"]
        except OSError:
            if attempt == 2:
                raise
            time.sleep(5)


def ids(found, source, **order):
    return sorted({row[source]["value"] for row in found if source in row}, **order)


def films(awards):
    found = rows(QUERY % awards)
    return {"imdb": ids(found, "imdb"), "tmdb": ids(found, "tmdb", key=int)}


def shows(awards):
    found = rows(SHOW_QUERY % awards)
    return {"imdb": ids(found, "imdb"), "tmdb": ids(found, "tmdb", key=int), "tvdb": ids(found, "tvdb", key=int)}


with ThreadPoolExecutor(3) as pool:
    found = {"films": dict(zip(AWARDS, pool.map(films, AWARDS.values()))),
             "shows": dict(zip(SHOW_AWARDS, pool.map(shows, SHOW_AWARDS.values())))}
for kind, awards in found.items():
    for name, known in awards.items():
        print(name, kind + ":", ", ".join(f"{len(values)} {source} ids" for source, values in known.items()))
        if len(known["tmdb"]) < 100:
            raise SystemExit("Too few titles, nothing was written")
with open(PATH, "w") as f:
    json.dump(found, f, separators=(",", ":"))
    f.write("\n")
