import json,hashlib,shutil,importlib.metadata
from pathlib import Path
ROOT=Path(__file__).resolve().parent
apollo=ROOT.parent/'apollo-microphone';android=ROOT.parent/'moonlight-microphone'
docs=apollo/'docs';evidence=docs/'microphone-evidence';evidence.mkdir(exist_ok=True)
def read(name):return json.loads((ROOT/name).read_text(encoding='utf-8-sig'))
def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()
normal=read('comparison.json');quiet=read('comparison-quiet.json');packets=read('pcm-packet-timing.json');events=read('control-results-api35.json' if (ROOT/'control-results-api35.json').exists() else 'control-results.json')
direct=read('direct-session-result.json') if (ROOT/'direct-session-result.json').exists() else None
assert events[-1].get('passed') and normal['received']['channels']==quiet['received']['channels']==1
for name in ['comparison.json','comparison-quiet.json','pcm-packet-timing.json','speech-mode.json','speech-mode-quiet.json','source.json']:
    shutil.copyfile(ROOT/name,evidence/name)
compact=[]
for event in events:
    state=event.get('state',{}).copy();state.pop('microphoneTokenHash',None)
    compact.append(dict(name=event['name'],utc=event['utc'],state=state,passed=event.get('passed'),history_samples=len(event.get('history',[]))))
(evidence/'session-controls.json').write_text(json.dumps(compact,ensure_ascii=False,indent=2),encoding='utf-8')
versions={name:importlib.metadata.version(name) for name in ['faster-whisper','ctranslate2','numpy','scipy','soundfile','requests','pyarrow']}
(evidence/'python-versions.json').write_text(json.dumps(versions,indent=2),encoding='utf-8')
rejected=[]
for attempt in sorted(ROOT.glob('attempt-*')):
    if not (attempt/'comparison.json').exists():continue
    trial=json.loads((attempt/'comparison.json').read_text(encoding='utf-8'))
    if trial['asr_difference']['rate']>.05:
        mode=json.loads((attempt/'speech-mode.json').read_text(encoding='utf-8')) if (attempt/'speech-mode.json').exists() else {}
        rejected.append(dict(artifact_folder=attempt.name,asr_difference=trial['asr_difference'],speech_timing=mode.get('state',{})))
(evidence/'rejected-trials.json').write_text(json.dumps(rejected,ensure_ascii=False,indent=2),encoding='utf-8')
manifest=json.loads((docs/'microphone-validation.json').read_text(encoding='utf-8-sig'))
manifest['etat']='prototype implemente ; session complete et transfert vocal verifies en laboratoire ; voix via AudioRecord, materiel et signature de production restants'
manifest['verification']['contrats_cpp']['assertions']=3881448
manifest['verification']['session_complete']={
    'statut':'reussie en VM/emulateur', 'scenarios':[e['name'] for e in events],
    'video':'vrai Game, handshake HTTP launch/resume et RTSP natif, trames recues et rendues',
    'capture':'vrai AudioRecord, interrupteur flottant reel, fermeture et recapture observes',
    'reseau':'UDP video/controle/microphone direct ; RTSP TCP seul via relais ADB du laboratoire',
    'limite':'troncature intermittente RTSP sur route virtuelle directe ; cause non resolue, relais uniquement de test',
    'preuves':'microphone-evidence/session-controls.json'}
if direct is not None:
    manifest['verification']['session_rtsp_directe']=direct
    shutil.copyfile(ROOT/'direct-session-result.json',evidence/'direct-session-result.json')
    if (ROOT/'control-results-direct.json').exists():shutil.copyfile(ROOT/'control-results-direct.json',evidence/'session-controls-direct.json')
