# Économie de débit — hôte Vibeshine

Objectif : la même image avec moins de données, ou une meilleure image dans le même débit, sans ajouter de latence. Ce document décrit ce qui a été cherché, mesuré, retenu et écarté le 12 novembre 2026, et les options ajoutées. Le client Android correspondant est décrit dans `docs/economie-debit-fr.md` du dépôt Moonlight.

## Résumé

| Option | Où | Défaut | Effet mesuré | Coût |
|---|---|---|---|---|
| Paquets de taille égale (`video_equal_packets`) | hôte | activé | 11 à 25 % de données en moins vers 1,5 Mbps à 90 FPS, 4 à 12 % vers 3 Mbps, 2 à 3 % à haut débit | aucun |
| Microphone compressé (Opus) | client | activé | débit montant du micro divisé par 8 à 11 | aucun audible sur la voix |
| Plafond de qualité (`video_quality_cap`) | hôte ou client | désactivé | niveau 1 : 20 % de données en moins en moyenne, jusqu’à 84 % sur du bureau ; niveau 3 : 28 % | 0,3 point VMAF en moyenne au niveau 1, 1 point au niveau 3 |
| Images de référence (`nvenc_reference_frames`) | hôte | 1 | 3,5 % de débit en moins à qualité égale avec 4 ; 6 % avec le préréglage P4 en plus | encodage plus lent |
| Résolution adaptative (`video_adaptive_resolution`) | hôte, à la demande du client | permis par l’hôte, désactivé sur le client | non confirmé par les mesures objectives | image plus douce, une image-clé par changement |

Les deux premières sont actives d’office avec un client à jour : elles ne retirent rien à l’image. Les autres sont des choix.

## Ce que mesure le banc

`.worktrees/microphone-speech/codec-bench/bench.py` encode huit séquences publiques (Xiph.org, jeu de test AOM : cinq jeux, trois contenus d’écran, 1080p à 60 ou 30 images/s) avec NVENC sur la RTX 3070, dans la forme que l’hôte utilise — débit constant, tampon d’une image, aucun réordonnancement, GOP infini — puis compare chaque image décodée à la source (VMAF, PSNR). L’image-clé initiale et les vingt premières images sont exclues : un flux ne recommence jamais. Les chiffres « BD-rate » ci-dessous sont l’écart de débit à qualité égale, en moyenne sur quatre débits (1 à 6 Mbps) et les huit séquences ; négatif = moins de bits.

Ce sont des séquences de deux secondes en 1080p : elles classent les réglages, elles ne prédisent pas un débit sur la tablette. En bits par pixel, 2 Mbps en 1080p60 correspondent à peu près à 6 Mbps en 1600p90.

## Réglages de l’encodeur NVENC (HEVC)

| Réglage, un seul à la fois | VMAF | PSNR | Retenu |
|---|---|---|---|
| H.264 au lieu de HEVC | +41,5 % | +56,8 % | HEVC reste le codec à utiliser |
| Préréglage P4, une image de référence (ce que fait `nvenc_preset = 4` aujourd’hui) | −1,9 % | −3,2 % | déjà réglable |
| 2 images de référence (P1) | −2,5 % | — | nouvelle option |
| 4 images de référence (P1) | −3,5 % | — | nouvelle option |
| P4 et 4 images de référence | −6,1 % | −7,2 % | combinaison des deux |
| P5 et 4 images de référence | −7,1 % | −7,9 % | idem, encodage encore plus lent |
| Deux passes désactivées | +26,1 % | +28,5 % | non : le quart de résolution actuel est le meilleur |
| Deux passes pleine résolution | +12,7 % | +12,6 % | non |
| AQ spatial | +10,2 % | +9,9 % | non (les métriques le pénalisent ; l’option existe) |
| AQ temporel | 0,0 % | — | non |
| Images B unidirectionnelles | +0,9 % | — | non : la carte les accepte, sans gain |
| Prédiction pondérée | +0,7 % | — | non |
| Réglage « faible latence » au lieu d’« ultra faible latence » | 0,0 % | 0,0 % | identiques |
| Encodage 10 bits d’une source 8 bits | −4,5 % sur les jeux, +12 % sur l’écran | — | non : mauvais pour le texte |
| Tampon de débit de 1,5 à 5 images | +0,5 à +2,6 % | — | non : il fait utiliser tout le budget, pas mieux le dépenser |

