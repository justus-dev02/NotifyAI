# Qualität der Analyse

Die funktionalen Tests prüfen, *ob* etwas funktioniert. `NotifyAITests/QualityEvaluationTests.swift`
misst, *wie gut* es funktioniert, auf gelabelten Daten. Jede Messung hat eine Untergrenze
(`QualityLevels`); fällt ein Wert darunter, schlägt der Test fehl und nennt den gemessenen Wert.

| Bereich | Daten | Kennzahl | Gemessen | Untergrenze |
|---|---|---|---|---|
| **Suche, wie die App sie ausliefert** (eigenes Modell), Fragen mit den Wörtern der Notiz | 25 Fragen | Recall@1 | 1,00 | 0,95 |
| | 48 umformulierte Fragen | Recall@1 / Recall@3 / MRR | 0,67 / 0,77 / 0,72 | 0,62 / 0,72 / 0,67 |
| | 5 Fragen in anderer Sprache | Recall@1 | 0,80 | 0,60 |
| | 8 Fragen ohne Antwort | Anteil mit (falschem) Treffer | 0,00 | ≤ 0,125 |
| **Verwandte Notizen, wie die App sie ausliefert** | 9 zusammengehörige Paare | gefunden unter den ersten 3 / Präzision | 0,94 / 0,23 | 0,83 / 0,22 |
| Suche ohne Bedeutungsvektoren, Fragen mit den Wörtern der Notiz | 25 Notizen, 25 Fragen | Recall@1 | 0,96 | 0,90 |
| | 8 Fragen ohne Antwort | Anteil mit (falschem) Treffer | 0,25 | ≤ 0,25 |
| Suche mit Apples Bedeutungsvektoren (nur noch für andere Schriften), Fragen mit den Wörtern der Notiz | 25 Fragen | Recall@1 | 0,96 | 0,90 |
| Suche mit Bedeutungsvektoren, umformulierte Fragen | 48 Fragen | Recall@1 / Recall@3 / MRR | 0,44 / 0,58 / 0,52 | 0,40 / 0,50 / 0,45 |
| | | MRR gegenüber Volltext allein | 0,52 gegenüber 0,25 | + 0,15 |
| | 8 Fragen ohne Antwort | Anteil mit (falschem) Treffer | 0,125 | ≤ 0,25 |
| Suche mit Bedeutungsvektoren, Frage in anderer Sprache als die Notiz | 5 Fragen | Recall@1 | 0,40 (mit Übersetzung 1,00) | 0,40 |
| Verwandte Notizen | 9 zusammengehörige Paare | gefunden unter den ersten 3 / Präzision | 0,56 / 0,24 mit den früheren Handgewichten; **0,178 Präzision** mit dem jetzigen Bootstrap-Modell (siehe unten) | 0,50 / 0,22 |
| Treue der Antworten zu den Quellen | 12 treue, 12 erfundene Antworten (von Hand) | erfundene gefunden / treue fälschlich markiert | 11 von 12 / 0 von 12 | 0,83 / 0,09 |
| Sprechererkennung | Gespräch, 6 Sätze, 2 Systemstimmen (aufgenommen) | Diarization Error Rate | 5,8 % | ≤ 10 % |
| Fragenverständnis (Zeitraum, Person, Art) | 10 Fragen | Genauigkeit | 100 % | 100 % |
| Kapitelgrenzen | 50 Minuten, 4 Themen | mittlere Abweichung | 6,7 s | ≤ 30 s |

## Befunde

### Suche (Oktober 2026)

Prüfkorpus: `NotifyAITests/SearchEvaluationCorpus.json`, 25 Transkripte in Alltagssprache, darunter absichtlich
ähnliche (zwei Bewerbungsgespräche, zwei Vorlesungen, zwei Gespräche mit demselben Kunden), 25 Fragen mit den Wörtern
der Notiz, 48 umformulierte, 5 sprachübergreifende und 8 ohne Antwort. Alle Werte ohne die Query-Erweiterung von Apple
Intelligence, die in Tests fehlt.

