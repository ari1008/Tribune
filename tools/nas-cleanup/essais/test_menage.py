# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
"""python3 -m unittest discover -s essais"""
import http.client
import os
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
from http.server import ThreadingHTTPServer

sys.path[:0] = [os.path.dirname(os.path.abspath(__file__)), os.path.dirname(os.path.dirname(os.path.abspath(__file__)))]
import page
import serveurs
from faux import FauxEmby, FauxPlex, FauxPlexTV, FauxSeerr, FauxTautulli, demande, film, serie
from menage import JOUR, Coffre, Passage, Veilleur
from serveurs import Panne

T0 = int(time.time())
VRAIE_ADRESSE = serveurs.adresse_publique


class Monde(unittest.TestCase):
    """A NAS and a big server that share Dune and a show, the cleanup turned on, nothing to keep."""

    def monter(self, nas=None, gros=None, demandes=(), emby=False):
        self.dossier = tempfile.TemporaryDirectory()
        self.nas = FauxPlex("nas", nas if nas is not None else [film("10", "Dune", "1"), film("11", "Seul ici", "2")], True)
        items = gros if gros is not None else [film("90", "Dune", "1"), film("91", "Ailleurs", "3")]
        self.gros = FauxEmby(items) if emby else FauxPlex("gros", items, False)
        self.seerr = FauxSeerr(demandes)
        self.tautulli = FauxTautulli("nas", T0)
        self.tv = FauxPlexTV([self.nas.resource("1.1.1.1")] + ([] if emby else [self.gros.resource("8.8.8.8")]))
        for server in (self.nas, self.gros, self.seerr, self.tautulli, self.tv):
            self.addCleanup(server.fermer)
        self.addCleanup(self.dossier.cleanup)
        serveurs.PLEX_TV, serveurs.adresse_publique = self.tv.url, lambda host: {"8.8.8.8"}
        self.coffre = Coffre(self.dossier.name)
        c = self.coffre.config
        c.update(plex_jeton="compte", nas="nas", gros={"genre": "plex", "id": "gros", "nom": "gros"}, actif=True, active_depuis=T0,
                 seerr={"url": self.seerr.url, "cle": "k"}, tautulli={"url": self.tautulli.url, "cle": "t"})
        if emby:
            c["gros"] = serveurs.emby_connexion(c["client"], self.gros.url, "moi", "bon")
        self.coffre.etat["rien_a_garder"] = ["1", "2"]

    def nuit(self, jour):
        return Passage(self.coffre, T0 + jour * JOUR).lancer()

    def nuits(self, *jours):
        return [self.nuit(j) for j in jours][-1]

    def raisons(self):
        return {g["nom"]: g["raison"] for g in self.coffre.etat["gardes"]}

    def rien_efface(self):
        self.assertEqual(self.nas.supprimes(), [])

    def tearDown(self):
        if hasattr(self, "gros"):
            self.assertLessEqual({m for m, p in self.gros.appels if p != "/Users/AuthenticateByName"}, {"GET"}, "le gros serveur ne doit être que lu")