Deux enseignements. Le gain attribué au préréglage P4 vient surtout des images de référence multiples que ce préréglage utilise par défaut, et que l’hôte forçait à une : d’où `nvenc_reference_frames`. Et sur le contenu d’écran (texte qui défile, fenêtres) le gain est bien plus grand que sur les jeux : −10 à −19 % contre −1 à −3 %.

`nvenc_reference_frames` (1 à 4, défaut 1) fixe le nombre d’images précédentes dont une image H.264/HEVC peut se servir. Le tampon de références gardé pour l’invalidation d’images n’est pas touché. Pour le meilleur rendement mesuré : `nvenc_reference_frames = 4` et `nvenc_preset = 4`, au prix d’un encodage plus lent (voir « Limites »).

## Paquets de taille égale

Le protocole découpe chaque image en paquets de la taille négociée. Le dernier est complété par des zéros, et chaque paquet de parité est aussi long qu’un paquet de données plein. À 90 images/s et quelques Mbps, une image fait deux à cinq paquets : ce remplissage et cette parité surdimensionnée pèsent lourd.

Avec `video_equal_packets`, l’image est répartie également sur le même nombre de paquets (`src/video_packet_layout.h`) : tous rétrécissent à la taille dont l’image a besoin, parité comprise. Reed-Solomon travaille colonne d’octets par colonne d’octets, donc un bloc de paquets plus courts est un bloc ordinaire. Le client doit seulement donner à un paquet reconstruit la longueur de son bloc plutôt que la longueur négociée, ce qu’il annonce (bit 0x2 de `streamOptions`). Contrairement au retrait des zéros en fin de paquet (`video_short_packets`, limité aux images d’un seul paquet et aux flux non chiffrés), cela vaut aussi pour les flux chiffrés.

Les images-clés gardent le découpage classique : Moonlight attend dans leur premier paquet tout ce qui précède l’image (jeux de paramètres et, avec x264, un message de plusieurs centaines d’octets), ce que seul un premier paquet plein garantit. L’oubli de cette règle faisait planter le client à la première image ; l’essai en labo l’a montré.

Mesure, en rejouant le découpage de l’hôte sur les tailles réelles d’images encodées par NVENC (`codec-bench/packet_padding_real.py` ; VPN WireGuard, paquets de 1024 octets, une parité par image, flux non chiffré) :

| Vidéo encodée | Sur le lien, avant | Après | Économie |
|---|---|---|---|
| 0,8 Mbps à 60 images/s (jeu) | 1,63 Mbps | 1,42 Mbps | 13 % |
| 0,7 Mbps à 60 images/s (jeu de stratégie) | 1,69 Mbps | 1,27 Mbps | 25 % |
| 1,8 Mbps à 60 images/s (jeu) | 2,75 Mbps | 2,56 Mbps | 7 % |
| 1,1 Mbps à 30 images/s (page web) | 1,64 Mbps | 1,49 Mbps | 9 % |
| 3,7 Mbps à 60 images/s (jeu) | 4,92 Mbps | 4,70 Mbps | 4 % |
| 7,5 Mbps à 60 images/s (jeu) | 9,75 Mbps | 9,51 Mbps | 2 % |

Ce tableau montre aussi ce qui reste : à bas débit et haute cadence, les en-têtes (120 octets par paquet dans un tunnel) et la parité (au moins un paquet par image) doublent presque ce qui traverse le lien. Voir « Pistes non retenues ».

## Plafond de qualité

Un encodeur à débit constant auquel on donne plus de bits que le contenu n’en demande les dépense quand même, en détail que personne ne voit. `video_quality_cap` pose un plancher sous son quantificateur (`src/video_quality_cap.h`) : ces bits ne sont pas envoyés. Le contenu exigeant, qui n’atteint jamais le plancher, ne change pas ; le débit reste le plafond qu’il a toujours été.

