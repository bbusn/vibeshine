# Performance du flux — hôte Vibeshine

Objectifs : permettre un flux à 90 ou 120 FPS, réduire la latence, tenir sur une connexion médiocre et consommer moins de données. Le client Android correspondant est décrit dans `docs/performance-reseau-fr.md` du dépôt Moonlight. Chaque changement de code est désactivable par une option, sauf mention contraire.

## Ce qui limitait le flux

Relevé dans les journaux et l’historique de sessions de l’hôte installé (4 et 5 novembre 2026) :

- `dd_refresh_rate_option = manual` avec `dd_manual_refresh_rate = 60` : l’écran virtuel restait à 60 Hz. Un client demandant 90 FPS aurait reçu au plus 60 images nouvelles par seconde.
- `dd_resolution_option = manual` avec `dd_manual_resolution = 1920x1080` : le bureau était rendu en 1080p alors que le client demandait 2560×1440. L’hôte agrandissait donc l’image avant de l’encoder : texte moins net, et 78 % de pixels en plus à transmettre pour aucune information supplémentaire.
- Chaque image partait en une seule rafale, quel que soit le débit du lien.
- Sur un bureau immobile, l’hôte répète l’image une dizaine de fois par seconde, et chacune de ces images minuscules occupait trois paquets pleins (une donnée, deux parités) d’environ 1 400 octets : de l’ordre de 0,35 Mbps pour ne rien afficher de nouveau.
- Audio stéréo à 512 kbps dès que le client réglait 15 Mbps ou plus (corrigé côté client).

## Réglages appliqués à l’installation

`tools/deployment/install-stream-performance.ps1` ne modifie que ces trois lignes de `sunshine.conf` :

| Réglage | Avant | Après | Effet |
|---|---|---|---|
| `dd_resolution_option` | `manual` (1920x1080) | `auto` | L’écran virtuel prend la résolution demandée par le client : un pixel du bureau = un pixel du flux. |
| `dd_refresh_rate_option` | `manual` (60) | `auto` | L’écran virtuel suit les FPS du client. Avec le réglage par défaut `frame_limiter_auto_virtual_framegen`, il tourne à quatre fois cette cadence, ce qui réduit l’attente à la capture. |
| `host_adaptive_pacing` | absent (`false`) | `true` | Les paquets d’une image sont espacés selon un débit qui part de deux fois celui de l’encodeur et monte tant qu’aucune perte n’est signalée. |

Conséquence visible : le bureau Windows prend la résolution choisie dans Moonlight. En 2560×1440 sur une tablette, le texte est plus petit qu’avant ; l’échelle se règle une fois dans **Paramètres Windows > Système > Écran** et Vibeshine la conserve (`dd_virtual_display_scale`). Choisir 1920×1080 dans Moonlight redonne exactement le bureau d’avant, sans agrandissement et avec moins de débit.

## Changements de code

### Débit à chaud (`src/stream.cpp`, `src/stream.h`, `src/rtsp.cpp`, `src/nvenc/nvenc_base.cpp`)

- Nouveau message de contrôle `0x5580` : un entier 32 bits little-endian, le nouveau budget en kbps. `serverinfo` annonce `RuntimeBitrateControl`. Le canal de contrôle est fiable et déjà ouvert ; il passe encore quand la vidéo sature, là où une requête HTTPS neuve demanderait plusieurs allers-retours.
- Même signification qu’à la connexion : la valeur est un budget total, dont on retire la parité, l’audio et les en-têtes (`stream::encoder_bitrate_for_budget`, partagée avec la négociation RTSP). Avant, `/bitrate?bitrate=15000` donnait 15 000 kbps à l’encodeur alors que la même valeur à la connexion en donnait 10 988.
- NVENC applique les hausses comme les baisses sans réinitialisation ni image IDR. L’ancien code forçait une IDR à chaque hausse ; un client qui s’adapte au réseau remonte souvent, et chaque IDR est une chute de qualité comprimée dans le budget d’une image. Si un pilote refuse la hausse à chaud, l’ancien comportement sert de repli.
- Le tampon VBV est recalculé à partir des valeurs de création de l’encodeur. Auparavant il était mis à l’échelle depuis le changement précédent : son plancher (100 kbit), atteint à bas débit, se propageait à chaque remontée et laissait un VBV de plusieurs images, donc de la latence.

