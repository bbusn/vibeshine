# Reprendre Moonlight Android et Vibeshine

État relevé le 2 décembre 2026. Moonlight Android est le client Android. Vibeshine est l’hôte de streaming Windows. Les deux projets conservent leur ascendance Git et leurs licences amont.

## Sources et historique

| Projet | Fork | Base utilisée | Branche de travail |
|---|---|---|---|
| Vibeshine | [bbusn/vibeshine](https://github.com/bbusn/vibeshine) | [Nonary/vibeshine 2.0.6](https://github.com/Nonary/vibeshine/tree/2.0.6), `9c02f262a` | `bbusn` |
| Moonlight Android | [bbusn/moonlight-android](https://github.com/bbusn/moonlight-android) | [moonlight-stream/moonlight-android v12.2](https://github.com/moonlight-stream/moonlight-android/tree/v12.2), `b48494cb9` | `bbusn` |

```powershell
git -c core.longpaths=true clone --branch bbusn --recurse-submodules https://github.com/bbusn/vibeshine.git
git -c core.longpaths=true clone --branch bbusn --recurse-submodules https://github.com/bbusn/moonlight-android.git
```

Sur Windows, utiliser un chemin de développement court. Après un changement de branche ou de version, exécuter `git submodule sync --recursive` puis `git -c core.longpaths=true submodule update --init --recursive`. Le fork Android contient aussi `native-core`, qui publie l’historique de `moonlight-common-c` et ses modifications locales. La branche Android référence un commit précis de ce noyau. Publier d’abord le noyau lors d’une modification native, puis mettre à jour le pointeur dans la branche Android. Les variantes Android sauvegardées (`principal`, `microphone`, `menu-flottant`) restent accessibles dans son historique.

Pour retrouver ce qui a changé, comparer `9c02f262a..bbusn` dans Vibeshine et `b48494cb9..bbusn` dans Android. Les fiches en français de `docs/` décrivent le micro, les permissions, le menu flottant, les raccourcis et les adaptations de débit. Préférer un merge explicite des mises à jour amont après compilation et vérification des deux côtés.

## Compiler Moonlight Android

La base de production relevée est Android `versionName 12.2`, `versionCode 326`. Les fichiers Gradle font foi après modification. Outillage relevé lors de la reprise : Android Studio avec JBR 25.0.4, wrapper Gradle 9.7.1, Android Gradle Plugin 9.4.0, `compileSdk` 37, `targetSdk` 36, NDK `29.0.14206865`, Android SDK Build Tools `36.0.0` et `platform-tools`. Le code Java cible la compatibilité Java 17 et le daemon Gradle utilise Java 25.

Dans PowerShell, depuis le dépôt Android :

```powershell
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
.\gradlew.bat :app:assembleNonRootDebug :app:assembleNonRootDebugAndroidTest
```

L’APK debug se trouve dans `app/build/outputs/apk/nonRoot/debug/` et l’APK d’instrumentation dans `app/build/outputs/apk/androidTest/`. Pour une machine neuve, laisser Gradle télécharger les dépendances avant d’utiliser `tools/build_release.ps1`, qui fonctionne en mode hors ligne. Pour la release, préchauffer aussi les dépendances de `:app:assembleNonRootRelease`. Depuis PowerShell, passer `-Keystore` avec le chemin privé du fichier PKCS#12. Vérifier la signature avec `apksigner verify --print-certs` et la comparer à celle de l’APK installé ou de référence avant de tester une mise à jour. Pour l’installation de test, utiliser un émulateur ou un appareil dédié. Le script de release peut conserver l’APK courant et l’APK précédent dans un dossier `releases` à côté du dépôt.

## Compiler Vibeshine sous Windows

Outillage mesuré : MSYS2 UCRT64 x64, GCC 16.2.0, CMake 4.4.5, Ninja 1.13.2, Node.js 22.23.3 et SDK .NET 10.0.403. Le labo historique utilisait le paquet `Microsoft.Windows.WDK.x64` `10.0.26100.2454` pour les travaux de pilotes. Pour reconstruire le produit, utiliser des pilotes signés et les sources de dépendances indiquées dans le dépôt. La liste de paquets MSYS2 et le cas WebRTC figurent dans [`docs/building.md`](https://github.com/bbusn/vibeshine/blob/bbusn/docs/building.md). La chaîne Windows du projet est dans [`.github/workflows/ci-windows.yml`](https://github.com/bbusn/vibeshine/blob/bbusn/.github/workflows/ci-windows.yml). Réinstaller SQLite et `nlohmann-json` UCRT64 si la configuration locale les signale absents.

Depuis le shell UCRT64, à la racine du dépôt :

```bash
cmake -S . -B build/microphone-release -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_DOCS=OFF -DBUILD_TESTS=ON \
  -DSUNSHINE_DOTNET_EXECUTABLE="$(command -v dotnet)"
cmake --build build/microphone-release --target sunshine --parallel 8
./tools/run_host_checks.sh
```

Le binaire attendu est `build/microphone-release/sunshine.exe`. Selon le scénario, compiler aussi `sunshine_wgc_capture`, `sunshinesvc`, `dxgi-info`, `audio-info` et `moonlight-file-picker`. Le packaging Windows, les interfaces Web et les pilotes suivent la configuration CMake et le workflow Windows du dépôt. `tools/run_host_checks.sh` exécute les contrôles C++ du protocole et du micro. Pour le premier lancement, utiliser une configuration de test isolée.

## Recréer le laboratoire

### VM Windows

La VM historique Hyper-V `ApolloMicrophone-Test` servait ensuite aux essais Vibeshine. Paramètres historiques : génération 2, Windows 11 Enterprise LTSC Evaluation x64, 4 vCPU, 6 Gio de RAM, VHDX dynamique de 64 Gio. Créer une VM vierge à partir d’une ISO officielle. Pour valider le scénario actuel avec pilotes signés, activer Secure Boot et utiliser un réseau de test isolé accessible depuis le client de test. Installer Vibeshine et les pilotes signés nécessaires au scénario. Avec PowerShell Direct ou la console Hyper-V, vérifier l’identité de l’invité avant d’exécuter des scripts. Créer un compte invité de test et un appairage neuf. L’installation de streaming de production est un environnement distinct.

Les procédures et contrôleurs de session sont dans `tools/session`, `tools/deployment` et `tools/vm_session_controller.ps1` de Vibeshine. Certains anciens scripts attendent les anciens noms du labo ou des chemins absolus. Relire leurs paramètres et utiliser la nouvelle VM, le nouveau dossier de travail et les nouvelles informations d’identification avant toute exécution. Le [guide Microsoft Hyper-V](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/deploy/export-and-import-virtual-machines) décrit l’export et l’import si un nouveau labo doit être conservé.

### Émulateurs Android

| Usage | Image officielle | Réglages relevés |
|---|---|---|
| Validation de la capture vocale réelle | `system-images;android-30;default;x86_64`, révision 11 | 4 vCPU, 2 Gio, 720 × 1280, sans Play Store |
| Menu, raccourcis et cycle de vie | `system-images;android-35;google_apis;x86_64` | 4 vCPU, 3 Gio, 1280 × 800, sans Play Store |

Créer ces AVD depuis Android Studio ou `sdkmanager` et `avdmanager`. Pour un résultat reproductible sur API 30, le [ZIP officiel Android 11 x86_64 r11](https://dl.google.com/android/repository/sys-img/android/x86_64-30_r11.zip) a pour SHA-1 `5e4de3946d46f88856c35efcc4d797b381456347`. L’[émulateur Windows x64 36.4.9](https://dl.google.com/android/repository/emulator-windows_x64-14788078.zip), build `14788078`, a pour SHA-256 `f93b0d51b3ea443ba7a068f2bc39cfdb30fae3ad0c98d001a7790d9acc85c6d5`. Le script `tools/session/python/prepare-api30.py` recrée l’image et l’AVD depuis les métadonnées Google. L’API 35 était utilisée pour les contrôles de session. La validation vocale naturelle de référence est sur API 30.

Installer les APK debug et d’instrumentation avec `adb`, autoriser le microphone et appairer le client au serveur de test. Pour automatiser la capture, créer un environnement Python 3.12 et installer `tools/session/python/requirements.txt`, puis suivre [`tools/session/README.md`](https://github.com/bbusn/vibeshine/blob/bbusn/tools/session/README.md) et les rapports dans `docs/`. Lancer le service gRPC de l’émulateur sur la boucle locale si le scénario l’exige. Pour l’ASR, le modèle `Systran/faster-whisper-small` a été utilisé à la révision `536b0662742c02347bc0e980a01041f333bce120` et `mobiuslabsgmbh/faster-whisper-large-v3-turbo` à `0a363e9161cbc7ed1431c9597a8ceaf0c4f78fcf`. Les extraits de parole française proviennent de Google FLEURS via le script `prepare.py`.

### Contrôles et livrables

1. Vérifier que les sous-modules sont initialisés aux révisions attendues et construire les deux exécutables de test.
2. Appairer un client neuf puis vérifier le lancement du bureau, le retour en session, la fermeture, le clavier, les raccourcis et le menu flottant.
3. Vérifier le micro et ses permissions, la coupure et la reprise de capture, puis le presse-papiers et le transfert de fichiers avec un compte de test.
4. Pour une modification réseau ou encodeur, mesurer débit et stabilité pendant une session. Le banc vidéo est dans `tools/codec-bench` de Vibeshine. Il attend les séquences AOM/Xiph citées dans `bench.py` et un FFmpeg Windows avec NVENC et libvmaf. Suivre `docs/economie-debit-fr.md` et `docs/performance-flux-fr.md`. Conserver les rapports, empreintes et mesures nécessaires pour comparer les versions.
5. Avant déploiement, vérifier la signature de l’APK de release et sauvegarder le binaire et la configuration en service. Les builds debug servent à valider le code et l’instrumentation.

## Sauvegarde privée et périmètre du nettoyage

Conserver à part le keystore Android `.p12`, son mot de passe dans le gestionnaire, un APK signé de référence et les configurations, certificats TLS et appairages nécessaires en production. Le fichier de mot de passe `.password.dpapi` dépend du compte et de la machine. N’ajouter aux forks ni données de validation privées, ni images de VM, ni fichiers d’identification, ni clés de signature.

Le dossier initial mesurait 100,8 Gio en taille logique. La VM Hyper-V de test représentait 55,7 Gio, les trois AVD 16,3 Gio logiques, les téléchargements du labo et le banc vidéo environ 11 Gio, les caches et sorties de build environ 3,8 Gio, le kit Windows 4,5 Gio et les copies de déploiement environ 1 Gio. Ces éléments se recréent à partir des procédures ci-dessus ou s’archivent séparément en cas de besoin. Seuls les deux dépôts de code et ce guide sont nécessaires à une copie de travail. Apollo était un ancien projet de test et de déploiement. Sur la machine auditée, `SunshineService` tourne depuis l’installation `C:\Program Files\MoonlightMic` et `ApolloService` était arrêté.