| Niveau | Plancher H.264 / HEVC | Données économisées (moyenne) | Sur du bureau | VMAF, moyenne | VMAF, pire cas |
|---|---|---|---|---|---|
| 0 | aucun | — | — | — | — |
| 1 léger | 20 / 21 | 19,5 % | 0 à 84 % | −0,3 | −1,7 |
| 2 moyen | 23 / 24 | 23,5 % | 3 à 88 % | −0,5 | −2,6 |
| 3 fort | 26 / 27 | 28,3 % | 14 à 91 % | −1,0 | −4,2 |

Mesuré sur NVENC HEVC avec exactement ces planchers (21, 24, 27), budgets de 3,5 à 20 Mbps, huit séquences ; les planchers H.264 sont posés un cran plus bas, sans mesure propre. Un plancher de 30 économisait 34 % pour 2 points de VMAF en moyenne et 6 dans le pire cas (du texte) : trop visible, non proposé. Sur les jeux exigeants (trois des cinq séquences), l’économie est nulle sous 12 Mbps : le quantificateur y est déjà au-dessus du plancher. Exemple de bureau : une page web qui défile, budget de 6 Mbps, passe de 2,9 à 1,4 Mbps au niveau 1 pour 0,4 point de VMAF.

Le client peut demander un niveau (bits 4 et 5 de `streamOptions`, réglage « Plafond de qualité » de Moonlight) ; le plus fort des deux, hôte et client, s’applique. NVENC et encodeurs logiciels.

## Résolution adaptative

Avec `video_adaptive_resolution`, et seulement pour un client qui l’annonce (bit 0x1 de `streamOptions`), l’encodeur peut travailler sous la taille du client. `src/video_resolution_scaler.h` décide à partir du quantificateur moyen de chaque seconde :

- au-dessus de 40 pendant deux secondes, par un encodeur qui utilise au moins la moitié de son budget : un cran plus petit (75 %, 60 %, 50 % de chaque dimension, jamais sous 480 lignes) ;
- sous 30, ou quand les images font moins du quart du budget (écran devenu immobile) : un cran plus grand, après huit secondes au moins, seize puis trente-deux si la montée précédente n’a pas tenu.

La taille du client, et le repère de son pointeur, ne changent jamais : son décodeur étire l’image. Chaque changement coûte une image-clé et une reconstruction de l’encodeur.

**Ce que disent les mesures.** Sur les huit séquences, de 0,5 à 6 Mbps, encoder en 83, 75, 67 ou 50 % puis étirer en bilinéaire n’a jamais battu la pleine résolution selon VMAF (ni sa variante NEG, insensible à l’accentuation) : même à un quantificateur de 48, l’image pleine taille garde 5 à 10 points d’avance. Avec un meilleur étirement, l’écart se réduit sans s’inverser : en moyenne −4 à −6 points pour 75 % en bicubique, −6 à −8 pour 67 % en Lanczos, avec une ou deux séquences de jeu sur huit où la taille réduite l’emporte à bas débit ; une accentuation après étirement n’apporte rien. Selon PSNR, les tailles sont à égalité sur les jeux à bas débit (écart de 0,1 dB). Les études et les services qui réduisent la résolution à bas débit s’appuient sur une préférence subjective que ces métriques ne mesurent pas ici. La fonction est donc livrée comme une option à essayer, désactivée par défaut côté client, et non comme un gain démontré.

Le quantificateur seul ne suffit pas à décider : l’encodeur logiciel garde un quantificateur de 45 à 55 sur un écran immobile dont les images font 80 octets. D’où le second critère, la part du budget réellement utilisée.

## Microphone compressé

Le client envoyait le micro en échantillons bruts : 100 paquets de 1000 octets par seconde, environ 0,8 Mbps montants. Il peut maintenant l’envoyer en Opus (voix, 32 kbps, trames de 10 ms) dans le même en-tête, type 5 (`src/microphone_wire.h`). L’hôte l’annonce par `ApolloMicrophoneOpus` dans `serverinfo` et accepte les deux formes.

Les trames compressées sont décodées dans l’ordre de leur numéro au moment de les jouer (`src/microphone_opus.h`), ce qu’un codec prédictif exige. Une trame perdue est reconstruite à partir de la redondance que porte la suivante quand celle-ci est déjà là, sinon prolongée par le décodeur ; les échantillons bruts, eux, n’avaient que le silence.

## Validation