### Parité adaptative — `host_adaptive_fec` (activé)

`src/video_fec_adaptive.h`. La part de parité part de `fec_percentage` (20 %), descend jusqu’à 10 % tant que le client ne signale aucune perte, et remonte immédiatement à 1,5 fois la perte mesurée plus 5 points (50 % au plus) dès qu’il en signale ; elle redescend 20 s après la dernière perte qui la justifiait. Un petit bloc isolé ne compte que dans le taux de perte de la seconde écoulée : un paquet perdu sur une image de trois paquets n’est pas « un tiers du lien ». Le pourcentage voyage dans chaque paquet, le client n’a rien à négocier.

Le client demande au moins deux paquets de parité par bloc. Pour une image d’un seul paquet cela triple l’envoi, pour deux paquets cela le double : à 90 images par seconde et bas débit, c’est l’essentiel du trafic (à 3 Mbps de budget, une image fait trois paquets et en reçoit deux de parité, soit 67 % de plus au lieu des 20 % prévus). Tant que le pourcentage est à son plancher et qu’aucun bloc n’a eu besoin de réparation depuis 20 secondes, un seul paquet de parité suffit ; le premier paquet perdu signalé rétablit aussitôt le minimum du client.

La parité ne s’adapte que si le client annonce qu’il signale ses pertes (`ML_FF_FEC_STATUS`, le cas de Moonlight récent et de ce client) : pour un client muet, le silence ne prouve rien et le pourcentage configuré reste fixe.

### Paquets courts — `video_short_packets` (activé)

Une image qui tient dans un seul paquet est envoyée sans le bourrage de zéros qui complétait le paquet, et ses paquets de parité aussi : la parité Reed-Solomon de zéros vaut zéro, et Moonlight complète de zéros tout paquet court avant de décoder. Rien n’est perdu : dans la VM de test, client debug en mode validation (un paquet retiré de chaque bloc puis reconstruit depuis la parité), les images d’un écran immobile se décodent sans erreur. Mesuré sur le lien de l’émulateur, écran immobile : les paquets reçus font 120 octets en moyenne, contre environ 1 400 avec le bourrage. Les flux chiffrés et PyroWave gardent des paquets pleins.

### Espacement des images-clés — `video_key_frame_spacing` (activé)

`src/video_idr_spacing.h`. Un client qui ne peut pas invalider de références (H.264 sur la plupart des décodeurs Android, ou HEVC quand l’image de repli n’est plus dans le tampon) demande une image-clé après chaque perte, et la redemande à chaque nouvelle perte pendant qu’il l’attend. L’hôte en encodait une par demande. Sur un lien étroit, une image-clé met plus de temps à arriver que la perte suivante à se produire : mesuré dans la VM de test sur un lien à 1,2 Mbps, le client a envoyé dix demandes par seconde, l’hôte dix images-clés par seconde, aucune n’est arrivée entière et l’image est restée figée jusqu’à la levée de la limite. L’historique de l’hôte installé montre le même schéma en H.264 720p à 3 Mbps : 25 images-clés demandées en 72 secondes.

Une demande est maintenant retenue tant que l’image-clé précédente n’a pas pu arriver : le temps que le débit du flux met à la transporter, plus un aller-retour, plus 30 ms, entre 50 ms et une seconde. Elle n’est jamais abandonnée : à l’échéance, l’image-clé part. Sur un bon lien le délai est celui du minimum, 50 ms, soit moins que le temps de réaction du client.

### Course au démarrage d’une session (`src/stream.cpp`, correction sans option)

Les fils vidéo et audio d’une session démarraient avant que la session soit marquée « en cours ». Un fil assez rapide la voyait encore « arrêtée », renonçait à attendre le premier paquet du client et, selon l’instant, arrêtait la session à peine ouverte ou la laissait tourner sans lui. Vu une fois sur six démarrages dans la VM de test : le client échouait avec « control stream establishment failed: 11 » pendant que l’hôte journalisait « New streaming session started » puis « Session ended » dans la même milliseconde. La session est maintenant marquée « en démarrage » avant la création des fils, qui attendent qu’elle soit « en cours ».