| | Wortgleich R@1 | Umformuliert R@1 / R@3 / MRR | Fehltreffer |
|---|---|---|---|
| Vorher: BM25 + `NLEmbedding`, Rangfusion, Treffer nur mit Volltext | 0,68 | 0,21 / 0,35 / 0,29 | 0,50 |
| Vorher, nur Volltext (BM25) | 0,84 | 0,25 / 0,40 / 0,32 | 0,50 |
| **Jetzt, ohne Bedeutungsvektoren** (Abdeckung ab 0,22) | **0,96** | 0,23 / 0,27 / 0,25 | 0,25 |
| **Jetzt, mit Bedeutungsvektoren** (0,7 · Ähnlichkeit + 0,3 · Abdeckung ab 0,32) | **0,96** | **0,44 / 0,58 / 0,52** | **0,125** |

Wie die Entscheidungen zustande kamen, jeweils gemessen:

- **Modell.** Nur mit Vektoren, ohne Volltext, findet `NLContextualEmbedding` umformulierte Fragen als ersten Treffer
  in 50 % der Fälle, `NLEmbedding.sentenceEmbedding` in 15 %. Die alten Vektoren verschlechterten die Suche sogar
  (wortgleich 0,68 statt 0,84 mit Volltext allein); sie fließen nicht mehr ein.
- **Mittel aller Token** statt nur der Inhaltswörter: Inhaltswörter allein helfen wortgleichen Fragen, verlieren aber
  ein Drittel der umformulierten (0,48 → 0,33).
- **Hintergrund abziehen.** Das Mittel fester Alltagssätze abzuziehen trennt Themen; das Mittel der eigenen Notizen
  abzuziehen schadete und wäre bei kleinen Bibliotheken instabil.
- **Fenster von 25 Wörtern.** 70 Wörter: 35 % umformulierte Fragen zuerst gefunden, 25 Wörter: 50 %, einzelne
  Sätze: 48 % bei fünfmal so vielen Vektoren.
- **8 Bit** statt `Float32`: keine Kennzahl ändert sich.
- **Wertfusion statt Rangfusion.** Die Rangfusion (RRF) ließ einen guten Volltext-Rang von einem mittelmäßigen
  Bedeutungsrang überholen und warf weg, *wie* ähnlich ein Abschnitt ist. Die Abdeckung ist im Gegensatz zu BM25
  zwischen Fragen vergleichbar; erst dadurch trägt eine feste Schwelle, und erst die Schwelle macht „nichts gefunden“
  möglich.
- **Gegen Überanpassung:** Gewicht und Schwelle wurden auf einer Hälfte der Fragen gewählt und auf der anderen geprüft.
  Aggressivere Werte (0,8 / 0,28) gewinnen auf der eigenen Hälfte und liefern auf der anderen 75 % Fehltreffer; 0,7 /
  0,32 hält auf beiden (umformuliert MRR 0,57 / 0,48, Fehltreffer 0,00 / 0,25). Mit nur 8 Fragen ohne Antwort ist die
  Fehltrefferquote grob; die Untergrenze lässt eine zusätzliche zu.
- **Geglättete Seltenheit über die ganze Bibliothek.** Mit den Gewichten von BM25 und über die gefilterten Notizen
  gerechnet fand „Samsung: Wie hoch ist das Budget?“ nichts: In den zwei Samsung-Notizen steht „Budget“ überall,
  „hoch“ nirgends, und das fehlende Wort überstimmte alles. Am Korpus kostet die Glättung eine umformulierte Frage,
  die ihre Notiz nicht mehr als erste findet (R@1 0,46 → 0,44); alles andere bleibt gleich.

### Sprachübergreifende Suche (Oktober 2026)

Vorher fand eine englische Frage zu einer deutschen Notiz diese in keinem der 5 Fälle; jede englische Frage landete bei
der einzigen englischen Notiz. Im Vektor überwog die Sprache das Thema. Drei Änderungen, jeweils gemessen:

