# Microphone du client : périphérique d’enregistrement par défaut

Le micro de la tablette arrive sur le PC par le périphérique virtuel « Vibeshine Microphone » (pilote signé « Virtual Mic for AudioRelay », voir `src/microphone_audiorelay.h`). Une application qui ne nomme pas son micro prend celui que Windows désigne par défaut. Depuis le 14 novembre 2026, Vibeshine remet ce périphérique par défaut chaque fois que le micro du client démarre.

## Ce qui se passait

Relevé sur ce PC le 13 novembre 2026 :

- Windows tient trois périphériques d’enregistrement par défaut, un par rôle : général, multimédia et communications. Trois périphériques de capture sont actifs ici : « Vibeshine Microphone », « CABLE Output » (le câble qui sert au son du PC) et « Microphone (Steam Streaming Microphone) ».
- « Vibeshine Microphone » avait les rôles général et multimédia, mais le rôle communications revenait à « Steam Streaming Microphone », qui ne porte aucun son. Les applications qui prennent le périphérique de communication enregistraient donc du silence tant qu’on ne choisissait pas le bon micro à la main.
- Sur cette version de Windows, le choix est mémorisé par un rang (`Level:0`, `Level:1`, `Level:2` sous `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Capture\{id}`) : le périphérique actif de rang le plus élevé a le rôle. « Définir par défaut » relève le rang d’un rôle, pas forcément des trois.
- Le périphérique ne change pas d’état quand le micro est coupé ou réactivé depuis Moonlight : le journal `Microsoft-Windows-Audio/Operational` (événement 65) ne montre de changement qu’au démarrage du PC, et l’essai en laboratoire le trouve toujours listé micro coupé.

## Ce que fait Vibeshine

`src/microphone_default.h` (`capture_preference`), appelé par `src/microphone.cpp` quand le flux du micro s’ouvre vers le pilote, c’est-à-dire au début d’une session micro activé et à chaque réactivation depuis le menu du client :

- lit `CaptureEndpointId` dans `HKLM\SOFTWARE\Vibeshine\Microphone` (écrit à l’installation du micro par `vibeshine-microphone-endpoint.exe --configure-audiorelay`) ;
- attend que ce périphérique soit actif, dix secondes au plus ;
- pour chacun des trois rôles où il n’est pas déjà le périphérique par défaut, le désigne par `IPolicyConfig::SetDefaultEndpoint`, l’interface que le serveur utilise déjà pour la sortie audio.

Les appels se font sur un fil à part : ils peuvent durer plus que les 10 ms qui séparent deux écritures de voix. Rien n’est fait pendant que le micro est coupé ni en continu : un autre micro choisi sur le PC reste en place jusqu’à la prochaine activation du micro du client.

Pour le désactiver : valeur DWORD `PreferCaptureEndpoint` à 0 dans `HKLM\SOFTWARE\Vibeshine\Microphone`.

## Vérification

- `tools/run_host_checks.sh microphone-contracts` : les contrats du micro passent toujours (le fichier se compile seul, sans le reste du serveur).
- Laboratoire, `python check-microphone-default.py` dans `.worktrees/microphone-speech` (VM de test et émulateur démarrés) : les rôles sont donnés à un autre périphérique avant la session, la session les reprend ; ils sont redonnés à l’autre pendant la session, il les garde micro coupé, et la réactivation du micro les reprend. Les scripts invités sont `tools/session/microphone-default-state.ps1` et `microphone-default-displace.ps1`.
- Sur ce PC, les trois rôles ont été donnés à « Vibeshine Microphone » le 13 novembre 2026 avec `vibeshine-microphone-endpoint.exe --restore-defaults`.

## Limites

- Une application qui a mémorisé un micro précis dans ses propres réglages garde ce choix : seul le périphérique « par défaut » de Windows est concerné.
- Non vérifié : ce que montre l’application utilisée sur le PC quand le micro est coupé puis réactivé. Si un micro « disparaît » encore, noter dans quelle fenêtre (Paramètres Windows > Son > Entrée, ou l’application) pour chercher de ce côté.