### Portée de l’invalidation de références — `nvenc_hevc_rfi_reach` (activé)

Après une perte, le client demande à l’encodeur de repartir d’une image plus ancienne qu’il possède encore. Si les images encodées entre-temps ne tiennent plus dans le tampon de références, l’encodeur doit envoyer une IDR. Cinq images couvrent 83 ms à 60 FPS, mais 55 ms à 90 FPS et 42 ms à 120 FPS, moins qu’un aller-retour Internet courant. Le tampon HEVC passe à 8 images à 90 FPS et 10 à 120 FPS, dans la limite que le niveau HEVC du flux impose aux décodeurs ; il reste à 5 jusqu’à 60 FPS et en 4K.

### Protection contre les pertes — `video_loss_protection` (activé)

Constat, dans l’historique des sessions réelles du 10 au 12 novembre 2026 (1920x1080 à 60 FPS en HEVC, 3 à 10 Mbps demandés) : presque aucune invalidation de références sur une bonne liaison, mais 21, 36 et 41 par minute dans trois sessions sur une mauvaise connexion, soit une image perdue toutes les deux à trois secondes, chacune visible comme un saut. L’historique ne dit pas si ces pertes sont des paquets isolés ou de courtes coupures : le compteur de pertes du client n’y est pas relié.

Ce que fait l’option, avec `host_adaptive_fec` (`src/video_fec_adaptive.h`, `src/video_pacing_policy.h`, `src/stream.cpp`) :

- **Parité à la mesure des pertes.** Le pourcentage de parité suit la perte moyenne, qui n’est pas ce qui perd des images : une image de cinq paquets avec deux paquets de parité est perdue dès que trois manquent ensemble. Quand le client signale un bloc abandonné, ou reconstruit avec son dernier paquet de parité, chaque bloc reçoit autant de paquets de parité que ce bloc en aurait demandé (6 au plus, et au plus la moitié de ses paquets de données), pendant une minute après le dernier bloc qui l’a justifié, puis un de moins toutes les vingt secondes.
- **Relâchement prudent.** Le retour à un seul paquet de parité par bloc attendait vingt secondes sans perte, ce qui, sur une liaison qui perd un paquet toutes les trente secondes, laissait chaque perte tomber sur une image protégée au minimum. L’attente double (jusqu’à dix minutes) chaque fois qu’un paquet est perdu dans les cinq minutes qui suivent un relâchement, et revient à vingt secondes après une longue période propre. Une demande d’invalidation de références ou d’image-clé compte comme une perte : une image dont aucun paquet n’est arrivé ne laisse pas d’autre trace.
- **Parité décalée pour les petites images : écrite, désactivée** (`trail_small_frame_parity` dans `src/stream.cpp`). Une image de quelques paquets part en moins d’une milliseconde : une coupure qui en emporte un les emporte tous, parité comprise. L’idée est d’envoyer la parité d’une image de 8 paquets de données ou moins sur une demi-période d’image après ses données, sans retarder les données. Le modèle ci-dessous lui donne un gain (colonne « ~2 paquets », lignes des coupures) ; dans le laboratoire, les deux sessions où elle s’est enclenchée ont affiché moins d’images que les sessions sans (546 et 214 images perdues sur 45 s, contre 223 et 55), sans que l’émulateur permette de dire pourquoi. Elle reste coupée tant qu’une vraie liaison à pertes ne l’a pas départagée ; les chiffres « avec » des lignes de coupures du tableau supposent qu’elle est active.
- **Trace.** Une ligne par minute tant que le client signale des pertes : blocs reconstruits, blocs abandonnés, demandes d’invalidation, et la plus longue suite d’images invalidées d’un coup (qui donne la durée des coupures).

