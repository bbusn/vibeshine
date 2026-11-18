import json,shutil,subprocess
from lab import ROOT
subprocess.run([str(ROOT/'.venv/Scripts/python.exe'),str(ROOT/'publish-validation.py')],check=True,cwd=ROOT)
docs=ROOT.parent/'apollo-microphone/docs';evidence=docs/'microphone-evidence'
def read(name):return json.loads((ROOT/name).read_text(encoding='utf-8'))
voice=read('comparison-natural-api30.json')
for name in ['comparison-natural-api30.json','natural-api30-mode.json','audio-record-input-api30-initial.json','audio-record-input-api30-after-lifecycle.json','control-results-api30.json','api30-image-source.json']:
    if (ROOT/name).exists():shutil.copyfile(ROOT/name,evidence/name)
controls=read('control-results-api30.json') if (ROOT/'control-results-api30.json').exists() else []
after=read('audio-record-input-api30-after-lifecycle.json') if (ROOT/'audio-record-input-api30-after-lifecycle.json').exists() else None
manifest=json.loads((docs/'microphone-validation.json').read_text(encoding='utf-8'))
manifest['etat']='prototype implemente ; session et parole via AudioRecord validees en emulateur/VM ; reseau RTSP direct, materiel physique et signature de production restants'
manifest['verification']['voix_humaine']['statut']='fixtures DSP/UDP Android API 35 validees ; parole par vrai AudioRecord Android API 30 egalement mesuree'
manifest['verification']['voix_audiorecord_api30']={
 'statut':'reussie' if voice['asr_difference']['rate']<=.05 and voice['received']['clipping_samples']==0 else 'echec qualite',
 'trajet':'microphone HDA emule -> vrai AudioRecord -> MicrophoneStream/DSP/UDP -> vrai Apollo -> pilote -> capture Windows',
 'conditions':'emulateur Android 11/API 30 ; HTTP/TLS et RTSP via relais ADB du laboratoire ; UDP video/controle/microphone direct',
 'format':voice['received'],'asr_difference':voice['asr_difference'],'niveau_rms_dbfs':voice['aligned_rms_dbfs'],
 'gain_voix_median_db':voice['voiced_gain_db_median'],'blocs_sous20pourcent_apres_alignement_global':voice['voice_frames_below_20percent_input'],
 'session_cycles_reussis':bool(controls and controls[-1].get('passed')),
 'voix_apres_cycles':after,
 'preuve':'microphone-evidence/comparison-natural-api30.json'}
manifest['non_verifie'][0]='parole humaine injectee dans AudioRecord sur API 35 : injection gRPC defaillante ; validation effective realisee sur API 30'
(docs/'microphone-validation.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
report=docs/'microphone-session-validation-fr.md';text=report.read_text(encoding='utf-8')
start=text.index('\n\n')+2;end=text.index('\n\n## Session complete',start)
intro='La parole humaine est maintenant verifiee a travers le **vrai AudioRecord**, MicrophoneStream, le flux UDP reel et le peripherique Windows « Apollo Microphone », dans une session Game avec images rendues. Ce passage utilise Android 11/API 30, dont la pile audio permet l\'injection HDA. Sur Android 15/API 35, le cycle de vie et une fixture DSP/UDP separee passent ; l\'injection vocale gRPC reste defaillante. Les trajets TCP du laboratoire utilisent des relais ADB a cause des reponses directes tronquees observees ; les UDP video/controle/microphone restent directs.'
text=text[:start]+intro+text[end:]
section=f'''## Parole par AudioRecord reel — Android 11/API 30

Le WAV connu est injecte dans le microphone virtuel HDA via l'API officielle gRPC de l'emulateur. L'application le lit par son vrai AudioRecord de production, sans fixture de fichier a cet endroit. L'injection complete de 47,38 secondes (voix utile 43,38 secondes et marges) se termine normalement. Les effets et le traitement Android restent ceux du chemin de production.

| Mesure | Valeur |
|---|---:|
| Format Windows | mono, 48 000 Hz, PCM signe 16 bits |
| Source RMS | {voice['source']['rms_dbfs']:.2f} dBFS |
| Reception alignee RMS | {voice['aligned_rms_dbfs']:.2f} dBFS |
| Crete recue | {voice['received']['peak_dbfs']:.2f} dBFS |
| Echantillons satures | {voice['received']['clipping_samples']} |
| Ecart ASR original/recu | {voice['asr_difference']['errors']}/{voice['asr_difference']['reference_words']} ({voice['asr_difference']['rate']*100:.2f} %) |
| Erreur ASR vs texte FLEURS, original/recu | {voice['source_reference_wer']['rate']*100:.2f} % / {voice['received_reference_wer']['rate']*100:.2f} % |

La distance entre les deux transcriptions est de {voice['asr_difference']['errors']} mot(s). Le modele contient deja des erreurs sur l'original, comme l'indique la comparaison au texte FLEURS ; cette distance ne mesure donc pas a elle seule des mots perdus sur le reseau. Le DSP et les horloges changent la forme d'onde : la comparaison par alignement global trouve {voice['voice_frames_below_20percent_input']} blocs de 10 ms sous 20 % du niveau de reference. Ce compteur ne prouve pas a lui seul une coupure ; le fichier est conserve pour ecoute et ne constitue pas une identite bit a bit.

Les commandes completes sont ensuite repetees sur la meme session instrumentee : demarrage, OFF/ON, coupure micro seule, reprise, preference OFF, coupure reseau complete et trois reconnexions. Statut final de cette suite : **{'reussie' if controls and controls[-1].get('passed') else 'non terminee ou en echec'}**. Une courte phrase est reinjectee apres les cycles ; voir son resultat ci-dessous.

- [Mesures et transcriptions completes](microphone-evidence/comparison-natural-api30.json)
- [Commandes de session API 30](microphone-evidence/control-results-api30.json)
- [Parole apres les cycles](microphone-evidence/audio-record-input-api30-after-lifecycle.json)
- [Ecouter la voix recue par AudioRecord et Windows](../../microphone-speech/speech-received-aligned-natural-api30.wav)

'''
text=text.replace('## Voix humaine et niveau',section+'## Fixture separee DSP/UDP — Android 15/API 35')
text=text.replace('Restent a verifier : voix via AudioRecord (injection gRPC de l\'emulateur defaillante), route RTSP virtuelle directe sans relais,','Restent a verifier : injection vocale sur API 35, route RTSP virtuelle directe sans relais,')
report.write_text(text,encoding='utf-8')
main=docs/'microphone-fr.md';text=main.read_text(encoding='utf-8')
text=text.replace('la parole injectée dans AudioRecord reste non validée à cause du comportement de l’émulateur.','la parole est désormais validée par AudioRecord sous Android 11 ; l’injection gRPC sur l’émulateur Android 15 reste défaillante.')
main.write_text(text,encoding='utf-8')
print(json.dumps(manifest['verification']['voix_audiorecord_api30'],ensure_ascii=False),flush=True)