class Effacer(Monde):
    def test_efface_le_double_apres_le_delai(self):
        self.monter()
        self.nuits(0, 1, 2, 6)
        self.rien_efface()
        self.assertEqual(self.nuit(7), [])
        self.assertEqual(self.nas.supprimes(), ["/library/metadata/10"])
        self.assertIn("11", self.nas.items)
        self.assertEqual(self.coffre.etat["journal"][0]["fichiers"], ["/media/films/10.mkv"])

    def test_emby_en_gros_serveur(self):
        self.monter(nas=[film("10", "Dune", "1")] + serie("5", "S", "50", {1: 2}), gros=[film("90", "Dune", "1", audio=("fre", "eng"))] + serie("7", "S", "50", {1: 1}), emby=True)
        self.nuits(0, 1, 7)
        self.assertEqual(sorted(self.nas.supprimes()), ["/library/metadata/10", "/library/metadata/50101"])

    def test_eteint_n_efface_rien_puis_attend_tout_le_delai(self):
        self.monter()
        self.coffre.config["actif"] = False
        self.nuits(0, 1, 2, 30)
        self.rien_efface()
        self.assertEqual(len(self.coffre.etat["attente"]), 1)
        self.coffre.config.update(actif=True, active_depuis=T0 + 30 * JOUR)
        self.nuits(31, 36)
        self.rien_efface()
        self.nuit(37)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_il_faut_trois_nuits(self):
        self.monter()
        self.nuits(0, 20, 20)
        self.rien_efface()
        self.nuit(21)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_l_absence_une_nuit_remet_le_compte_a_zero(self):
        self.monter()
        self.nuits(0, 1, 2)
        dune = self.gros.items.pop("90")
        self.nuit(6)
        self.gros.items["90"] = dune
        self.nuits(7, 8, 9)
        self.rien_efface()

    def test_serie_par_episode_et_speciaux_gardes(self):
        self.monter(nas=serie("5", "S", "50", {0: 1, 1: 3}), gros=serie("7", "S", "50", {0: 1, 1: 2}))
        self.nuits(0, 1, 7)
        self.assertEqual(sorted(self.nas.supprimes()), ["/library/metadata/50101", "/library/metadata/50102"])

    def test_limite_par_nuit(self):
        self.monter(nas=[film(str(i), f"F{i}", str(i)) for i in range(10, 16)], gros=[film(str(i), f"F{i}", str(i)) for i in range(10, 16)])
        self.coffre.config["options"]["max_par_nuit"] = 2
        self.nuits(0, 1, 7)
        self.assertEqual(len(self.nas.supprimes()), 2)

    def test_grande_bibliotheque_par_pages(self):
        ancienne, serveurs.PAGE = serveurs.PAGE, 3
        self.addCleanup(setattr, serveurs, "PAGE", ancienne)
        self.monter(nas=[film(str(i), f"F{i}", str(i)) for i in range(10, 18)], gros=[film("90", "F17", "17")])
        self.nuits(0, 1, 7)
        self.assertEqual(self.nas.supprimes(), ["/library/metadata/17"])


class Garder(Monde):
    def garde(self, reason, nas=None, gros=None, **more):
        self.monter(nas and [film("10", "Dune", "1", **nas)], gros and [film("90", "Dune", "1", **gros)], **more)
        self.nuits(0, 1, 7, 8)
        self.rien_efface()
        if reason:
            self.assertIn(reason, " ".join(self.raisons().values()))

    def test_qualite(self): self.garde("meilleure qualité", {"w": 3840, "h": 1600})
    def test_langue(self): self.garde("langue absente", {"audio": ("fra",)}, {"audio": ("eng",)})
    def test_langue_inconnue(self): self.garde("langue inconnue", {"audio": ("",)})
    def test_sous_titres(self): self.garde("sous-titres", {"audio": ("eng",), "subs": ("fre",)}, {"audio": ("eng",)})
    def test_duree(self): self.garde("durée", {"minutes": 150})
    def test_edition(self): self.garde("édition", {"edition": "Director's Cut"})
    def test_fichier_absent_du_disque(self): self.garde("vient de changer", {"exists": False})
    def test_trop_petit(self): self.garde("ne se lit pas", None, {"size": 1000})
    def test_ids_contradictoires(self): self.garde("pas d'accord", {"ids": {"tmdb": "1", "imdb": "tt1"}}, {"ids": {"tmdb": "1", "imdb": "tt2"}})
    def test_jamais_par_titre(self): self.garde(None, {"ids": {}}, {"ids": {}})

    def test_radarr(self):
        self.garde("Radarr", demandes=[demande(1, "1", media_plus={"externalServiceId": 4})])
        self.assertEqual(self.seerr.supprimes(), [])

    def test_options_eteintes(self):
        self.monter([film("10", "Dune", "1", w=3840, audio=("fra", "eng"))], [film("90", "Dune", "1", audio=("eng",))])
        self.coffre.config["options"].update(qualite=False, langue=False)
        self.nuits(0, 1, 7)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_fichier_commun_a_deux_episodes(self):
        self.monter(serie("5", "S", "50", {1: 2}, file="/media/series/S01E01E02.mkv"), serie("7", "S", "50", {1: 2}))
        self.nuits(0, 1, 7)
        self.rien_efface()

    def test_en_lecture(self):
        self.monter()
        self.nuits(0, 1)
        self.nas.lecture = ["10"]
        self.nuit(7)
        self.rien_efface()

    def test_illisible_au_dernier_moment(self):
        self.monter()
        self.nuits(0, 1)
        self.gros.illisibles = {"90"}
        self.nuit(7)
        self.rien_efface()
        self.assertIn("ne se lit pas", self.raisons()["Dune"])