- **Sprache der Frage erkennen** (`TextAnalysis.language`, nur unter den Sprachen der Notizen, ab 3 Wörtern und 80 %
  Sicherheit). Vorher wurde jede Frage in der Sprache der Einstellungen eingebettet.
- **Alle Sprachen in den Rahmen des Deutschen** (`ContextualSentenceEmbedder.parallelSentences`): dieselben 20
  Alltagssätze in sechs Sprachen; der Unterschied ihrer Mittel ist die Sprache, nicht das Thema. Texte einer anderen
  Sprache werden um diesen Unterschied verschoben, deutsche bleiben Bit für Bit gleich. Sprachübergreifend R@1 0 → 0,40,
  verwandte Notizen 0,44 / 0,20 → 0,56 / 0,24 (die englische Notiz ähnelt den anderen nicht mehr nur, weil sie
  englisch ist); alles andere unverändert.
- **Übersetzung der Frage** in die Sprache der Notizen (`SystemTextTranslator`, Apples Übersetzung auf dem Gerät, nur
  installierte Sprachen). Volltext und Vektoren der Übersetzung zählen für Notizen dieser Sprache, der bessere Wert
  gewinnt. Mit installierten Sprachen: 5 von 5 auf Platz 1. In der CI nicht messbar, daher nicht als Untergrenze.

Verworfen, weil gemessen schlechter:

- **Jeden Text um das Mittel seiner eigenen Sprache zentrieren** (statt in den Rahmen des Deutschen): sprachübergreifend
  ebenso 0,40, aber deutsche umformulierte Fragen MRR 0,52 → 0,44 bei gleicher Schwelle. Ebenso das Herausprojizieren
  der Sprachrichtungen (0,45). Nur die Frage zu verschieben, nicht die Notizen, zog dagegen jede deutsche Frage zur
  englischen Notiz (Fehltreffer 0,75): Bei der Normierung teilen dann beide die Sprachrichtung.
- **Snowball-Stoppwörter** für Deutsch und Englisch: Fehltreffer 0,125 → 0,375, umformuliert MRR 0,52 → 0,47. Die
  Abdeckung ist ein Anteil; Funktionswörter im Nenner dämpfen einen Treffer über ein einzelnes seltenes Wort.
- **Ähnlichkeit relativ zur Verteilung über alle Notizen** (z-Wert) als Kriterium für „nichts gefunden“: unbeantwortbare
  Fragen liegen bei 1,6–2,7, beantwortbare bei 1,4–3,3.

Offen:

- **Fragen ohne Antwort:** Der verbleibende Fehltreffer („Wer gewinnt die Bundestagswahl?“) ist ein reiner
  Bedeutungstreffer (Ähnlichkeit 0,48, kein gemeinsames Wort) und von richtigen Treffern ohne gemeinsames Wort (0,48 bei
  „Welchen Rabatt bieten wir dem Kunden an?“) nicht zu unterscheiden. Ohne Vektoren bleibt das seltene gemeinsame Wort
  („Rezept“ beim Kochen und beim Arzt).
- Die Belegverknüpfung der Zusammenfassung verwendet weiter `NLEmbedding`: Ihre Schwellen sind auf dieses Modell
  abgestimmt, und das neue Modell wäre für jedes Zwei-Segment-Fenster zehnmal langsamer. Umstellen nur mit eigener
  Messung.

### Verwandte Notizen

Neun vorgegebene Paare, die zusammengehören, ohne ihre Schlagwörter zu teilen (Kundengespräch und Nachverhandlung,
Sprint-Planung und Ausfall beim Login, Arzttermin und Rückruf der Praxis …). Gemessen wird, ob jede Notiz die andere
unter ihren ersten drei verwandten Notizen nennt, und welcher Anteil aller genannten Verbindungen vorgegeben ist.
Nicht vorgegebene Verbindungen sind nicht unbedingt falsch; die Präzision ist eine Untergrenze.