manifest['verification']['voix_humaine']={
    'statut':'DSP/UDP/pilote et capture Windows verifies ; injection vocale AudioRecord non validee',
    'qualite_transcription_normale_sous5pourcent':normal['asr_difference']['rate']<=.05,
    'qualite_transcription_faible_sous5pourcent':quiet['asr_difference']['rate']<=.05,
    'duree_secondes':normal['source']['duration_seconds'],
    'format_recu':'PCM signe 16 bits, mono, 48000 Hz',
    'model':'Systran/faster-whisper-small', 'model_revision':'536b0662742c02347bc0e980a01041f333bce120',
    'normal':{k:normal[k] for k in ['asr_difference','source_reference_wer','received_reference_wer','aligned_rms_dbfs','voiced_gain_db_median','voice_frames_below_20percent_input']},
    'faible_volume_moins12dB':{k:quiet[k] for k in ['asr_difference','source_reference_wer','received_reference_wer','aligned_rms_dbfs','voiced_gain_db_median','voice_frames_below_20percent_input']},
    'paquets':packets, 'reserve_reseau_ms':80,
    'limites':'WAV connu traite par MicrophonePcm et MicrophoneWire dans Android, avec token reel du Game. Bypass de AudioRecord pour cette mesure vocale. Trois clips FLEURS normalises avant essai ; variante a 25 pourcent du niveau. Ecart ASR ne mesure pas seul la qualite acoustique.',
    'preuve':'microphone-evidence/comparison.json ; comparison-quiet.json'}
manifest['verification']['corrections_session']=[
    'Game marque connecting au lancement de NvConnection afin de permettre le demarrage automatique du microphone',
    'Apollo initialise timeout, endpoints et microphone avant de publier la session au thread de controle',
    'attente des premiers pings interrompue rapidement quand la session est annulee',
    'nouvelle tentative du meme client remplace les anciennes cles ; timer obsolete empeche d expirer la nouvelle tentative',
    'reserve reseau portee de 50 a 80 ms apres observation de pauses de 66 ms ; test chaque echantillon sur rafales de 70 ms pendant une minute',
    'fixture vocale preparee avant horloge temps reel pour eviter JIT/GC ; etats de test identifies par UUID frais et collecte WAV attend la fin reelle']
manifest['non_verifie']=[
    'parole humaine passant par AudioRecord : injectAudio gRPC expire ou produit du bruit sur emulateurs officiels 37.2.13 et 36.4.9',
    'stabilite RTSP sur route directe de ce reseau virtuel sans relais ADB',
    'microphones physiques USB et Bluetooth, changements de route et qualite acoustique',
    'coexistence reelle avec Google Meet',
    'veille/reprise sur materiel physique',
    'installation normale avec paquet de production signe par Microsoft']
if direct and direct['passed']:
    manifest['non_verifie'][1]='cause des anciennes troncatures RTSP du reseau virtuel ; repetition directe reussie apres redemarrage sans gRPC'