class Regarder(Monde):
    """The family's viewing, and the person's own table: a double for 8 days, finished 35 days ago, may go."""

    def vu(self, *plays, jours=(0, 1, 8), **nas):
        self.monter([film("10", "Dune", "1", **nas)])
        self.tautulli.vues["10"] = [(T0 + int(day * JOUR), status) for day, status in plays]
        self.nuits(*jours)
        return len(self.nas.supprimes())

    def test_jamais_regarde(self):
        self.assertEqual(self.vu(), 0)
        self.assertIn("jamais regardé", self.raisons()["Dune"])

    def test_commence_jamais_fini(self):
        self.assertEqual(self.vu((-300, 0.75)), 0)
        self.assertIn("jamais terminé", self.raisons()["Dune"])

    def test_termine_hier(self): self.assertEqual(self.vu((7, 1)), 0)
    def test_termine_il_y_a_20_jours(self): self.assertEqual(self.vu((-12, 1)), 0)
    def test_termine_il_y_a_35_jours(self): self.assertEqual(self.vu((-27, 1)), 1)
    def test_quelqu_un_d_autre_vient_de_le_commencer(self): self.assertEqual(self.vu((-100, 1), (5, 0.25)), 0)

    def test_marques_du_proprietaire(self):
        self.assertEqual(self.vu(seen=T0 - 50 * JOUR, views=1), 1)
        self.assertEqual(self.vu(seen=T0, views=1), 0)
        self.assertEqual(self.vu(seen=T0 - 50 * JOUR), 0)

    def test_l_attente_du_doublon_court_pendant_les_30_jours(self):
        self.assertEqual(self.vu((0, 1), jours=(0, 1, 29)), 0)
        self.assertIn("gardé jusqu'au", self.raisons()["Dune"])
        self.nuit(30)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_regarde_juste_avant_l_effacement(self):
        self.monter()
        self.nuits(0, 1)
        passage = Passage(self.coffre, T0 + 7 * JOUR)
        lisible = passage.lisible
        def pendant(*args):
            self.tautulli.vues["10"] = [(T0 + 7 * JOUR, 0.25)]
            return lisible(*args)
        passage.lisible = pendant
        passage.lancer()
        self.rien_efface()

    def test_information_manquante(self):
        self.monter()
        del self.coffre.config["tautulli"]
        self.nuits(0, 1, 7)
        self.rien_efface()
        self.monter()
        self.tautulli.sections["1"] = 0
        self.nuits(0, 1, 7)
        self.rien_efface()
        for change in ({"garde": 0}, {"ident": "un autre"}):
            with self.subTest(change):
                self.monter()
                self.nuits(0, 1)
                vars(self.tautulli).update(change)
                with self.assertRaises(Panne):
                    self.nuit(7)
                self.rien_efface()