| | Gefunden | Präzision | Genannte Verbindungen |
|---|---|---|---|
| Vorher: `NLEmbedding`, Abstand zum Durchschnitt in Standardabweichungen (im neuen Index gemessen) | 0,22 | 0,13 | 32 |
| Jetzt: kontextuelle Vektoren, nach Abzug des Mittels aller Notizen, voll ab 0,4 | **0,44** | **0,20** | 41 |

Niedrigere Schwellen finden mehr Paare (0,3: 0,61), nennen aber zu fast jeder Notiz drei verwandte. Inhalt allein
bleibt ein mittelstarkes Signal („Umzug“ ↔ „Wohnungsbesichtigung“ erkennt das Modell kaum); in echten Notizen kommen
Personen, Organisationen, Labels und die Stichworte der Zusammenfassung hinzu.

**Stand seit 90ca088 (November 2026), mit Apples Vektoren.** Das Modell für verwandte Notizen ist seither ein logistisches Modell, das die
früheren Handgewichte nachbildet („bootstrap“ in `RelevanceModels.json`); ein Training darauf hat nie stattgefunden,
weil der synthetische Trainingskorpus nicht im Repository liegt. Gemessen: 73 genannte Verbindungen (vorher etwa 41),
davon 13 vorgegebene. Das sind 13 von 18 gesuchten Richtungen (0,72 statt 0,56), aber eine Präzision von 0,178 statt
0,24, weil das Modell zu fast jeder Notiz drei nennt. Der Test `RelatedNotesQualityTests.relatedNotes` ist deshalb
als bekanntes Problem markiert (`withKnownIssue`); die Grenze bleibt. Das Training (`scripts/train-relevance.sh`,
ml/README.md) wählt die Schwelle auf Validierungsdaten statt von Hand. Sobald das trainierte Modell die Grenze
erreicht, schlägt die Markierung an und wird entfernt. Präzision und gefundene Paare hängen hier zusammen
(Präzision = gefundene Paare / genannte Verbindungen): Sie sind nur gemeinsam zu beurteilen.

### Treue der Antworten (November 2026)

`AnswerGrounding` prüft jeden Satz der Antwort des Sprachmodells gegen den Text der Quellen: Zahlen müssen dort stehen,
und mindestens ein Drittel der Inhaltswörter des Satzes muss dort vorkommen. Fehlt etwas, zeigt die Antwort den Hinweis,
die Quellen zu prüfen. Gemessen an 12 treuen und 12 erfundenen Antworten, die ich von Hand im Stil des Modells
geschrieben habe: 11 von 12 erfundenen gefunden, 0 von 12 treuen markiert. Die eine verpasste Antwort tauscht einen
Wochentag und einen Empfänger und übernimmt alle übrigen Wörter. Die Prüfung vergleicht Wörter, nicht Bedeutung:
Sie findet erfundene Zahlen, Namen und fremde Behauptungen, aber keinen umgedrehten Sinn. Die Prüfmenge ist klein und
vom selben Autor wie die Prüfung; sie zeigt, dass die Prüfung funktioniert, nicht wie oft das Modell erfindet.

### Eigenes Suchmodell (Dezember 2026)

Die App liefert ein eigenes Embedding-Modell mit (`SearchModel`, 65 MB): multilingual-e5-small, auf lateinische Schrift
verkleinert, mit den Fragen des synthetischen Korpus nachtrainiert, 8 Bit. Ein Reranker war dafür nicht nötig.

| | Wortgleich R@1 | Umformuliert R@1 / R@3 / MRR | Andere Sprache R@1 | Fehltreffer |
|---|---|---|---|---|
| Vorher: Apples `NLContextualEmbedding` | 0,96 | 0,44 / 0,58 / 0,52 | 0,40 | 0,125 |
| e5-small ohne Nachtraining, 8 Bit | 1,00 | 0,48 / 0,50 / 0,49 | 0,20 | 0,00 |
| **e5-small nachtrainiert, 8 Bit** | **1,00** | **0,67 / 0,77 / 0,72** | **0,80** | **0,00** |
| e5-small nachtrainiert, 4 Bit (33 MB) | 1,00 | 0,69 / 0,77 / 0,73 | 1,00 | 0,125 |

