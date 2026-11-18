# Envoi de fichiers du client vers ce PC

Le client Moonlight modifié propose « Envoyer un fichier » dans son menu flottant. Le fichier choisi sur l’appareil arrive dans le dossier Téléchargements de l’utilisateur connecté à la console de ce PC.

## Autorisation

Chaque client a sa permission, « Envoi de fichiers vers ce PC », sur la page Appareils de l’interface web (clé `allow_file_upload` de `POST /api/clients/update`). C’est le bit `file_upload` (0x40000) de `perm` dans l’état d’appairage, déjà prévu par le format d’Apollo et inutilisé jusqu’ici. Un client nouvellement appairé ne l’a pas.

`serverinfo` annonce `<HostFileUpload>` sur HTTPS : `1` si le client qui demande est autorisé, `0` sinon. Le client s’en sert pour activer l’entrée de menu ou expliquer quoi autoriser.

À l’installation, `tools/deployment/install-stream-performance.ps1` donne cette permission aux clients qui ont déjà celle de télécharger des fichiers depuis ce PC, et à eux seuls ; le résultat indique combien.

## Protocole

Le serveur HTTPS garde une requête entière en mémoire et la limite à 256 Kio. Un fichier arrive donc en morceaux d’au plus 192 Kio :

```
POST /host-file/upload?id=<uuid>&offset=<n>&last=<0|1>[&size=<total>][&name=<nom>]
POST /host-file/discard?id=<uuid>
```

- `id` est choisi par le client et identifie le transfert. `name` (UTF-8, encodé dans l’URL) est lu avec le premier morceau, `offset=0`. `size` est facultatif ; s’il est donné, le total doit lui correspondre.
- Réponse JSON : `{"id","state":"receiving"|"done","received":<octets reçus>,"name":<nom final>}`. La connexion reste ouverte d’un morceau au suivant.
- Un morceau répété (réponse perdue) est acquitté sans être réécrit. Un morceau au mauvais endroit reçoit `409 {"error":"offset","received":n}` : le client reprend à `n`.
- Autres refus : `403 permission`, `400 request`, `404 expired`, `413` (morceau trop gros), `429 busy` (quatre transferts en cours au plus), `503 unavailable` (personne à la console), `507 space`, `500 storage`.
- `discard` abandonne le transfert et supprime le fichier partiel. Un transfert sans morceau pendant deux minutes est abandonné de la même façon.

Aucune session vidéo n’est exigée : le transfert continue si le flux s’arrête.

## Écriture du fichier (`src/host_upload.h`)

- Le dossier est `FOLDERID_Downloads` de l’utilisateur à la console, obtenu avec son jeton (`host_file::console_user`, le même que pour le sélecteur de téléchargement, jamais élevé).
- Le fichier est créé et renommé en se faisant passer pour cet utilisateur : le service ne crée rien que l’utilisateur n’aurait pu créer lui-même, et le fichier lui appartient.
- Seul le dernier composant du nom envoyé compte. Les caractères interdits par Windows sont remplacés, les noms de périphériques (`CON`, `NUL`, `COM1`…) neutralisés, les points et espaces finaux retirés, la longueur limitée à 180 caractères en gardant l’extension.
- Le fichier s’appelle `<nom>.part` tant qu’il est incomplet. Au dernier octet, la poignée ouverte est renommée (`SetFileInformationByHandle`), sans remplacement : un nom déjà pris devient `nom (1).ext`, `nom (2).ext`…
- Le journal indique chaque fichier reçu avec sa taille, et chaque échec avec son motif.

## Vérification

- `tools/tests/host_upload_checks.cpp` : règles de nommage, puis un vrai transfert dans le dossier Téléchargements de l’utilisateur qui lance le test (morceau répété, mauvais décalage, autre client, doublon numéroté, abandon, taille incohérente, nom invalide, fichier vide) ; les fichiers créés sont supprimés.
- `tools/session/python/check-file-upload.py`, hôte dans la VM jetable et client dans l’émulateur, 11 novembre 2026 : refus sans la permission (rien n’est écrit, le flux continue) ; avec la permission, fichier de 644 145 octets nommé « Envoi été — test.bin » arrivé à l’identique (SHA-256), propriété de l’utilisateur connecté ; second envoi numéroté ; flux resté connecté et décodant sous le sélecteur de fichiers d’Android, image revenue à sa fermeture ; interrupteur Ctrl + clic ; arrêt du flux en quittant l’écran.

## Limites

- Les fichiers reçus ne portent pas la marque « provenant d’Internet » : Windows ne les traite pas différemment d’un fichier copié localement.
- Le sélecteur de fichiers d’Android n’a été piloté que jusqu’à son ouverture et sa fermeture dans l’émulateur ; le choix d’un fichier y est simulé en appelant directement l’envoi. Rien n’a été essayé sur la tablette.
- Un seul fichier à la fois par client.