class Enregistrements(Monde):
    """TV recordings: a match in a home videos library, the deletion turned on, finished 40 days ago by someone else."""

    def monter(self, allume=True, **item):
        super().monter([film("30", "Ligue 1 PSG", None, section="3", file="/media/enregistrements/Ligue 1/psg.mkv") | item, film("11", "Seul ici", "2")])
        self.nas.videos = [{"key": "3", "type": "movie", "title": "Enregistrements", "agent": "tv.plex.agents.none"}]
        self.tautulli.sections["3"] = 1
        self.tautulli.vues["30"] = [(T0 - 40 * JOUR, 1, 2)]
        self.coffre.etat["rien_a_garder"].append("3")
        if allume:
            self.coffre.config["options"]["enregistrements"] = "3"
            self.coffre.config["enregistrements_depuis"] = T0

    def vu(self, *plays, **item):
        self.monter(**item)
        self.tautulli.vues["30"] = [(T0 + day * JOUR, status, who) for day, status, who in plays]
        self.nuits(0, 1, 7)
        return len(self.nas.supprimes())

    def test_efface_apres_l_attente(self):
        self.monter()
        self.nuits(0, 1, 2, 6)
        self.rien_efface()
        self.assertEqual(self.nuit(7), [])
        self.assertEqual(self.nas.supprimes(), ["/library/metadata/30"])
        self.assertEqual(self.coffre.etat["journal"][0]["genre"], "enregistrement")

    def test_eteint_au_depart(self):
        self.monter(allume=False)
        self.nuits(0, 1, 7, 90)
        self.rien_efface()
        self.assertEqual(self.coffre.etat["attente"], {})

    def test_menage_eteint(self):
        self.monter()
        self.coffre.config["actif"] = False
        self.nuits(0, 1, 7)
        self.rien_efface()
        self.assertEqual(len(self.coffre.etat["attente"]), 1)

    def test_allume_apres_coup_attend_tout_le_delai(self):
        self.monter()
        self.coffre.config["enregistrements_depuis"] = T0 + 20 * JOUR
        self.nuits(0, 1, 20, 26)
        self.rien_efface()
        self.nuit(27)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_jamais_regarde(self):
        self.assertEqual(self.vu(), 0)
        self.assertIn("jamais regardé", self.raisons()["Ligue 1 PSG"])

    def test_quelqu_un_est_au_milieu(self):
        self.assertEqual(self.vu((-90, 1, 2), (-80, 0.5, 3)), 0)
        self.assertIn("sans le finir", self.raisons()["Ligue 1 PSG"])

    def test_commence_puis_fini_par_la_meme_personne(self): self.assertEqual(self.vu((-90, 0.5, 2), (-80, 1, 2)), 1)
    def test_delai_apres_la_derniere_lecture(self): self.assertEqual(self.vu((-90, 1, 2), (-20, 1, 3)), 0)

    def test_delai_reglable(self):
        self.monter()
        self.tautulli.vues["30"] = [(T0 - 3 * JOUR, 1, 2)]
        self.coffre.config["options"]["enregistrements_jours"] = 10
        self.nuits(0, 1, 5, 6)
        self.rien_efface()
        self.assertIn("gardé jusqu'au", self.raisons()["Ligue 1 PSG"])
        self.nuit(7)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_part_30_jours_apres_et_pas_37(self):
        self.monter()
        self.tautulli.vues["30"] = [(T0, 1, 2)]
        self.nuits(0, 1, 2, 28, 29)
        self.rien_efface()
        self.nuit(30)
        self.assertEqual(len(self.nas.supprimes()), 1)

    def test_lecture_de_quelqu_un_d_inconnu(self):
        self.assertEqual(self.vu((-90, 1, 2), (-80, 0.5, None)), 0)
        self.assertEqual(self.vu((-90, 1, None), (-80, 0.5, None)), 0)

    def test_fichier_aussi_dans_une_autre_bibliotheque_de_videos(self):
        # The same folder in two libraries: deleting from one would empty the other.
        self.monter(allume=False)
        self.nas.items["31"] = film("31", "Dune", None, section="3", file="/media/films/10.mkv")
        self.nas.items["10"] = film("10", "Dune", "1")
        self.nuits(0, 1, 7)
        self.rien_efface()

    def test_marque_vu_par_le_proprietaire(self):
        # A match stopped at the final whistle: the end of the file was never played.
        self.assertEqual(self.vu((-60, 0.75, 1)), 0)
        self.assertEqual(self.vu((-60, 0.75, 1), seen=T0 - 60 * JOUR, views=1), 1)
        self.assertEqual(self.vu((-60, 0.75, 2), seen=T0 - 60 * JOUR, views=1), 0)

    def test_protege(self):
        for kind in ("collection", "playlist"):
            with self.subTest(kind):
                self.monter()
                if kind == "collection":
                    self.nas.collections = {"3": {"Ne pas supprimer": ["30"]}}
                else:
                    self.nas.playlists = {"Ne pas supprimer": ["30"]}
                self.nuits(0, 1, 7)
                self.rien_efface()

    def test_collection_absente_sans_accord(self):
        self.monter()
        self.coffre.etat["rien_a_garder"].remove("3")
        self.nuits(0, 1, 7)
        self.rien_efface()

    def test_en_lecture_ou_sans_historique(self):
        self.monter()
        self.nuits(0, 1)
        self.nas.lecture = ["30"]
        self.nuit(7)
        self.rien_efface()
        self.monter()
        self.tautulli.sections["3"] = 0
        self.nuits(0, 1, 7)
        self.rien_efface()

    def test_jamais_une_bibliotheque_de_films(self):
        self.monter()
        self.nas.videos[0]["agent"] = "tv.plex.agents.movie"
        self.nuits(0, 1, 7)
        self.rien_efface()
        self.monter(ids={"tmdb": "77"})
        self.nuits(0, 1, 7)
        self.rien_efface()

    def test_relance_juste_avant_l_effacement(self):
        self.monter()
        self.nuits(0, 1)
        passage = Passage(self.coffre, T0 + 7 * JOUR)
        effacer = passage.effacer
        def pendant(*args):
            self.tautulli.vues["30"].append((T0 + 7 * JOUR, 0.25, 4))
            return effacer(*args)
        passage.effacer = pendant
        passage.lancer()
        self.rien_efface()

    def test_page(self):
        self.monter(allume=False)
        site = page.Site(self.coffre, Veilleur(self.coffre), "motdepasse")
        form = dict(delai="7", apres_vu="30", max_par_nuit="5", heure="4", collection="Ne pas supprimer", enregistrements="3", enregistrements_jours="15")
        with self.assertRaises(Panne):
            site.agir("/options", form)
        self.nuit(0)
        self.assertIn("Oui, dans Enregistrements", site.reglages())
        self.assertIn("Suppression éteinte", site.accueil())
        site.agir("/options", form)
        self.assertEqual(self.coffre.config["options"]["enregistrements_jours"], 15)
        self.assertGreaterEqual(self.coffre.config["enregistrements_depuis"], T0)
        self.nuit(1)
        self.assertIn("bientôt effacés (1)", site.accueil())
        # The day shown counts from when the rule was turned on.
        self.coffre.config["enregistrements_depuis"] = T0 + 20 * JOUR
        self.assertIn(page.quand(T0 + 27 * JOUR, False), site.accueil())
        site.changer_serveurs(nas="autre")
        self.assertEqual(self.coffre.config["options"]["enregistrements"], "")