manifest['empreintes_sha256']['hote_apollo']=digest(apollo/'build/microphone-windows/sunshine.exe')
manifest['empreintes_sha256']['apk_android']=digest(android/'app/build/outputs/apk/nonRoot/debug/app-nonRoot-debug.apk')
manifest['empreintes_sha256']['apk_instrumentation']=digest(android/'app/build/outputs/apk/androidTest/nonRoot/debug/app-nonRoot-debug-androidTest.apk')
manifest['laboratoire']['session_complete']='voir microphone-evidence ; nettoyage a verifier dans session-cleanup.json'
(docs/'microphone-validation.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
def pct(m):return f"{m['asr_difference']['errors']}/{m['asr_difference']['reference_words']} ({m['asr_difference']['rate']*100:.2f} %)"
direct_note='La repetition supplementaire sans aucun relais RTSP a reussi sur l\'emulateur frais : sept demarrages/reprises, coupures et reconnexions. La cause des anciennes troncatures n\'est pas etablie ; ce succes ne garantit pas tous les etats possibles du reseau virtuel.' if direct and direct['passed'] else 'La repetition RTSP directe reste en echec ou non verifiee ; la condition de relais ci-dessus demeure une limite de la validation.'
report=f'''# Validation de session et de voix — 3 novembre 2026

Les commandes de session fonctionnent dans le laboratoire Android API 35 → Windows 11 Hyper-V. La voix humaine a ete mesuree depuis un fichier Android a travers le traitement de production, le vrai flux UDP de la session Apollo et le peripherique Windows « Apollo Microphone ». **La parole a travers AudioRecord reste non validee** : l'injection microphone de l'emulateur expire ou produit du bruit. Ce resultat ne suffit pas pour annoncer une validation complete du microphone physique.

## Session complete

La suite ouvre le vrai Game, negocie launch/resume et RTSP, exige des images video rendues et utilise le vrai interrupteur du menu flottant. Elle observe AudioRecord en mono 48 kHz PCM16. Sept demarrages/reprises successifs passent, avec changement du token microphone a chaque nouvelle session.

- Demarrage automatique et confirmation de reception du pilote.
- Desactivation : arret/liberation de la capture ; activation : nouvelle capture.
- Interruption du seul UDP microphone pendant cinq secondes : video maintenue, micro reconnecte automatiquement.
- Arret de session et reprise avec de nouveaux identifiants.
- Preference desactivee conservee apres reprise.
- Coupure reseau complete de dix-huit secondes, detection de deconnexion puis nouvelle session fonctionnelle.
- Trois cycles supplementaires de reconnexion.

Le relais de laboratoire concerne **uniquement RTSP TCP** : le chemin direct virtuel tronquait parfois une reponse d'un octet. Les UDP video, controle et microphone circulent directement. Le relais ADB n'est pas une dependance du produit. La cause de la troncature directe reste a resoudre ; les resultats ci-dessus doivent etre lus avec cette condition.

**Essai RTSP direct final :** {direct_note} Voir [resultat](microphone-evidence/direct-session-result.json) et [commandes directes](microphone-evidence/session-controls-direct.json).

Preuves : [commandes de session](microphone-evidence/session-controls.json), [manifest et empreintes](microphone-validation.json).

## Voix humaine et niveau

Trois enregistrements francais du [jeu Google FLEURS](https://huggingface.co/datasets/google/fleurs), contributeurs Google FLEURS, licence CC-BY-4.0 ; lignes 0 a 2 du split fr_fr/test, revision 1c554f2980b8682bdf933757aece76b376565ef4. Les clips ont des niveaux tres differents ; ils sont normalises avant concatenation (gains documentes dans [source.json](microphone-evidence/source.json)). Ce protocole ne pretend pas amplifier sans limite toute source physique faible.

Le meme modele [faster-whisper-small de Systran](https://huggingface.co/Systran/faster-whisper-small), revision 536b0662742c02347bc0e980a01041f333bce120, tourne localement sur CPU int8 : francais, beam 5, temperature 0, sans contexte du segment precedent. Aucun compte ni cle d'API utilise. Ponctuation, casse et accents sont normalises pour le calcul de distance entre mots. Le denominateur est la transcription modele de l'original, qui peut deja contenir des erreurs.

| Mesure | Niveau normal | Source reduite a 25 % (-12,04 dB) |
|---|---:|---:|
| Duree utile | {normal['source']['duration_seconds']:.2f} s | {quiet['source']['duration_seconds']:.2f} s |
| Source RMS | {normal['source']['rms_dbfs']:.2f} dBFS | {quiet['source']['rms_dbfs']:.2f} dBFS |
| Reception alignee RMS | {normal['aligned_rms_dbfs']:.2f} dBFS | {quiet['aligned_rms_dbfs']:.2f} dBFS |
| Gain median sur voix | {normal['voiced_gain_db_median']:+.2f} dB | {quiet['voiced_gain_db_median']:+.2f} dB |
| Crete recue | {normal['received']['peak_dbfs']:.2f} dBFS | {quiet['received']['peak_dbfs']:.2f} dBFS |
| Echantillons satures | {normal['received']['clipping_samples']} | {quiet['received']['clipping_samples']} |
| Ecart entre transcriptions | {pct(normal)} | {pct(quiet)} |
| Erreur modele vs texte FLEURS : original | {normal['source_reference_wer']['rate']*100:.2f} % | {quiet['source_reference_wer']['rate']*100:.2f} % |
| Erreur modele vs texte FLEURS : recu | {normal['received_reference_wer']['rate']*100:.2f} % | {quiet['received_reference_wer']['rate']*100:.2f} % |

La capture Windows est **PCM signe 16 bits, mono, 48 000 Hz** dans les deux cas. Le fichier initial est mono PCM16 a 16 kHz, reechantillonne a 48 kHz pour l'envoi. L'enregistrement Windows dure 52 secondes afin d'inclure les marges avant/apres ; seule la voix alignee est utilisee pour les mesures comparables et la transcription. Le decalage d'alignement inclut la preparation du test : **ce n'est pas une mesure de latence microphone**.

La capture UDP du dernier essai contient {packets['packets']} paquets valides sur {packets['last_sequence']+1}, sans perte de sequence. Intervalle maximal observe : {packets['maximum_gap_ms']:.2f} ms. La reserve reseau est maintenant de 80 ms. Les tests de contrat imposent la conservation de chaque echantillon avec des arrivees groupees apres une pause de 70 ms, ainsi que les derives d'horloge et les longues coupures.

Les premieres fixtures envoyaient des rafales apres des pauses JIT/GC de l'emulateur allant jusqu'a une seconde : leurs transcriptions se degradaient fortement. Les paquets du fichier sont desormais prepares avant le depart de l'horloge. Ce correctif du banc de test ne constitue pas une preuve de performance AudioRecord avec un vrai microphone.

Les repetitions avec pauses longues ont ete conservees comme [essais rejetes](microphone-evidence/rejected-trials.json), sans les compter comme succes. Le seuil des scripts de fidelite est au plus 5 % de distance entre les deux transcriptions, sans saturation. Ce seuil du laboratoire ne constitue pas une promesse de precision universelle. Le dernier passage utilise une instance d'emulateur fraiche, sans injection gRPC, et une compilation anticipee du seul APK d'instrumentation.

- [Comparaison normale et transcriptions completes](microphone-evidence/comparison.json)
- [Comparaison faible niveau et transcriptions completes](microphone-evidence/comparison-quiet.json)
- [Paquets et cadence](microphone-evidence/pcm-packet-timing.json)
- [Audio original](../../microphone-speech/speech-original.wav)
- [Audio recu aligne](../../microphone-speech/speech-received-aligned.wav)
- [Audio faible niveau recu](../../microphone-speech/speech-received-aligned-quiet.wav)

## Corrections et limites restantes

Corrections de production : etat connecting Android initialise ; session Apollo completement initialisee avant publication au thread de controle ; attente du premier ping interruptible ; anciennes cles remplacees lors d'une tentative du meme client, avec protection contre un ancien timer ; reserve de 80 ms pour absorber les pauses observees. Compilation Apollo complete reussie. Contrats C++ : 3 881 448 assertions ; contrats Java precedents : 1 344 412 assertions. Les suites natives et les verifications du pilote restent decrites dans [microphone-fr.md](microphone-fr.md).

Restent a verifier : voix via AudioRecord (injection gRPC de l'emulateur defaillante), route RTSP virtuelle directe sans relais, USB/Bluetooth et changements de peripherique, Meet, veille/reprise physique. Le pilote de laboratoire est signe pour le developpement ; une signature de production reste necessaire pour distribution normale. Aucun pilote Steam n'est utilise. Le laboratoire conserve les protections du PC hote.

Les scripts reproductibles sont dans tools/session/python ; les fichiers audio et caches de modele restent dans le dossier de laboratoire, hors du depot. Etat final d'arret et nettoyage : session-cleanup.json dans le laboratoire.
'''
(docs/'microphone-session-validation-fr.md').write_text(report,encoding='utf-8')
main=docs/'microphone-fr.md';text=main.read_text(encoding='utf-8')
text=text.replace('1 011 048 assertions','3 881 448 assertions').replace('avec 50 ms de réserve','avec 80 ms de réserve')
marker='Le statut reste un prototype validé par composants'
if marker in text:text=text[:text.index(marker)]+'''Le statut reste un prototype. La session vidéo complète Moonlight/Apollo avec négociation launch/resume, les commandes microphone et les reconnexions ont maintenant été vérifiées en VM/émulateur, avec relais RTSP TCP de laboratoire. La comparaison de voix humaine traverse le DSP Android, le réseau et le pilote Windows ; la parole injectée dans AudioRecord reste non validée à cause du comportement de l’émulateur. Les appareils physiques USB/Bluetooth, Meet, la veille et la signature de production restent à vérifier.

Le protocole, les corrections de session, les résultats de transcription et leurs limites sont détaillés dans [microphone-session-validation-fr.md](microphone-session-validation-fr.md).
'''
main.write_text(text,encoding='utf-8')
if direct and direct['passed']:
    text=main.read_text(encoding='utf-8').replace('avec relais RTSP TCP de laboratoire.','en mode direct ainsi qu’avec un relais RTSP TCP de laboratoire.')
    main.write_text(text,encoding='utf-8')
print(json.dumps(dict(report=str(docs/'microphone-session-validation-fr.md'),normal=normal['asr_difference'],quiet=quiet['asr_difference']),ensure_ascii=False))
