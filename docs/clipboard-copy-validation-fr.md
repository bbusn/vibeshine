# Copie de la sélection Windows vers Moonlight — 5 novembre 2026

Le serveur ouvrait le bureau interactif avec les droits de lecture, écriture et bascule. `SetThreadDesktop` réussissait, mais `SendInput` retournait zéro avec `ERROR_ACCESS_DENIED` (5). L'API répondait alors 503 et Android affichait « Copie impossible ».

Le correctif ajoute `DESKTOP_JOURNALPLAYBACK` au handle utilisé par le thread de copie. Dans la VM, le même test sans ce droit reproduit l'erreur ; avec ce droit, les quatre événements Ctrl+C sont acceptés. Aucun hook de journalisation n'est installé. Les restrictions au bureau Default, à la session console active, au client autorisé et à un flux vidéo actif sont conservées. Voir les [droits des bureaux Windows](https://learn.microsoft.com/en-us/windows/win32/winstation/desktop-security-and-access-rights).

## Validation effectuée

- Compilation complète du serveur Release réussie.
- Tests natifs exécutés dans `ApolloMicrophone-Test` : reproduction de l'ancien refus 503, copie Unicode et multiligne 200, absence de sélection 204 sans export de l'ancien presse-papier, texte dépassant la limite 413, modificateur Ctrl maintenu 409.
- Compilation des APK debug et d'instrumentation réussie. Le client de production n'a pas été modifié ; seule l'instrumentation Android a été étendue.
- Trois copies successives par le vrai bouton du menu flottant, sur l'émulateur Android 11/API 30, avec session vidéo rendue et HTTPS authentifié : texte Windows identique au presse-papier Android, y compris accents, chinois, emoji et CRLF. Réseau direct, sans relais ADB.
- Secure Boot de la VM conservé. La machine Windows réelle et son client Android n'ont pas été mis à jour dans cette étape.

Les preuves et le binaire exact sont dans `releases/clipboard-access-fix` à la racine du workspace. L'installation Windows est assurée par `tools/deployment/install-clipboard-access-fix.ps1` : elle vérifie les empreintes, sauvegarde le binaire précédent, redémarre le service et contrôle la conservation des appairages, permissions et certificats.

## Installation sur le PC Windows

Après l'accord explicite de l'utilisateur, le binaire testé a été installé le 5 novembre 2026 dans `C:\Program Files\MoonlightMic`. La sauvegarde se trouve dans `.worktrees/apollo-deployment/backup-20261104-082746/clipboard-access-20261105-141231`. Le service `SunshineService` a redémarré et répond à `serverinfo`. Les deux clients appairés, leurs permissions, l'identité TLS et Secure Boot sont conservés. L'empreinte installée correspond au binaire testé (`8DD93A16A566E39088AB663FCE71587F9027EE0F4578F081F39730598C534CEA`).

Les résultats sont conservés dans `releases/clipboard-access-fix/installation-result.json` et `host-health-result.json`. La copie sur l'appareil Android physique reste à essayer par l'utilisateur. Le contrôle HTTPS sans certificat client a été rejeté avant toute réponse HTTP ; il ne constitue pas une répétition de la copie authentifiée réalisée dans la VM.

## Rejouer

Depuis le dépôt serveur, avec l'environnement MSYS2 existant :

```powershell
g++ -std=c++20 -O0 -static tools/tests/host_clipboard_checks.cpp -o build/microphone-tests/host-clipboard-checks.exe -lwtsapi32
cmake --build build/microphone-release --target sunshine --parallel 2
```

Le contrôleur `tools/vm_session_controller.ps1` vérifie le disque et l'identité de la VM. Y transférer le test natif et le serveur compilé, puis appeler par sa file `tools/session/test-clipboard-copy.ps1`. Pour le test complet, préparer le certificat public du client de laboratoire et exécuter `tools/session/prepare-clipboard-copy.ps1`, puis copier `tools/session/python/check-clipboard-copy.py` dans `microphone-speech` et l'exécuter avec son environnement Python. Il utilise les APK debug et d'instrumentation fraîchement compilés.

Le laboratoire contenait un ancien réglage d'écran virtuel avec catalogue indisponible. La préparation crée un fichier `clipboard-lab.conf` séparé, utilise l'écran existant et conserve l'état d'appairage. La fixture est lancée avec le compte interactif limité ; ses résultats sont écrits dans son dossier temporaire.

Limites : aucun essai sur l'appareil Android physique. L'analyse MakeProps à la racine du workspace est bloquée par l'accès refusé à une ancienne sauvegarde protégée ; les compilations et essais comportementaux ci-dessus ont bien été exécutés. Les erreurs initiales de compilation liées au PATH Git et à `HOST_OS` du NDK ont été corrigées dans l'environnement des commandes, sans modifier le produit.