class Playlist(Monde):
    def test_protege_puis_disparait(self):
        self.monter([film("10", "Dune", "1"), film("12", "Autre", "4")], [film("90", "Dune", "1"), film("92", "Autre", "4")])
        self.nas.playlists = {"ne pas Supprimer": ["10"]}
        self.nuits(0, 1, 7)
        self.assertEqual(self.nas.supprimes(), ["/library/metadata/12"])
        self.nas.playlists = {}
        self.nuits(8, 9, 20)
        self.assertEqual(len(self.nas.supprimes()), 1)
        self.assertIn("disparu", self.raisons()["Dune"])

    def test_illisible(self):
        self.monter()
        self.nuits(0, 1)
        self.nas.muet = {"/playlists"}
        with self.assertRaises(Panne):
            self.nuit(7)
        self.rien_efface()


class Collection(Monde):
    def test_film_et_serie_proteges_sans_accent_ni_majuscule(self):
        self.monter([film("10", "Dune", "1"), film("12", "Autre", "4")] + serie("5", "S", "50", {1: 1}),
                    [film("90", "Dune", "1"), film("92", "Autre", "4")] + serie("7", "S", "50", {1: 1}))
        self.nas.collections = {"1": {"NE PAS  supprimer": ["10"]}, "2": {"Ne pas supprimer": ["5"]}}
        self.nuits(0, 1, 7)
        self.assertEqual(self.nas.supprimes(), ["/library/metadata/12"])

    def test_ajout_au_dernier_moment(self):
        self.monter()
        self.nuits(0, 1, 2)
        self.nas.collections = {"1": {"Ne pas supprimer": ["10"]}}
        self.nuit(7)
        self.rien_efface()

    def test_absente_sans_accord(self):
        self.monter()
        self.coffre.etat["rien_a_garder"] = []
        self.nuits(0, 1, 7)
        self.rien_efface()
        self.assertIn("manque", self.raisons()["Dune"])

    def test_disparue_apres_avoir_existe(self):
        self.monter()
        self.nas.collections = {"1": {"Ne pas supprimer": ["11"]}}
        self.nuits(0, 1, 2)
        self.nas.collections = {}
        self.nuit(7)
        self.rien_efface()

    def test_illisible(self):
        for path in ("/collections", "/children"):
            with self.subTest(path):
                self.monter()
                self.nas.collections = {"1": {"Ne pas supprimer": ["11"]}}
                self.nuits(0, 1, 2)
                self.nas.muet = {path}
                with self.assertRaises(Panne):
                    self.nuit(7)
                self.rien_efface()