- **Auswahl:** auf den synthetischen Validierungsprojekten (F1 0,633 / 0,751 / 0,743 für die drei Fassungen). 4 Bit ist
  dort fast gleich gut und halb so groß; die Alternative, falls die App kleiner werden muss.
- **Gewichte der Suche:** gelernt mit `scripts/train-relevance.sh`, nur für dieses Modell. Die übrigen Familien behalten
  ihre Bootstrap-Gewichte: Gelernte Gewichte senkten umformulierte Fragen mit Apples Vektoren auf R@1 0,19.
- **Verwandte Notizen:** Hier gelten die Gewichte der Familie „contextual“ weiter. Gelernte Gewichte (Validierungs-F1
  0,89 statt 0,64) stützen sich auf Labels und Namen und nannten am Prüfkorpus, dessen Notizen keine haben, keine
  einzige Verbindung; auch Training mit weggelassenen Labels und Namen fand nur 2 von 18. Mit den bisherigen Gewichten
  findet das neue Modell 17 von 18 bei 75 genannten (vorher 13 bei 73).
- **Grenzen:** Der Prüfkorpus ist klein (eine umformulierte Frage sind 2 Prozentpunkte, eine sprachübergreifende 20).
  Auf einem iPhone ist die Geschwindigkeit nicht gemessen; auf dem Mac dauert ein Fenster etwa 15 ms.

### Kontextgröße der Zusammenfassung (Dezember 2026)

Apples Modell hat je nach Gerät und System 4096 oder 8192 Token Kontext. Das Textbudget folgt ihm (1800 oder 5376 Token,
`LanguageModelEngine.inputTokenBudget`). Gemessen auf einem Mac mit 8192 Token, Texte aus dem synthetischen Korpus:

| | 1800 | 5376 |
|---|---|---|
| 12 Kapitel zusammenführen, 6 Läufe: Kapitel, die vorkommen | 29 von 72 | **61 von 72** |
| Richtige Zahlen darin / Anfragen je Lauf | 55 / 3 | **98 / 1** |
| Kapitel aus 3000 Token Text, 3 Texte: richtige Zahlen | 22 | **25** |
| Zusammenfassung direkt aus 3000 Token Text, 3 Texte: richtige Zahlen | **33** | 16 |

Kapitel und Notizen nutzen deshalb das ganze Budget. Langer Rohtext einer einzelnen Notiz wird weiter zuerst in
Abschnitten von 1800 Token verdichtet (`excerptTokenBudget`). Die Stichprobe ist klein und die Texte sind
zusammengesetzt; die Kapitelnotizen der ersten Zeile stammen aus Sätzen des Korpus, nicht vom Modell.

## Messdaten

- Die Sprechererkennung verwendet echte, synthetisierte Sprache mit bekannter Zeitleiste, gesprochen von
  den deutschen Systemstimmen Anna (compact) und Eddy und einmal als Dateien aufgenommen
  (`NotifyAITests/Fixtures/Conversation`, mit `say`). Früher erzeugte der Test die Sprache bei jedem
  Lauf neu; dieselben Stimmen klingen aber auf einer anderen macOS-Version anders, und GitHubs Runner
  fand drei statt zwei Sprecher. Mit den Dateien ist die Eingabe überall gleich.
- Die Fehlerrate zählt gesprochene Zeit, die dem falschen oder keinem Sprecher zugeordnet wird,
  bei bester Zuordnung der erkannten zu den wahren Sprechern.

Verbessert sich ein Wert dauerhaft, wird die Untergrenze angehoben. Sie zu senken braucht eine
Begründung im Commit.
