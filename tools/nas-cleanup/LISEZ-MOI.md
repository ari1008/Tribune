# Ménage du NAS

Chaque nuit, ce programme cherche sur le NAS les films et les épisodes que le gros serveur a aussi. Quand quelqu'un l'a regardé en entier, 30 jours après la dernière lecture et 7 jours après avoir trouvé le double, il efface la copie du NAS et retire la demande Seerr. Il est éteint au départ.

## Installer

1. Sur le NAS, crée un dossier `docker/menage` et mets-y `compose.yaml`, `menage.py`, `page.py`, `regles.py` et `serveurs.py`.
2. À côté, crée un fichier `.env` avec une ligne : `MENAGE_MOT_DE_PASSE=` suivi d'un mot de passe d'au moins 8 caractères.
3. Dans l'application Docker du NAS, crée un projet avec ce dossier, ou lance `docker compose up -d`.
4. Ouvre `http://ADRESSE-DU-NAS:8765` depuis la maison, puis Réglages. N'ouvre pas cette page sur Internet.
5. Relie Plex avec le code, choisis le NAS puis le gros serveur, puis relie Tautulli et Seerr avec leurs clés d'API. Tautulli est obligatoire : c'est lui qui sait ce que chaque personne a regardé.
6. Dans Plex, crée une collection « Ne pas supprimer » dans chaque bibliothèque. Pour une bibliothèque sans rien à garder, dis-le sur la page. Une playlist du même nom marche aussi, si le propriétaire du NAS la crée.
7. Dans Plex, Réglages, Bibliothèque, coche « Autoriser la suppression de médias ». Plex doit aussi pouvoir écrire dans le dossier des films : dans le fichier Docker, sa ligne ne doit pas finir par `:ro`. Sinon Plex refuse, rien n'est effacé, et la page le dit au premier essai.
8. Touche « Vérifier maintenant », lis la liste, puis « Allumer le ménage ».

## Ce qui reste toujours

- Un titre que personne n'a regardé en entier.
- Un titre que quelqu'un de la famille a regardé, même un peu, il y a moins de 30 jours. L'attente de 7 jours du double court en même temps.
- Un titre dont Tautulli n'a pas l'historique : bibliothèque non suivie, ou lectures d'avant son installation. Le propriétaire du NAS peut marquer un titre « vu » dans Plex pour le libérer.
- Ce qui est dans la collection. Si elle ne se lit pas, ou si elle disparaît, rien n'est effacé dans cette bibliothèque.
- Ce qui est dans la playlist. Si elle disparaît après avoir existé, rien n'est effacé tant que tu ne confirmes pas sur la page. Plex ne montre pas les playlists des autres personnes.
- Un titre reconnu seulement par son nom : il faut le même numéro TMDB, IMDb ou TVDB.
- Une copie du NAS en meilleure qualité, dans une langue ou avec des sous-titres français que l'autre n'a pas, d'une durée différente ou d'une édition spéciale.
- Un titre en cours de lecture.
- Les épisodes spéciaux, et les fichiers qui contiennent plusieurs épisodes.
- Un titre que Seerr a confié à Radarr ou Sonarr : ils le retéléchargeraient. Si presque toutes les demandes passent par eux, le ménage effacera donc peu de choses. Un titre ajouté dans Radarr sans passer par Seerr n'est pas reconnu.

Si un serveur, Tautulli ou Seerr ne répond pas, rien n'est effacé cette nuit-là. Le gros serveur est seulement lu.

## Les enregistrements télé

Éteint au départ. Pour l'allumer : dans Plex, les enregistrements doivent être dans une bibliothèque « Autres vidéos ». Touche « Vérifier maintenant », puis choisis cette bibliothèque dans Réglages, Règles. L'interrupteur général du ménage doit aussi être allumé. Le gros serveur ne compte pas ici.

Un enregistrement part 30 jours après la dernière lecture (réglable de 1 à 365), si quelqu'un l'a vu en entier, et jamais moins de 7 jours après avoir allumé cette règle. Il reste toujours :

- s'il est dans la playlist ou la collection « Ne pas supprimer » ;
- si personne ne l'a fini ;
- si quelqu'un l'a commencé sans le finir ;
- si quelqu'un le regarde.

Un match arrêté au coup de sifflet final peut compter comme « pas fini », car la fin du fichier n'a pas été lue. Le propriétaire du NAS peut le marquer « vu » dans Plex. Les autres vont jusqu'à la fin du fichier, ou l'enregistrement s'efface à la main.

## Les demandes

Une demande part avec le film effacé. Une demande dont le film n'est pas sur le NAS part aussi après l'attente, si le gros serveur l'a en français, et en 4K pour une demande 4K. Pour une série, il faut tous les épisodes des saisons demandées.

## Essais

`python3 -m unittest discover -s essais` lance de faux serveurs sur cet ordinateur. Aucun vrai serveur n'est contacté.