class Pannes(Monde):
    def test_un_serveur_ne_repond_pas(self):
        for name in ("gros", "nas", "seerr", "tautulli", "tv"):
            with self.subTest(name):
                self.monter()
                self.nuits(0, 1, 2)
                getattr(self, name).panne = True
                with self.assertRaises(Panne):
                    self.nuit(7)
                self.rien_efface()
                self.assertEqual(len(self.coffre.etat["attente"]), 1, "l'attente survit à une panne")

    def test_plex_refuse_ou_ment(self):
        self.monter()
        self.nuits(0, 1)
        self.nas.permis = 0
        self.assertIn("Autoriser", self.nuit(7)[0])
        self.rien_efface()
        self.nas.permis, self.nas.menteur = 1, True
        self.assertIn("encore là", self.nuit(8)[0])
        self.assertEqual(self.coffre.etat["journal"], [])

    def test_dossier_en_lecture_seule(self):
        self.monter(demandes=[demande(1, "1")])
        self.nas.lecture_seule = True
        self.nuits(0, 1, 7)
        self.assertIn("10", self.nas.items)
        self.assertEqual((self.coffre.etat["journal"], self.seerr.supprimes()), ([], []))
        text = page.Site(self.coffre, Veilleur(self.coffre), "motdepasse").accueil()
        self.assertIn("lecture seule", text)
        self.nas.lecture_seule = False
        self.nuit(8)
        self.assertNotIn("10", self.nas.items)
        self.nas.items["12"], self.gros.items["92"] = film("12", "Autre", "4"), film("92", "Autre", "4")
        self.nuit(9)
        self.assertFalse(self.coffre.etat["lecture_seule"])

    def test_le_nas_vu_deux_fois(self):
        self.monter()
        self.tv.resources = [self.nas.resource("8.8.8.8"), self.gros.resource("8.8.8.8")]
        with self.assertRaisesRegex(Panne, "au même endroit"):
            self.nuit(0)

    def test_roles_inverses(self):
        self.monter()
        self.coffre.config.update(nas="gros", gros={"genre": "plex", "id": "nas", "nom": "nas"})
        with self.assertRaises(Panne):
            self.nuit(0)

    def test_adresse_de_la_maison_refusee(self):
        for host in ("127.0.0.1", "192.168.1.20", "10.0.0.1", "100.64.0.1", "::1"):
            with self.subTest(host), self.assertRaises(Panne):
                VRAIE_ADRESSE(host)
        self.assertEqual(VRAIE_ADRESSE("8.8.8.8"), {"8.8.8.8"})


