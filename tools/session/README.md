# Laboratoire de session microphone

Ces outils sont réservés à la VM jetable `ApolloMicrophone-Test` et à un émulateur Android de test. Le contrôleur vérifie le disque de cette VM et l'identité de l'invité avant toute exécution. Le pilote de développement est installé dans l'invité ; les protections du PC hôte restent actives.

## Préparation

Disposition utilisée, dans un dossier commun : `apollo-microphone`, `moonlight-microphone`, `microphone-vm` et `microphone-speech`. Les deux premiers sont les worktrees de développement. Le laboratoire Windows et ses identifiants DPAPI proviennent de `tools/vm_microphone.ps1`. Le pilote et les outils natifs doivent être compilés ; le client et son APK d'instrumentation doivent être installés dans l'émulateur `emulator-5554`, avec l'autorisation microphone.

Copier les fichiers de `tools/session/python` dans le dossier `microphone-speech`. Créer un environnement Python 3.12 `.venv` dans ce dossier et installer `requirements.txt`. Les scripts s'exécutent depuis ce dossier. Ils n'utilisent aucune clé d'API. Les fichiers audio, caches du modèle, credentials et disques ne doivent pas être ajoutés au dépôt.

Lancer `tools/vm_session_controller.ps1` depuis Apollo, puis valider l'UAC Windows. Le contrôleur prépare la session interactive de l'invité, copie Apollo et arrête le laboratoire après 90 minutes d'inactivité. Chaque requête réarme ce délai. Attendre `microphone-vm/session-control/ready.json`. Les opérations `run` exécutent uniquement les scripts `.ps1` de ce dossier **dans l'invité**, avec PowerShell Direct.

Depuis `microphone-speech`, avec le Python de `.venv` :

```text
python lab.py run script=CHEMIN_ABSOLU_APOLLO/tools/session/start_apollo.ps1
python bootstrap.py
```

`bootstrap.py` utilise le mécanisme d'appairage Moonlight existant avec un PIN de laboratoire ; aucun appairage supplémentaire de microphone. Il conserve le certificat dans le stockage privé Android. Après `session_ready`, arrêter ce bootstrap avec `python android.py stop` depuis une autre console. Les suites suivantes démarrent leur propre instrumentation et exigent un UUID de test frais.

Un nouveau client Apollo reçoit initialement les droits list/view. Pour lui permettre de lancer Desktop dans cette VM, exécuter `authorize-lab-client.ps1` via `lab.py run`, puis relancer le bootstrap si nécessaire. Ce script est limité aux clients nommés « Microphone Session Lab » dans l'invité vérifié et accorde seulement list/view/launch.

Les commandes sont écrites avec `run-as` dans le stockage privé de l'application debug. Le fichier public ne sert qu'à lire l'état. Le test `check-private-command.py` vérifie réellement ce transfert ; un fichier poussé par ADB root dans le stockage externe peut être illisible par l'application sur Android 11.

## Scénarios et voix

```text
python prepare.py
python run-controls.py
python final-voice.py
python quiet-voice.py
python publish-validation.py
```

- `run-controls.py` ouvre le vrai `Game` et exige une image rendue, une session connectée et AudioRecord. Les commandes passent par le vrai interrupteur flottant. Les interruptions réseau sont des règles temporaires du pare-feu de l'invité, limitées au pair du laboratoire et supprimées dans `finally`.
- `prepare.py` télécharge trois enregistrements français Google FLEURS, révision figée, CC-BY-4.0. Les niveaux sont normalisés et documentés. Le modèle faster-whisper-small est exécuté localement.
- `final-voice.py` désactive la capture, envoie le WAV connu via les vraies classes DSP/paquets Android et le token réel de la session, capture le périphérique Windows et compare les transcriptions. **La source vocale de cette fixture contourne AudioRecord.** Elle ne valide donc pas le microphone physique ni les effets Android AEC/NS.
- `quiet-voice.py` répète avec une source réduite à 25 % (-12,04 dB).
- La fixture prépare les paquets avant son horloge temps réel pour éviter les rafales artificielles dues au JIT. Le WAV Windows est téléchargé uniquement après sa fermeture complète. Les transcriptions normalisées, les métriques et les empreintes restent dans `comparison*.json`.

Le modèle mesuré est Systran/faster-whisper-small, révision `536b0662742c02347bc0e980a01041f333bce120`. La préparation et l'ASR utilisent un tableau NumPy pour éviter une incompatibilité entre certaines versions PyAV et le décodage de fichiers de faster-whisper.

## Particularités observées

Sur le réseau virtuel de ce PC, certaines réponses RTSP TCP directes sont tronquées d'un octet. Le laboratoire a utilisé `rtsp-proxy.py` (écoute locale sur un port attribué par Windows), `adb reverse tcp:48010 tcp:PORT` puis une règle DNAT **dans l'émulateur de test** pour la seule destination IP invitée et le seul TCP 48010. UDP vidéo, contrôle et microphone restent directs. Ce relais ne fait pas partie du produit et ne résout pas la cause de la troncature. La suite doit mentionner explicitement son utilisation. Ne remplacer aucune redirection ADB existante d'un autre travail.

Sur l'image API 35, les tentatives d'injection de parole avec `injectAudio` gRPC et les émulateurs officiels 37.2.13 et 36.4.9 ont expiré ou produit du bruit. Le cycle de vie AudioRecord passe sur cette image ; la parole y reste non validée. La validation vocale effective utilise l'image API 30 décrite ci-dessous. Voir `docs/microphone-session-validation-fr.md` pour les résultats exacts.

Cette limite concerne l'image API 35 utilisée initialement. Une image officielle Android 11/API 30 avec audio HDA permet ensuite l'injection correcte à travers le vrai AudioRecord. `prepare-api30.py` télécharge et vérifie cette image, puis crée un SDK et un AVD dans le laboratoire. Lancer cet AVD avec le serveur gRPC local 8554 et JWT, puis utiliser `prepare-device.py --rtsp-adb --http-adb`. Les deux relais Python doivent être démarrés avant : `rtsp-proxy.py` et `http-lab-proxy.py` (ports locaux attribués automatiquement).

Pour cette validation naturelle, générer les clients gRPC avec `generate-grpc.py` après copie du sous-dossier `proto`, puis lancer `natural-api30-validation.py` et `publish-natural-validation.py`. La voix connue est injectée avant AudioRecord ; ce test ne contourne pas la capture de production. Il répète ensuite les commandes de session et réinjecte une phrase après les cycles. `complete-api30-validation.py` enchaîne aussi le rapport et le nettoyage. Les relais HTTP/TLS et RTSP ne font pas partie du produit ; les UDP média et microphone restent directs.

## Fin du laboratoire

Arrêter l'instrumentation avec `android.py stop`, désactiver l'entrée hôte de l'émulateur, retirer uniquement la règle DNAT et la redirection ADB créées pour ce test, puis arrêter le relais. Exécuter `cleanup.ps1` via `lab.py run`, puis demander `lab.py stop` au contrôleur. Celui-ci retire ses règles de pare-feu, restaure la connexion réseau précédente de la VM et l'arrête. Contrôler son résultat et l'état final de la VM ; un accusé de réception de la demande `stop` ne prouve pas à lui seul l'arrêt effectif.
