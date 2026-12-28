# Ménage du NAS

Chaque nuit, ce programme cherche sur le NAS les films et les épisodes que le gros serveur a aussi. Après 7 jours d'attente, il efface la copie du NAS et retire la demande Seerr. Il est éteint au départ.

## Installer

1. Sur le NAS, crée un dossier `docker/menage` et mets-y `compose.yaml`, `menage.py`, `page.py`, `regles.py` et `serveurs.py`.
2. À côté, crée un fichier `.env` avec une ligne : `MENAGE_MOT_DE_PASSE=` suivi d'un mot de passe d'au moins 8 caractères.
3. Dans l'application Docker du NAS, crée un projet avec ce dossier, ou lance `docker compose up -d`.
4. Ouvre `http://ADRESSE-DU-NAS:8765` depuis la maison, puis Réglages. N'ouvre pas cette page sur Internet.
5. Relie Plex avec le code, choisis le NAS puis le gros serveur, et relie Seerr avec sa clé d'API.
6. Dans Plex, crée une collection « Ne pas supprimer » dans chaque bibliothèque. Pour une bibliothèque sans rien à garder, dis-le sur la page.
7. Dans Plex, Réglages, Bibliothèque, coche « Autoriser la suppression de médias ».
8. Touche « Vérifier maintenant », lis la liste, puis « Allumer le ménage ».

## Ce qui reste toujours

- Ce qui est dans la collection. Si elle ne se lit pas, ou si elle disparaît, rien n'est effacé dans cette bibliothèque.
- Un titre reconnu seulement par son nom : il faut le même numéro TMDB, IMDb ou TVDB.
- Une copie du NAS en meilleure qualité, dans une langue ou avec des sous-titres français que l'autre n'a pas, d'une durée différente ou d'une édition spéciale.
- Un titre en cours de lecture, ou que le propriétaire du NAS a regardé ces 7 derniers jours. Plex ne donne pas cette date pour les autres personnes.
- Les épisodes spéciaux, et les fichiers qui contiennent plusieurs épisodes.
- Un titre que Seerr a confié à Radarr ou Sonarr : ils le retéléchargeraient. Un titre ajouté dans Radarr sans passer par Seerr n'est pas reconnu.

Si un serveur ne répond pas, rien n'est effacé cette nuit-là. Le gros serveur est seulement lu.

## Les demandes

Une demande part avec le film effacé. Une demande dont le film n'est pas sur le NAS part aussi après l'attente, si le gros serveur l'a en français, et en 4K pour une demande 4K. Pour une série, il faut tous les épisodes des saisons demandées.

## Essais

`python3 -m unittest discover -s essais` lance de faux serveurs sur cet ordinateur. Aucun vrai serveur n'est contacté.