class Demandes(Monde):
    def test_part_avec_le_film(self):
        self.monter(demandes=[demande(1, "1"), demande(2, "2")])
        self.nuits(0, 1, 2)
        self.assertEqual(self.seerr.supprimes(), [])
        self.nuit(7)
        self.assertEqual(self.seerr.supprimes(), ["/api/v1/media/101"])

    def test_film_jamais_arrive_sur_le_nas(self):
        self.monter(demandes=[demande(1, "3", status=2)])
        self.nuits(0, 1)
        self.assertEqual(self.seerr.supprimes(), [])
        self.nuit(7)
        self.assertEqual(self.seerr.supprimes(), ["/api/v1/request/1"])

    def test_film_protege_garde_sa_demande(self):
        self.monter(demandes=[demande(1, "1")])
        self.nas.collections = {"1": {"Ne pas supprimer": ["10"]}}
        self.nuits(0, 1, 7, 8)
        self.assertEqual(self.seerr.supprimes(), [])

    def test_4k_et_langue(self):
        self.monter(gros=[film("91", "Ailleurs", "3"), film("92", "VO", "4", audio=("eng",))], demandes=[demande(1, "3", status=2, is4k=True), demande(2, "4", status=2)])
        self.nuits(0, 1, 7)
        self.assertEqual(self.seerr.supprimes(), [])

    def test_saison(self):
        shows = dict(nas=serie("5", "S", "50", {1: 2, 2: 1}), gros=serie("7", "S", "50", {1: 2, 2: 1}))
        asked = [demande(1, "50", media=9, kind="tv", seasons=[1], status=4), demande(2, "50", media=9, kind="tv", seasons=[2], status=4)]
        self.monter(**shows, demandes=asked)
        self.nuits(0, 1, 7)
        # The big server has only one of season 2's two episodes: that request stays.
        self.assertEqual(self.seerr.supprimes(), ["/api/v1/request/1"])

    def test_saison_en_cours_de_diffusion(self):
        self.monter(nas=[], gros=serie("7", "S", "50", {1: 2}), demandes=[demande(1, "50", kind="tv", seasons=[1], status=3)])
        self.seerr.dates = "2999-01-01"
        self.nuits(0, 1, 7)
        self.assertEqual(self.seerr.supprimes(), [])

    def test_eteint(self):
        self.monter(demandes=[demande(1, "3")])
        self.coffre.config["actif"] = False
        self.nuits(0, 1, 7)
        self.assertEqual(self.seerr.supprimes(), [])


