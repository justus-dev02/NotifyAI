# Training und Auswertung auf diesem Mac

Alles hier läuft lokal, nichts in der Cloud. Die Skripte brauchen kein GPU-Cluster: Das Modell
der Suche (e5-small) ist klein, die Relevanzmodelle sind logistische Regressionen, die Sprecher-
auswertung ruft FluidAudio auf.

## Was gelernt ist und was nicht

| Teil | Stand |
|---|---|
| Suchmodell (e5-small, feinjustiert, Core ML) | `train_embedder.py` → `convert_coreml.py` → `install_model.sh`. Daten: synthetischer Korpus. |
| Relevanzmodelle (`RelevanceModels.json`) | Ausgeliefert ist der **Bootstrap** (die früheren Handregeln als logistisches Modell). Gelernt wird mit `scripts/train-relevance.sh`; installiert wird nur nach Vergleich mit den Qualitätsgrenzen. |
| Sprecher (FluidAudio: pyannote, WeSpeaker) | Fertiges Modell. Nur die Konfiguration ist gemessen (`evaluate_diarization.py`). |
| Spracherkennung (Whisper, Parakeet, Apple Speech) | Fertige Modelle, nicht trainiert. |

## Die Pipeline

1. **Daten erzeugen** (Apples On-Device-Sprachmodell, `FoundationModels`):
   `cd ml/datagen && ../run-light.sh -- swift run -c release synthetic-corpus`
   schreibt `NotifyAITests/SyntheticTrainingCorpus.json`. Jeder Schritt ist in
   `build/ml/datagen-cache` zwischengespeichert, ein abgebrochener Lauf setzt fort.
2. **Daten festschreiben:** `python3 ml/tracking.py manifest` schreibt `ml/data-manifest.json`
   (SHA-256 jeder Datei); `python3 ml/tracking.py verify` prüft sie. Jedes Training prüft zuerst.
3. **Relevanzmodelle lernen:** `scripts/train-relevance.sh` (ohne `--install` ändert sich nichts).
   Angepasst wird auf den Trainings-Projekten, Regularisierung und Schwelle auf den
   Validierungs-Projekten; gemessen wird auf `SearchEvaluationCorpus.json`, aus dem nichts gelernt wird.
4. **Suchmodell feinjustieren:** `python3 ml/train_embedder.py`, dann `convert_coreml.py` (Core ML),
   `evaluate_embedder.py` zum Vergleich, `install_model.sh`.
5. **Sprecher messen:** `python3 ml/evaluate_diarization.py --cli … --sweep name=a,b,c`.

## Läufe nachvollziehen

Jeder Lauf schreibt `ml/runs/<Zeit>-<Name>.json`: Git-Stand (und ob es uncommittete Änderungen gab),
Parameter, Hashes der Daten, Versionen, Dauer, Metriken. `python3 ml/tracking.py list` zeigt sie.
Die Läufe liegen im Repository; die Geschichte einer Zahl ist die Geschichte des Repositorys.

## Den Mac schonen

`ml/run-light.sh [--max-load N] [--threads N] -- Befehl …` wartet, bis die Last unter `N` liegt
(Standard: halbe Kernzahl), läuft mit niedrigster Priorität (`taskpolicy -b`, `nice 19`), begrenzt
Threads (3) und den GPU-Speicher von PyTorch (40 %) und pausiert den Befehl, solange die Last
über `2·N` steigt. Alle Trainings- und Messläufe werden so gestartet.

## Grenzen

- Die Korpora sind klein oder synthetisch. Eine Zahl auf ihnen sagt, ob etwas gegenüber dem Vorher
  besser ist, nicht, wie gut es bei echten Nutzern ist.
- Apples Sprachmodell erzeugt die Daten: Es schreibt Deutsch, wie ein Sprachmodell es schreibt.
- Training einer eigenen Spracherkennung oder eines eigenen Sprechermodells ist hier nicht
  begründet: Die Messung zeigt, dass der Fehler bei fehlender Sprache liegt, nicht bei den
  Stimmabdrücken (docs/Architecture.md, „Sprecher“).