Modèle en boucle fermée (`tools/tests/loss_protection_checks.cpp` : le vrai contrôleur, un client qui signale comme Moonlight, une liaison simulée ; ce sont des hypothèses de pertes, pas une liaison mesurée), images perdues par minute à 60 FPS, sans puis avec l’option :

| Liaison | Images de ~2 paquets | ~5 paquets | ~17 paquets |
|---|---|---|---|
| 1 % de pertes au hasard | 0,03 → 0 | 0,17 → 0,03 | 0 → 0,03 |
| 3 % de pertes au hasard | 0,5 → 0,6 | 3,9 → 0,5 | 0,2 → 0,1 |
| 5 % de pertes au hasard | 3,3 → 2,7 | 10 → 3,2 | 0,1 → 0,2 |
| coupures de 1 ms, 2 par seconde | 7,0 → 2,4 | 8,3 → 6,5 | 7,8 → 7,7 |
| coupures de 3 ms, 2 par seconde | 21 → 9,3 | 22 → 20 | 24 → 24 |
| coupures de 30 ms, 1 par seconde | 110 → 98 | 111 → 110 | 112 → 112 |

Le gain est net sur des pertes au hasard pour les images moyennes (parité qui passe de 37 % à 50 % des données), et sur les petites images face aux coupures courtes. Contre une coupure de 3 ms ou plus, aucune règle de parité ne sauve une image plus grande : la coupure emporte l’image et sa parité. Sur une liaison sans perte, les paquets envoyés sont exactement les mêmes.

Écarté après simulation (`.worktrees/microphone-speech/codec-bench/loss_patterns.py`) : étaler tous les paquets d’une image sur la période d’image. Cela aide contre des coupures d’une milliseconde, mais ajoute 5 à 10 ms de latence à chaque image, touche davantage d’images à chaque coupure et en perd plus dès que la coupure dépasse ce que la parité couvre (29 → 40 images perdues par minute pour des images de 17 paquets et des coupures de 3 ms).

Non vérifié sur une liaison réelle qui perd des paquets : le laboratoire n’en a pas. La première session sur une mauvaise connexion laissera les lignes « Video loss in the last minute » dans le journal, qui diront si les pertes sont isolées (blocs reconstruits ou abandonnés, suites d’une image) ou des coupures (suites de plusieurs images), donc ce que cette option peut rattraper.

## Vérification effectuée

- Tests autonomes : `tools/tests/adaptive_fec_checks.cpp` (parité adaptative et règle de budget, vérifiée sur les valeurs réelles 15 000 → 10 988 et 3 000 → 1 988 kbps) et `tools/tests/idr_spacing_checks.cpp` (une rafale de 100 demandes en dix secondes donne 22 images-clés au lieu de 100, et aucune demande n’est perdue).
- Encodeur réel : un programme D3D11/NVENC indépendant a confirmé sur la RTX 3070 de ce PC, en HEVC P1 faible latence, que le débit suit une hausse sans réinitialisation ni image-clé, y compris au-delà du débit initial, et que l’invalidation de 8 à 11 images consécutives réussit sans image-clé avec les tampons élargis, de 1280×720 à 120 FPS jusqu’à 3840×2160 à 90 FPS.
- Règles du retour arrière automatique : 16 scénarios de journaux synthétiques, plus la lecture d’un journal réel de l’hôte.
- Scénario de bout en bout : `tools/session/python/check-stream-performance.py`, avec l’hôte dans la VM jetable et le client dans l’émulateur (résultats dans `microphone-speech/stream-performance-*.json`). Dernier passage, 11 novembre 2026, H.264 640×360 à 90 FPS, 12 Mbps :
  - vérifié : négociation à 90 FPS ; écran immobile sans image perdue, paquets de 349 octets en moyenne ; le même écran sans image perdue une fois la parité ramenée à un paquet par image ; flux animé maintenu ; débit à chaud appliqué par le canal de contrôle ; parité qui descend de 20 à 10 %, passe à un paquet minimum puis revient à deux à la première perte ;
  - constaté, sans valeur de preuve dans ce labo (voir Limites) : débit resté à 12 Mbps sur lien rapide avec un flux de 2,6 Mbps ; lien bridé à 1,5 Mbps, budget ramené de 12 à 3 Mbps en 3,6 s puis à 1,2 Mbps, session conservée, 7,8 images par seconde encore livrées contre 13,2 avant ; 34 demandes d’image-clé sur 74 retenues par l’espacement.