class Page(Monde):
    def ouvrir(self):
        self.monter()
        self.coffre.config = {"client": "c", "options": self.coffre.config["options"]}
        self.coffre.etat["rien_a_garder"] = []
        self.veilleur = Veilleur(self.coffre)
        self.site = page.Site(self.coffre, self.veilleur, "motdepasse")
        server = ThreadingHTTPServer(("127.0.0.1", 0), page.gestionnaire(self.site))
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.port, self.cookie = server.server_port, ""

    def appeler(self, method, path, origin=True, **form):
        c = http.client.HTTPConnection("127.0.0.1", self.port)
        headers = {"Cookie": self.cookie, "Content-Type": "application/x-www-form-urlencoded"}
        if origin:
            headers["Origin"] = f"http://127.0.0.1:{self.port}" if origin is True else origin
        c.request(method, path, urllib.parse.urlencode(form), headers)
        answer = c.getresponse()
        text = answer.read().decode()
        if answer.getheader("Set-Cookie"):
            self.cookie = answer.getheader("Set-Cookie").split(";")[0]
        c.close()
        return answer.status, text

    def test_tout_regler(self):
        self.ouvrir()
        self.assertIn("Mot de passe", self.appeler("GET", "/")[1])
        self.assertEqual(self.appeler("POST", "/allumer")[0], 403)
        self.assertEqual(self.appeler("POST", "/entrer", mot="faux")[0], 403)
        self.assertEqual(self.appeler("POST", "/entrer", mot="motdepasse")[0], 303)
        self.assertEqual(self.appeler("POST", "/allumer", origin="http://ailleurs.example")[0], 403)
        self.assertEqual(self.appeler("POST", "/allumer", origin=None)[0], 403)
        self.assertEqual(self.appeler("POST", "/allumer")[0], 400)
        self.appeler("POST", "/plex/code")
        self.assertIn("ABCD", self.appeler("GET", "/reglages")[1])
        self.assertEqual(self.appeler("POST", "/plex/fini")[0], 400)
        self.tv.valide = True
        self.assertEqual(self.appeler("POST", "/plex/fini")[0], 303)
        self.assertEqual(self.appeler("POST", "/nas", id="gros")[0], 400)
        self.assertEqual(self.appeler("POST", "/gros", id="nas")[0], 400)
        self.assertEqual(self.appeler("POST", "/nas", id="nas")[0], 303)
        self.assertEqual(self.appeler("POST", "/gros", id="gros")[0], 303)
        self.assertIn("Tautulli n'est pas relié", self.appeler("GET", "/")[1])
        self.assertEqual(self.appeler("POST", "/tautulli", url=self.tautulli.url, cle="mauvaise")[0], 400)
        self.assertEqual(self.appeler("POST", "/tautulli", url=self.tautulli.url, cle="t")[0], 303)
        self.assertEqual(self.appeler("POST", "/seerr", url=self.seerr.url, cle="mauvaise")[0], 400)
        self.assertEqual(self.appeler("POST", "/seerr", url=self.seerr.url, cle="k")[0], 303)
        self.veilleur.passer()
        text = self.appeler("GET", "/")[1]
        self.assertIn("Éteint", text)
        self.assertIn("collection absente", text)
        self.appeler("POST", "/rien", section="1")
        self.veilleur.passer()
        self.assertIn("Dune", self.appeler("GET", "/")[1])
        self.assertEqual(self.appeler("POST", "/allumer")[0], 303)
        self.assertIn("Allumé", self.appeler("GET", "/")[1])
        self.assertEqual(self.appeler("POST", "/options", delai="1", apres_vu="30", max_par_nuit="5", heure="4", collection="x", enregistrements_jours="30")[0], 400)
        self.assertNotIn('value="k"', self.appeler("GET", "/reglages")[1])
        self.appeler("POST", "/arreter")
        self.assertFalse(self.coffre.config["actif"])
        self.assertEqual(os.stat(os.path.join(self.dossier.name, "reglages.json")).st_mode & 0o777, 0o600)
        self.assertEqual(Coffre(self.dossier.name).config["nas"], "nas")

    def test_porte_fermee_apres_dix_erreurs(self):
        self.ouvrir()
        for _ in range(10):
            self.appeler("POST", "/entrer", mot="faux")
        self.assertEqual(self.appeler("POST", "/entrer", mot="motdepasse")[0], 403)

    def test_mot_de_passe_emby_jamais_garde(self):
        self.monter(emby=True)
        self.coffre.sauver()
        with open(os.path.join(self.dossier.name, "reglages.json"), encoding="utf-8") as file:
            self.assertNotIn('"bon"', file.read())


if __name__ == "__main__":
    unittest.main()
