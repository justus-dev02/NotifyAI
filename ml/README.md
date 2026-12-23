# Training und Auswertung auf diesem Mac

Alles hier läuft lokal, nichts in der Cloud. Die Skripte brauchen kein GPU-Cluster: Das Modell
der Suche (e5-small) ist klein, die Relevanzmodelle sind logistische Regressionen, die Sprecher-
auswertung ruft FluidAudio auf.

## Was gelernt ist und was nicht

| Teil | Stand |
|---|---|
| Suchmodell (e5-small, feinjustiert, Core ML) | `train_embedder.py` → `convert_coreml.py` → `install_model.sh … --bundle`. Daten: synthetischer Korpus. **Ausgeliefert** (int8, Lauf 20261222T143536). |
| Relevanzmodelle (`RelevanceModels.json`) | Gelernt ist die Suche mit dem eigenen Modell; alles andere ist der **Bootstrap** (die früheren Handregeln als logistisches Modell, siehe docs/Quality.md). Gelernt wird mit `scripts/train-relevance.sh`; installiert wird nur nach Vergleich mit den Qualitätsgrenzen. |
| Sprecher (FluidAudio: pyannote, WeSpeaker) | Fertiges Modell. Nur die Konfiguration ist gemessen (`evaluate_diarization.py`). |
| Spracherkennung (Whisper, Parakeet, Apple Speech) | Fertige Modelle, nicht trainiert. |
| Verlauf-Titel (LoRA-Adapter für Qwen3 4B) | `build_title_dataset.py` → `train_title_adapter.py` → `evaluate_title_adapter.py --install`. Daten: synthetischer Korpus, Lehrermodell Qwen3 8B. |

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

## Verlauf-Titel: der Adapter

Der „Verlauf“ einer Zusammenfassung besteht aus Teilen mit je einem Titel. Ein LoRA-Adapter
bringt dem geladenen Modell Qwen3 4B bei, diese Titel genauer zu schreiben: zwei bis fünf
Wörter, mit den Namen und Zahlen des Teils, ohne „Besprechung“ oder „Update“.

**Warum nicht für Apples Modell?** Eigene Adapter für Apples On-Device-Modell (`.fmadapter`) sind
seit iOS/macOS 26.4 veraltet und mit 27.0 entfernt; Apples Trainings-Toolkit 26.0.0 ist das
letzte. Die geladenen Modelle laufen mit MLX, und MLX Swift lädt LoRA-Adapter selbst. Der
Adapter gehört deshalb zu Qwen3 4B (dem empfohlenen Modell) und wirkt nur, wenn es gewählt ist.

1. **Daten:** `ml/run-light.sh -- .venv/bin/python build_title_dataset.py` schneidet jede Notiz des
   synthetischen Korpus zweimal anders in 2–6 Teile. Qwen3 8B (Lehrer) liest die vollständigen
   Sätze und schreibt je Teil eine Zusammenfassung und den Titel. Der Schüler sieht später nur,
   was die App schickt: Zusammenfassung und Zitat. Antworten des Lehrers, die die Regeln der App
   nicht erfüllen, generisch sind oder kein Wort ihres Teils enthalten, fallen weg.
2. **Training:** `ml/run-light.sh -- .venv/bin/python train_title_adapter.py` (mlx-lm, QLoRA auf
   den 4-Bit-Gewichten, Rang 8, Aufmerksamkeit der letzten 16 Schichten, nur die Antwort wird
   gelernt). Der Mac braucht etwa 8 GB freien Arbeitsspeicher.
3. **Messen und einbauen:** `ml/run-light.sh -- .venv/bin/python evaluate_title_adapter.py --install`
   vergleicht Basismodell und Adapter auf `SearchEvaluationCorpus.json` (daraus wird nichts
   gelernt): verwendbare Antworten, generische Titel, Titel mit einem Wort des Teils, Wortzahl,
   und ein blinder Paarvergleich durch den Lehrer. Eingebaut (in
   `Packages/NotifyAIKit/Sources/NotifyAILanguageModels/Adapters`) wird nur ein Adapter, der
   besser ist. `artifacts/title-evaluation.json` enthält jede Antwort zum Nachlesen.

Das Format der Anfrage steht in `NotifyAITests/OutlineTitlePrompt.json`. `outline_titles.py`
prüft sich beim Import dagegen, `OutlineTitleAdapterTests` prüft die App. Ändert sich das Format,
schlagen beide fehl, bis ein neuer Adapter trainiert ist.

In der App (`FoundationModelSummarizer+OutlineTitles.swift`) bekommt die fertige Zusammenfassung
die Titel des Adapters, wenn jede Antwort verwendbar ist; sonst bleiben ihre eigenen. Der Adapter
teilt die Gewichte des geladenen Modells (`AdaptedModelLoader`) und kostet nur seine eigenen MB.

**Stand (2026-12-03): kein Adapter eingebaut.** 233 Trainings-, 60 Validierungsbeispiele (21 % der
Lehrerantworten verworfen). Nach einer Epoche ist der Validierungsverlust am kleinsten (2,69 →
0,56); drei Epochen lernen die Beispiele auswendig (0,65). Auf 24 Testnotizen:

| | verwendbar | generisch | mit Wort des Teils | Wörter | vom Lehrer bevorzugt |
|---|---|---|---|---|---|
| Qwen3 4B | 91,7 % | 0 % | 100 % | 2,9 | 13 |
| mit Adapter | 100 % | 0 % | 98 % | 2,8 | 11 |

Der Adapter antwortet immer im Format, ist aber nicht besser: Qwen3 4B schreibt die Titel ohne ihn
schon fast so gut wie sein Lehrer, und der Adapter erfindet gelegentlich („Rückgabemenge 900 Euro“
statt „Rückzahlung“). Die Regel für `--install` hat entschieden; die Läufe liegen in `ml/runs`.
Ein besserer Lehrer (oder echte, geprüfte Titel) wäre der nächste Schritt. Bis dahin behält die App
die Titel der Zusammenfassung; der Weg in die App ist mit einem Probe-Adapter geprüft.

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
- Der Titel-Adapter lernt vom Lehrer Qwen3 8B: Er kann ihm nahekommen, ihn aber nicht übertreffen.
  Die Testteile haben die Zusammenfassungen des Lehrers, nicht die der App.
- Training einer eigenen Spracherkennung oder eines eigenen Sprechermodells ist hier nicht
  begründet: Die Messung zeigt, dass der Fehler bei fehlender Sprache liegt, nicht bei den
  Stimmabdrücken (docs/Architecture.md, „Sprecher“).