## Installation et retour arrière

Ce PC n’est joignable que par son propre flux. `install-stream-performance.ps1` :

1. vérifie l’empreinte du binaire compilé et celle du binaire installé, Secure Boot et l’état du service ;
2. sauvegarde `sunshine.exe`, `sunshine.conf`, l’interface web et l’état d’appairage ;
3. arrête le service, remplace le binaire et l’interface web, modifie les trois réglages, donne la permission d’envoyer des fichiers aux clients qui ont déjà celle d’en télécharger (voir `docs/envoi-fichier-fr.md`), redémarre ;
4. contrôle que le serveur répond et que les clients appairés, leurs autres permissions et l’identité TLS sont inchangés ; sinon il restaure tout de suite ;
5. arme `stream-rollback-watchdog.ps1`, tâche planifiée SYSTEM qui lit le journal du serveur.

Le garde-fou valide la mise à jour dès qu’une session reste connectée cinq minutes. Il restaure l’ancien binaire, l’ancienne configuration et l’ancienne interface web si deux tentatives de connexion distinctes n’aboutissent à aucune session de cette durée (au plus tôt trois minutes après la première), si le serveur redémarre trois fois sans une telle session, ou si le service reste arrêté deux minutes.

Les quatre options de ce travail (`host_adaptive_fec`, `video_short_packets`, `video_key_frame_spacing`, `nvenc_hevc_rfi_reach`) sont réglables dans l’interface web, Paramètres → Vidéo, avec une description qui commence par leur effet, « Performance » ou « Qualité », et par client sur la page Appareils. Son verdict est écrit dans `C:\Program Files\MoonlightMic\rollback\`.

En pratique : si l’image est cassée après la mise à jour, se déconnecter, réessayer une fois, puis attendre trois minutes ; l’ancienne version revient seule.

### Sans invite Windows à chaque étape

`tools/deployment/admin-session.ps1` demande l’élévation une seule fois et laisse ouverte une fenêtre administrateur qui n’exécute que les scripts de `tools/deployment` que `invoke-admin.ps1` lui demande, en les affichant ; la fermer retire l’accès, et elle se ferme seule après 48 heures. Elle sert à installer (`invoke-admin.ps1 -Script install-stream-performance.ps1`), à lire le verdict du garde-fou (`read-update-verdict.ps1`), les réglages du serveur installé (`read-host-settings.ps1`) et à démarrer la VM de test (`start-stream-lab.ps1`).

## Suite : économie de débit

Les options ajoutées le 12 novembre 2026 (paquets de taille égale, plafond de qualité, résolution adaptative, images de référence, microphone compressé), leurs mesures et leurs limites sont dans `docs/economie-debit-fr.md`.

## Limites

- La VM de test n’a pas de carte graphique : le scénario de bout en bout utilise l’encodeur logiciel, qui applique un changement de débit en reconstruisant l’encodeur, avec à chaque fois une image-clé bien plus grosse que son tampon, et qui ne capture un écran animé qu’à 10 à 18 images par seconde. Le chemin NVENC a été vérifié au niveau de l’API, pas dans une session complète.
- L’émulateur ne décode pas un flux animé en temps réel : sa file de décodage déborde et il réclame des images-clés sans qu’aucun paquet ne soit perdu. Sa limite de débit (`adb emu network speed`) jette les paquets au lieu de les retarder, et la lever coupe le flux vidéo. Le comportement du contrôleur de débit sur un lien étroit y est donc observé, pas démontré : la référence reste la simulation (`tools/tests/AdaptiveBitrateChecks.java` côté client) et l’essai sur le lien réel.
- Le passage de l’écran virtuel en résolution et cadence automatiques n’a pas pu être essayé sur ce PC avant l’installation ; c’est la raison d’être du garde-fou.
- Aucune mesure sur le lien WireGuard réel ni sur la tablette.