Tests autonomes de l’hôte (`tools/run_host_checks.sh`, tous réussis) :

- `packet_layout_checks` : 332 000 assertions — même nombre de paquets, taille bornée, aucun octet perdu, moins d’un octet de remplissage par paquet ;
- `resolution_scaler_checks` : 36 assertions — seuils, lenteur des changements, mémoire d’une montée ratée, écran immobile, images-clés, planchers, cas de l’encodeur logiciel ;
- `microphone_contracts` : paquets compressés acceptés et bornés, décodage dans l’ordre malgré le désordre d’arrivée, trame perdue reconstruite, vrai aller-retour Opus avec 5 % de pertes (40 octets par trame au lieu de 960, niveau conservé).

Essais de bout en bout dans la VM et l’émulateur (`tools/session/python/check-stream-efficiency.py`, série complète réussie le 12 novembre 2026) :

- paquets égaux : le flux passe et aucune image n’est perdue sur un écran fixe ; sur un écran animé, les paquets passent de 1291 à 1003 octets en moyenne ; avec une application qui retire un paquet de chaque bloc et vérifie ce que la parité reconstruit, aucune erreur de reconstruction ;
- plafond de qualité : la demande du client arrive à l’encodeur comme plancher du quantificateur, et le même écran animé coûte 53 % de vidéo en moins au niveau 3 (1,4 contre 3,0 Mbps) ;
- résolution adaptative : un flux affamé passe en 960×540, le client suit sans que sa propre taille change, un écran immobile retrouve 1280×720, et rien ne bouge pour un client qui ne l’a pas demandé ;
- microphone : 109 kbps montants au lieu de 845, l’hôte accusant réception dans les deux formes.

## Limites

- Rien de tout cela n’a été essayé sur la tablette ni sur le lien réel. La VM encode en logiciel (x264), l’émulateur décode en logiciel : le labo prouve les mécanismes, pas la qualité d’image ni la latence.
- Le décodeur de la tablette doit accepter un changement de taille en cours de flux pour la résolution adaptative ; le client ne l’annonce que si tous ses décodeurs déclarent la lecture adaptative, mais seul un essai réel le confirmera.
- Le coût de `nvenc_reference_frames` et de P4 n’a pas été mesuré dans une session réelle de l’hôte, seulement avec ffmpeg sur la même carte, en 2560×1600 à 90 images/s : l’encodeur est occupé à 37 % en P1, 38 % en P1 avec quatre références, 66 % en P4 avec quatre références, 73 % en P5. Les références ne coûtent donc presque rien ; P4 double à peu près le temps d’encodage de chaque image, soit quelques millisecondes de latence.
- L’invalidation d’images de référence avec plusieurs références par image n’a pas été essayée : le labo n’a pas de carte NVIDIA. C’est pourquoi `nvenc_reference_frames` reste à 1 par défaut.
- Les économies du plafond de qualité sont mesurées en 1080p ; les planchers sont les mêmes quelle que soit la résolution.
- Sur un lien non chiffré, les images d’un seul paquet voyageaient déjà sans remplissage : les paquets égaux n’y ajoutent rien. Leur gain porte sur les images de plusieurs paquets et sur tous les flux chiffrés.

## Pistes non retenues

- **Parité à la demande.** À bas débit, un paquet de parité par image représente 30 à 50 % du trafic. S’en passer tant que le lien ne perd rien économiserait autant, au prix d’une image figée à chaque perte isolée, le temps d’une réparation par invalidation de référence. Non fait : sur une mauvaise connexion, les pertes sont justement fréquentes.
- **Retransmission sélective à la place de la parité.** Efficace quand l’aller-retour est court (les travaux cités la réservent à moins de 20 à 40 ms), mais c’est un nouveau protocole des deux côtés.
- **Cadence adaptative.** Diviser la cadence par deux double les bits par image, et plusieurs études la préfèrent à bas débit. Non fait : la demande est de garder le plus d’images par seconde possible.
- **Zones d’intérêt autour du pointeur**, pré-filtrage, codecs neuronaux : gains non établis pour ce cas, ou hors de portée d’une tablette à 90 images/s.
- **Taille de paquet calée sur le tunnel.** Avec les paquets égaux, la taille maximale n’a presque plus d’effet sur le total.
