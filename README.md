# NotifyAI

Gespräche aufnehmen, als Transkript nachlesen und auf dem Gerät zusammenfassen – für iPhone, iPad und Mac.
Aufnahmen, Transkripte und Zusammenfassungen verlassen das Gerät nicht.

## Funktionen

- **Aufnahme** mit Live-Transkript, Pause und Markierung wichtiger Stellen („Wichtig“ / ⇧⌘M).
  Im Transkript werden markierte Stellen 5 Sekunden davor und danach hervorgehoben.
- **Live-Transkript wie in Sprachmemos:** Wörter erscheinen, während sie gesprochen werden, und blenden weich ein;
  Sätze fließen zu Absätzen zusammen, ein neuer beginnt nach einer Sprechpause. Apple Speech meldet dafür vorläufige
  Ergebnisse im schnellen Modus (`volatileResults` + `fastResults`). Whisper und Parakeet schreiben in Abschnitten von
  6–25 s; bis ein Abschnitt fertig ist, zeigt Apple Speech als Vorschau, was gerade gesagt wird, und der Text der
  gewählten Erkennung ersetzt die Vorschau Wort für Wort (nach Zeit, nie doppelt). Die Vorschau wird nie Teil des
  Transkripts und läuft nur, wenn das Sprachpaket schon installiert ist.
- **Eigene Notizen während der Aufnahme:** Eine Eingabezeile unter dem Live-Transkript (Aufnahme-Ansicht, Menüleiste,
  unter macOS auch im Fenster „Im Vordergrund“, das über allen anderen Fenstern bleibt; ⇧⌘N springt hinein). Jede
  Notiz bekommt den Zeitpunkt, an dem du zu tippen beginnst, und erscheint mit ↩ an ihrer Stelle im Live-Transkript;
  dort lässt sie sich bearbeiten oder löschen. Auf dem iPhone weichen Zeitanzeige, Pegel und Steuerung beim Schreiben
  zur Seite; „Wichtig“ bleibt über der Tastatur erreichbar. Notizen werden beim Tippen gesichert, fließen in die
  Zusammenfassung ein (Überblick, Verlauf, eigene Überschriften), stehen in der Notiz als eigener Abschnitt „Eigene
  Notizen“ (ein Tipp auf die Zeit spielt ab dieser Stelle ab), sind durchsuchbar und Teil jedes Exports (mit Zeit).
- **Notizen nachträglich ergänzen:** Im Abschnitt „Eigene Notizen“ einer fertigen Notiz steht dieselbe Eingabezeile.
  Später ergänzte Notizen erscheinen auf einer farbig umrandeten Karte mit Datum („Nachträglich · 5. Dez. 2026,
  14:30“), getrennt von den Notizen aus der Aufnahme, und lassen sich bearbeiten oder löschen. „In die
  Zusammenfassung übernehmen“ fasst neu zusammen; das Sprachmodell erfährt, dass sie nicht im Gespräch gesagt
  wurden. Im Export stehen sie als „Nachträglich (Datum): …“.
- **Drei Spracherkennungen:** Apple Speech (`SpeechAnalyzer`, ohne Download), Whisper (WhisperKit) oder Parakeet TDT 0.6B
  (FluidAudio, 25 europäische Sprachen, um ein Vielfaches schneller als Whisper). Modelle werden einmalig geladen und laufen
  danach ohne Internet auf der Neural Engine.
- **Sprecher erkennen und benennen:** Neuronale Sprechertrennung (pyannote-Segmentierung, WeSpeaker-Stimmabdrücke,
  PLDA/VBx) ordnet jedes Wort einer Stimme zu. Sprecher lassen sich im Transkript benennen („Sprecher 2“ → „Anna“,
  „Das bin ich“), einzelne Abschnitte umhängen; mit „Stimme merken“ erkennt NotifyAI die Person in künftigen Aufnahmen
  wieder. Bei „Mikrofon + Systemton“ bleibt das Mikrofon „Ich“, die anderen werden nach Stimme getrennt. Ohne das
  Sprechermodell (20 MB) trennt eine einfache Erkennung deutlich unterschiedliche Stimmen.
- **Zusammenfassung** mit Apple Intelligence (Foundation Models): Überblick und Verlauf – die Teile des Gesprächs
  in ihrer Reihenfolge, je mit Titel, einem Satz und Sprung zur Stelle im Transkript.
  Ohne Apple Intelligence entsteht eine klar gekennzeichnete einfache Zusammenfassung.
- **Eigene Sprachmodelle:** Statt Apple Intelligence wahlweise ein Modell von Hugging Face (Einstellungen ›
  Zusammenfassung › Sprachmodell): Qwen3 1.7B / 4B / 8B, Llama 3.2 3B, Gemma 4 E2B / E4B, Ternary Bonsai 2 4B / 9B.
  Jedes ist auf einen Commit festgelegt, mit Größe, Speicherbedarf und Lizenz; das iPhone zeigt nur, was neben der App
  in den Arbeitsspeicher passt. Die Modelle laufen mit MLX auf dem Gerät (iOS / macOS 27), nach dem Download offline,
  für Zusammenfassungen, Vorlagen und „Notizen fragen“. Für Qwen3 4B kann ein LoRA-Adapter
  (trainiert in `ml/`) die Titel des Verlaufs schreiben; der bisher trainierte war nicht besser als das Modell
  selbst und ist deshalb nicht eingebaut.
- **Eigene Vorlagen:** Anweisungen in eigenen Worten („Achte auf Einwände und Budget“) und eigene Überschriften
  („Risiken“, „Nächste Termine“), die Apple Intelligence über ein dynamisches Ausgabeschema füllt. Wählbar vor der
  Aufnahme oder später („Mit Vorlage neu zusammenfassen“).
- **Belegte Zusammenfassungen:** Jeder Teil des Verlaufs springt per Tipp zur Stelle im Transkript; was der Text
  nicht stützt, wird verworfen.
  Aufnahmen ohne eigenen Titel heißen nach ihren Stichworten plus Datum („Budget, Website-Relaunch – 29. Sept. 2026“).
- **Lange Aufnahmen (2–4 h):** Kapitel von etwa 10 Minuten, geschnitten an Themenwechseln, jeweils einzeln
  zusammengefasst und zwischengespeichert (fortsetzbar nach Abbruch), mit Kapitel-Navigation. Fertige Kapitel werden
  optional schon während der Aufnahme verdichtet. Auf iPhone/iPad läuft die Verarbeitung per `BGContinuedProcessingTask`
  im Hintergrund weiter, Unerledigtes nachts beim Laden (`BGProcessingTask`). Bei Hitze pausiert die Arbeit.
- **macOS:** wahlweise nur im Dock, im Dock und in der Menüleiste oder nur in der Menüleiste.
- **Notizen fragen (⌘K):** Fragen in natürlicher Sprache über alle Notizen („Was hat Anna letzte Woche zum Budget gesagt?“).
  Die Suche versteht auch andere Worte als die der Notiz („Wie viel Geld haben wir für die Werbung?“ findet „Das
  Budget der Herbstkampagne …“): ein Sprachmodell von Apple auf dem Gerät, einmalig über die Einstellungen geladen.
  Passt nichts, sagt die App das, statt aus unpassenden Stellen zu antworten.
  Zeiträume, Personen und Arten werden als Filter erkannt; Antworten nennen ihre Quellen.
- **Verwandte Notizen:** gleiche Labels, gleiche Personen, Orte, Organisationen, seltene gemeinsame Themen, ähnlicher Inhalt – mit Begründung.
- **Wiedergabe** mit Timeline inkl. Markern, Mitlesen im Transkript, Sprung per Tipp.
- **Transkript korrigieren:** Text direkt im Transkript bearbeiten (Wortzeiten bleiben erhalten, wo die Wörter gleich
  sind), Abschnitte entfernen, Füllwörter („äh“, „ähm“) je Sprache entfernen – auf Wunsch automatisch für neue
  Transkripte. Ein eigenes Vokabular (Namen, Produkte, Fachbegriffe) geht als Prompt an Whisper und als Kontext an
  Apple Speech; bei Parakeet werden fast gleiche Wörter danach korrigiert.
- **Import** von Audiodateien, PDFs und Fotos (Texterkennung mit Vision).
- **Aufnahme im Hintergrund (iOS)** mit Live Activity auf dem Sperrbildschirm und in der Dynamic Island (Pause / Beenden).
- **Online-Meetings mitschneiden (macOS):** Systemton von Zoom, Teams, Discord, Browsern & Co. über Core Audio Process Taps –
  wahlweise *Mikrofon + Systemton* oder *nur Systemton*, für alle Apps oder eine bestimmte App (inkl. Helper-Prozesse).
  Mikrofon und Systemton werden getrennt gepegelt: Das Transkript beschriftet dich als „Ich“ und die anderen als „Andere“.
  Ohne Kopfhörer entfernt eine Echo-Unterdrückung die Lautsprecher aus dem Mikrofon (adaptiver Filter mit dem Systemton
  als Referenz), damit nichts doppelt im Transkript steht.
- **macOS-Menüleiste:** Aufnahmen starten, pausieren, markieren und beenden, ohne das Hauptfenster zu öffnen.
- **Export** als Markdown, PDF, Word (.docx) und Untertitel (SRT, WebVTT), optional anonymisiert (E-Mail,
  Telefonnummern, IBAN). Alle Formate entstehen aus demselben Dokumentmodell und haben denselben Inhalt.
- **Integrationen:** Notizen in einen Obsidian-Ordner sichern (Markdown mit Eigenschaften; erneutes Sichern
  aktualisiert dieselbe Datei), als Notion-Seite anlegen oder als signiertes JSON an einen Webhook senden (Zapier, Make,
  n8n) – manuell über „Teilen“ oder automatisch, sobald eine Notiz fertig ist. Alles ist aus, bis es eingerichtet ist;
  Zugangsschlüssel liegen im Schlüsselbund.
- **Sprachen der Oberfläche:** Deutsch (Quellsprache) und Englisch (String Catalogs).
- **Diagnosebericht** zum Teilen mit dem Support: Versionen, Einstellungen, Speicher, Protokoll der Sitzung und
  MetricKit-Berichte, ohne Inhalte der Notizen. Nichts wird automatisch hochgeladen.
- Optionale App-Sperre (Face ID / Touch ID / Code) als Sichtschutz in der App, Ausschluss aus Geräte-Backups. Die
  Dateien schützt die Verschlüsselung des Systems (iOS: bis zum ersten Entsperren nach dem Neustart, macOS: FileVault),
  nicht die App-Sperre: Aufnahme und Verarbeitung laufen auch bei gesperrtem Bildschirm weiter.
- **Updates in der App (macOS):** Einstellungen → Updates oder NotifyAI → „Nach Updates suchen …“. Wahlweise automatisch
  suchen (täglich / wöchentlich / monatlich) und automatisch laden und beim Beenden installieren – nie während einer Aufnahme.

## Voraussetzungen

- Xcode 27, Swift 6 (Strict Concurrency)
- iOS / iPadOS 26 oder macOS 26
- Zusammenfassung mit Apple Intelligence: ein Gerät mit aktivierter Apple Intelligence
- Geladene Sprachmodelle: iOS / macOS 27 auf echter Hardware (MLX läuft nicht im Simulator), je nach Modell 6–16 GB
  Arbeitsspeicher

## Updates und Releases (macOS)

Die Mac-App wird außerhalb des App Stores über GitHub Releases verteilt und aktualisiert sich mit
[Sparkle](https://sparkle-project.org) selbst:

```
App ──(täglich, wenige KB)──▶ appcast.xml (dieses Repo, Branch main)
                               │ neueste Version, Build-Nummer, Release-Notes, EdDSA-Signatur
                               ▼ nur wenn neuer:
                              NotifyAI-x.y.z.zip (Anhang am GitHub-Release, neben dem DMG für die Website)
```

- Die App lädt nur dann ein Archiv herunter, wenn `appcast.xml` eine höhere Build-Nummer nennt. Nutzer müssen
  nicht selbst auf GitHub nach neuen Versionen suchen.
- Jedes Archiv ist mit einem privaten EdDSA-Schlüssel signiert; die App prüft es gegen `SUPublicEDKey`
  (`NotifyAI-macOS-Info.plist`) vor dem Entpacken. Manipulierte Downloads werden verworfen.
- Die App ist sandboxed: Sparkle installiert über seinen Installer-Dienst (`SUEnableInstallerLauncherService`,
  Mach-Lookup-Ausnahmen in `NotifyAI-macOS.entitlements`). Notizen und Einstellungen bleiben erhalten.
- Hintergrund-Prüfungen werden während einer Aufnahme übersprungen (`AppUpdater`).
- Builds ohne `SUPublicEDKey` (z. B. selbst aus dem Quellcode gebaut) starten Sparkle nicht und zeigen das in den Einstellungen.

### Einmalig: Signaturschlüssel erzeugen

```bash
# nach dem ersten Build liegen die Sparkle-Werkzeuge in den SourcePackages, z. B.:
build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
```

`generate_keys` legt den privaten Schlüssel im Schlüsselbund an und gibt den öffentlichen aus. Diesen in
`NotifyAI-macOS-Info.plist` bei `SUPublicEDKey` eintragen und committen. Den privaten Schlüssel sichern
(`generate_keys -x datei`) – geht er verloren, können bestehende Installationen keine Updates mehr annehmen.

### Release veröffentlichen

Ausführlich, inklusive App Store für iOS: [docs/Publishing.md](docs/Publishing.md).

1. `release-notes/<version>.md` schreiben (siehe `release-notes/README.md`) und alles committen.
2. `scripts/release.sh 1.0.0` – baut mit Developer ID, notarisiert App und DMG, packt
   `build/release/NotifyAI-1.0.0.dmg` (Website) und `NotifyAI-1.0.0.zip` (Sparkle), signiert das ZIP für
   Sparkle und trägt die Version in `appcast.xml` ein. Die Build-Nummer ist die Anzahl der Commits.
3. Veröffentlichen – entweder mit `scripts/release.sh 1.0.0 --publish` (GitHub CLI `gh`) oder von Hand:
   Tag pushen, GitHub-Release mit DMG und ZIP anlegen, **danach** `appcast.xml` committen und pushen.
4. iOS: `scripts/release-ios.sh 1.0.0` lädt den Build zu App Store Connect hoch.

### Installation für Nutzer

`NotifyAI.dmg` von der Website (`website/`, GitHub Pages) oder unter Releases laden, öffnen und
`NotifyAI.app` nach *Programme* ziehen. Die App ist notarisiert und öffnet sich ohne Warnung. Spätere
Updates installiert sie selbst.

## Architektur

Ausführlich in [docs/Architecture.md](docs/Architecture.md).

```
Packages/NotifyAIKit/     Lokales Swift Package, vom Compiler erzwungene Schichten
├── NotifyAICore          Werte und Regeln, Logging, EventChannel, BackgroundWork
├── AudioCapture          Echtzeit-Aufnahmepfad: lock-freie Ringpuffer, Mischen, Echo, Schreiben  (→ Core)
├── NotifyAIPersistence   SwiftData-Schema V1–V8 mit Migrationen, NoteStore, Abfragen, Ablage  (→ Core)
├── NotifyAISupport       Textanalyse, Embeddings, Plattform, Anzeigenamen, Schlüsselbund      (→ Persistence)
├── NotifyAIAudio         Rekorder, Wiedergabe, Session, Geräte, Systemton, Audiodateien
├── NotifyAINeuralModels  Download und Prüfung der Core-ML-Modelle
├── NotifyAITranscription Apple Speech, Whisper, Parakeet
├── NotifyAISpeakers      Sprechertrennung, Stimmprofile, Zuordnung
├── NotifyAISummarization Zusammenfassungen, Verlauf, Kapitel, Sammelzusammenfassung
├── NotifyAISettings      Einstellungen
├── NotifyAIProcessing    Verarbeitungs-Warteschlange und Pipeline
├── NotifyAIExport        Markdown, PDF, Word, Untertitel
├── NotifyAIKnowledge     Suchindex, „Notizen fragen“, verwandte Notizen
├── NotifyAIIntegrations  Obsidian, Notion, Webhooks
├── NotifyAIRecording     Aufnahme mit Live-Transkript und Live-Kapiteln
├── NotifyAILibrary       Use Cases der Screens: Notizen, Labels, Sammlungen, Vorlagen, Sprecher, Import
├── NotifyAIServices      Composition Root (ServiceContainer), re-exportiert die Service-Module
└── DesignSystem          Theme, Komponenten, Sichtbarkeits-Modifier                          (→ Core)
NotifyAI/
├── App/            Einstieg, AppLaunch (Datenbank-Wiederherstellung), Composition Root, Lebenszyklus, Hinweise
│   ├── Platform/   Live Activity, Hintergrundaufgaben (iOS), Audio-Umgebung (macOS)
│   └── Updates/    Sparkle (macOS)
└── Features/       SwiftUI-Screens und View-Models: Library, Detail, Chat, Tasks, Recording, MenuBar, Settings, Onboarding
Shared/             Live-Activity-Attribute und -Intents (App + Widget-Extension)
NotifyAIWidgets/    Widget-Extension (nur iOS): Live Activity der Aufnahme
docs/               Architecture.md, Quality.md, Performance.md, CI.md
```

- **Lesen ja, schreiben nein:** Modelle und Store sind für die App lesbar, alle Schreibzugriffe sind `package`.
  Die App ändert Notizen nur über Use Cases wie `NoteLibrary`.
- **Abhängigkeiten werden übergeben:** `ServiceContainer` baut die Services, `AppEnvironment` injiziert jedes Objekt
  einzeln über seinen Typ. Kein Service Locator, kein globaler veränderlicher Zustand.
- **Ereignisse statt Callbacks:** Services melden über `EventChannel` (beliebig viele Empfänger).
- **Ports:** Hardware, Modelle, Dateien und System liegen hinter Protokollen und werden in Tests ersetzt.
- Die Regeln prüfen Architekturtests (`Packages/NotifyAIKit/Tests/ArchitectureTests`) bei jedem CI-Lauf.

### Aufnahme-Pipeline

```
Audio-Thread (Echtzeit)                    Verarbeitungs-Queue (alle 100 ms, unsichtbar alle 500 ms)
Mikrofon / Aggregate-IOProc                SourceReader → 16 kHz mono → Mischen in 100-ms-Blöcken
  └─ Downmix (vDSP) ─► SampleRingBuffer ─►   ├─► AAC/CAF schreiben (RecordingSink)
     keine Allokation, kein Lock, kein I/O   ├─► Pegel (nur so oft, wie sie jemand sieht)
     15 s Reserve bei stockender Platte      ├─► Quellaktivität („Ich“ / „Andere“)
                                             └─► Live-Transkription (Rückstand ≤ 60 s)
```

Fehler werden nicht verschluckt: Ein Schreibfehler oder weniger als 50 MB freier Speicher beenden die Aufnahme
geordnet (alles bis dahin Aufgenommene bleibt erhalten) und der Nutzer erfährt den Grund. Unter 200 MB startet keine
Aufnahme. Auf dem Mac hält eine `ProcessInfo`-Activity App Nap und den Ruhezustand durch Inaktivität fern; geht der
Mac trotzdem schlafen (Deckel zu), pausiert die Aufnahme an einer definierten Stelle. ⌘Q während einer Aufnahme beendet
sie zuerst sauber. Fehlgeschlagene Speichervorgänge erscheinen als Hinweis (`UserNotices`).

Fällt ein Audiogerät aus und lässt sich nicht neu starten (Mikrofon getrennt, Aggregate-Gerät nicht neu aufzubauen),
meldet die Aufnahmeschicht das (`CaptureEvent.inputFailed`), statt still weiterzulaufen oder selbst zu pausieren. Der
`RecordingController` besitzt als Einziger den Aufnahmezustand: Er pausiert sichtbar mit Begründung, und „Fortsetzen“
setzt die Aufnahme erst fort, wenn die Geräte tatsächlich wieder laufen. Nach einem Anruf wird nur eine Pause
aufgehoben, die der Anruf ausgelöst hat, nie eine, die der Nutzer gewählt hat (`InterruptionPolicy`).

Der Main Thread wartet nie auf die Platte: Umrechnen und Mischen laufen unter einem kurzen Lock, Kodieren und Schreiben
unter einem eigenen Lock auf der Verarbeitungs-Queue. Verlorene Samples (voller Ringpuffer, fehlgeschlagene Umrechnung)
werden gesammelt protokolliert.

Die Verarbeitung nach der Aufnahme wartet während einer Aufnahme; mit Live-Transkript wird auch ein laufender Job
angehalten und danach ab seinem letzten gespeicherten Schritt fortgesetzt. Endet unter iOS die Hintergrundzeit, wird
der Hintergrund-Task sofort beendet und die Arbeit beim nächsten Aktivwerden der App fortgesetzt. Abschnitte, die
Apple Intelligence nicht verarbeiten kann, fließen mit ihren wichtigsten Sätzen ein; gekürzte Notizen und nicht
berücksichtigte markierte Stellen stehen unter der Zusammenfassung.

### Ablauf einer Aufnahme

```
Mikrofon ─► AudioRecorder ─┬─► CAF-Datei (AAC, 16 kHz)
                           └─► LiveTranscriptionSession ─► Live-Text + finales Transkript
Stopp ─► Note (Transkript, Marker) ─► ProcessingCoordinator
         ├─ Transkription der Datei (nur falls kein Live-Transkript)
         ├─ Sprechererkennung (optional)
         └─ Zusammenfassung ─► Note.status = ready
```

## Entscheidungen

| Entscheidung | Begründung |
|---|---|
| iOS/macOS 26 als Mindestversion | `SpeechAnalyzer` (lange Aufnahmen, Wort-Zeitstempel) und Foundation Models (lokales LLM) gibt es erst ab 26. |
| Ein Multiplattform-Target statt Catalyst | Native macOS-Oberfläche inkl. `MenuBarExtra` und Settings-Fenster bei geteiltem Code. |
| Live-Transkript ist das finale Transkript | Die Session bekommt exakt das Audio der Datei; ein zweiter Durchlauf würde Rechenzeit und Akku verdoppeln. |
| Whisper live in Pausen-geschnittenen Abschnitten | Jede Sekunde Audio wird genau einmal transkribiert (linear statt quadratisch). Stille wird nicht an Whisper gegeben (Halluzinationen). |
| Zeiten auf der Aufnahme-Zeitachse | Pausen sind nicht Teil der Datei; Marker und Transkript beziehen sich dadurch exakt auf dieselbe Zeit. |
| AAC in CAF | Etwa 10× kleiner als PCM und – anders als M4A – auch nach einem Absturz lesbar. |
| SwiftData mit externem Speicher für Transkripte | Die Liste lädt keine Transkripte; Suche läuft über denormalisierte Textfelder per `#Predicate`. |
| Map-Reduce für Zusammenfassungen | Das On-Device-Modell hat je nach Gerät 4096 oder 8192 Token Kontext (zur Laufzeit gelesen); lange Transkripte werden abschnittsweise verdichtet. |
| Core Audio Process Taps statt ScreenCaptureKit | Braucht nur die Berechtigung „Systemaudio aufnehmen“ statt Bildschirmaufnahme und erlaubt einzelne Prozesse. |
| Mikrofon und Tap in *einem* Aggregate Device | Beide laufen auf der Uhr des Mikrofons (Tap mit Drift-Kompensation) – kein Auseinanderlaufen, auch bei stundenlangen Meetings. |
| Tap bei Prozessänderungen neu aufbauen | Apps wie Zoom oder Chrome starten Audio-Prozesse erst im Call bzw. pro Tab; der Tap folgt ihnen automatisch. |
| „Ich / Andere“ aus Pegeln statt aus Stimmen | Der Systemton ist eine saubere Referenz für die Gegenseite – zuverlässiger als die experimentelle Sprechererkennung, auch bei Lautsprecher-Echo. |
| Apple Foundation Models als Standard, geladene LLMs als Wahl | Apples Modell braucht keinen Download und läuft auch im Hintergrund. Geladene Modelle (1–5 GB) schreiben genauer, laufen aber nur mit iOS / macOS 27 und auf dem iPhone nur im Vordergrund (keine GPU im Hintergrund): Die Warteschlange wartet dann. Beide laufen über dieselbe `LanguageModelSession`-API (MLXFoundationModels), Prompts und Guided Generation sind gleich. |
| LoRA-Adapter für Qwen3 4B statt für Apples Modell | Eigene Adapter für Apples Modell (`.fmadapter`) gibt es ab iOS / macOS 27 nicht mehr. Der Adapter teilt die Gewichte des geladenen Modells und kostet 10 MB. Eingebaut wird er nur, wenn die Messung ihn besser findet (bisher nicht). |
| Volltext (BM25) als Hauptsignal, Embeddings nur halb gewichtet | Gemessen: Apples deutsche Satz-Embeddings trennen Themen kaum (Frage ↔ Antwort −0,02). Synonyme aus der Query-Expansion des Sprachmodells decken „gleiche Bedeutung, andere Worte“ ab. |
| Kein eigenes ML-Modell für Beziehungen | Ohne Trainingsdaten nicht besser als die Kombination aus Named-Entity-Erkennung, seltenen gemeinsamen Stichworten (IDF) und relativer Inhaltsähnlichkeit. |
| Datumsfilter per Kalender, nie per Sprachmodell | Das Modell nennt nur den Zeitraum („lastWeek“); kleine Modelle rechnen Daten unzuverlässig. |
| Kapitelgrenzen deterministisch | Ein Kapitel wird erst geschlossen, wenn das Transkript über seine späteste Grenze plus Kohäsionsfenster hinausreicht. Während der Aufnahme geschnittene Kapitel sind daher identisch mit den finalen, ihre Zusammenfassungen werden 1:1 wiederverwendet. |
| Sprechererkennung in zwei Durchläufen | Erst nur Frame-Energien (VAD-Schwelle), dann Spektren blockweise: rund 15 MB statt 920 MB Speicher für 4 Stunden. |
| Relative Audio-Dateinamen | Absolute Container-Pfade ändern sich bei Neuinstallation und Updates. |
| Ringpuffer statt Arbeit im Audio-Callback | Der Callback braucht 0,86 µs statt ≈ 107 µs pro Zyklus und blockiert nie; eine stockende Platte verzögert nur die Verarbeitungs-Queue (siehe `docs/Performance.md`). |
| Volltext in eigener Entität (`NoteContent`, Schema V3) | Die Bibliothek lädt keine Transkripte mehr; die Suche folgt der Relation in der Datenbank. |
| `contentRevision` statt Text-Hash | Der Suchindex prüft 500 Notizen, ohne einen einzigen Text zu laden. |
| Datenbank verschieben statt löschen | Bei einer beschädigten Datenbank startet die App mit einer Wiederherstellung; die alte Datei bleibt erhalten, Aufnahmen werden als neue Notizen angelegt. |

## Tests

```sh
scripts/ci.sh                 # alles, wie die CI: Lint, Paket- und Architekturtests, App-Tests, UI-Tests, iOS-Build
scripts/ci.sh package         # Paket: Core, Echtzeit-Aufnahme, Architekturregeln
scripts/ci.sh macos           # App-Tests (Swift Testing) auf dem Mac, inkl. Qualitätsmessungen
scripts/ci.sh ui              # UI-Tests inkl. Accessibility-Audits auf dem Mac
# Benchmarks (siehe docs/Performance.md)
xcodebuild -scheme NotifyAI -destination 'platform=macOS' test -only-testing:NotifyAITests/PerformanceBenchmarks
```

Unit-Tests (Swift Testing) decken Marker/Highlighting, Chunking, Zusammenfassung inkl. Fallbacks, Redaction,
Markdown-Export, Persistenz, die Verarbeitungspipeline (mit Mocks), das Aufnahmeformat und die Sprechererkennung ab,
außerdem:

- **Aufnahme-Steuerung:** der Zustandsautomat des `RecordingController` mit Fakes für Mikrofon, Recorder, System und
  Live Activity (Pause, Unterbrechung, Ruhezustand, Geräteausfall, volle Platte, Stopp, Verwerfen).
- **Aufnahme-Pipeline:** synthetisches Audio → CAF-Datei → Dauer, Pause und Marker-Position stimmen; lückenlose Chunks;
  Schreibfehler (volle Platte); Gerätewechsel mitten in der Aufnahme (48 → 24 → 44,1 kHz, Mikrofon ab/an);
  überlaufender Ringpuffer; reduzierte Pegel; Nebenläufigkeit von Produzent und Konsument.
- **Migrationen** V1 → V4 auf echten Store-Dateien, Suche über die Relation.
- **Schreibweg und Ereignisse:** `NoteLibrary`, Store-Ereignisse, Suchindex und Verarbeitung folgen Löschungen.
- **Wiederherstellung** einer nicht zu öffnenden Datenbank inkl. verwaister Aufnahmen.
- **Qualität** (siehe [docs/Quality.md](docs/Quality.md)): Trefferquote der Suche, Fehlerrate der Sprechererkennung auf
  synthetisierten Stimmen, Fragenverständnis, Kapitelgrenzen – mit Untergrenzen gegen Rückschritte.

Tests warten auf Ereignisse, nie auf feste Zeiten (`NotifyAITests/Waiting.swift`).

UI-Tests prüfen Einwilligung, das Löschen geladener Modelle und führen
Accessibility-Audits (`performAccessibilityAudit`) für Bibliothek, Notiz und Aufnahme aus.

### Ablauf einer Meeting-Aufnahme (macOS)

```
Mikrofon ─┐
          ├─► Aggregate Device (eine Uhr) ─► IOProc ─► je Quelle 16 kHz mono ─┬─► Mix ─► CAF + Live-Transkript
Process Tap (Zoom/Teams/…) ┘                                                  └─► Pegel je 100 ms ─► „Ich“ / „Andere“
```

## Bekannte Grenzen

- Die Sprechererkennung ist experimentell. Gemessen wird sie an synthetisierten Stimmen (5,9 % DER), nicht an echten
  Aufnahmen; für die Transkription (WER) gibt es noch keinen Datensatz.
- Ohne Apple Intelligence findet die Suche umformulierte Fragen kaum (Recall@3 = 0,2, siehe docs/Quality.md).
- Geräte ohne Apple Intelligence erhalten nur die einfache, extraktive Zusammenfassung, außer mit einem geladenen
  Sprachmodell (iOS / macOS 27).
- Kleine geladene Modelle (Qwen3 1.7B) schreiben gelegentlich Ergebnisse, die im Gespräch noch offen waren; empfohlen
  ist Qwen3 4B. Auf dem iPhone arbeiten sie nur, solange die App geöffnet ist.
- Für die Systemaudio-Berechtigung gibt es keine öffentliche Abfrage-API. Eine verweigerte Berechtigung liefert Stille;
  die App erkennt das nur indirekt und zeigt nach 10 Sekunden ohne Systemton einen Hinweis.
- Über Lautsprecher nimmt das Mikrofon die Gegenseite zusätzlich auf (Echo). Die Beschriftung bleibt korrekt, für die beste
  Tonqualität empfiehlt die App Kopfhörer.
- Auf dem Mac braucht der UI-Test-Runner die Bedienungshilfen-Berechtigung
  (Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen), sonst startet er nicht.
- Apple Speech hat keine Rückstandsmeldung; der Analyzer ist für Echtzeit ausgelegt. Die 60-Sekunden-Grenze greift für
  Whisper und für Audio, das beim Laden eines Modells gepuffert wird.
- Der Suchindex liegt vollständig im Speicher (Vektoren im Speicher als Float32, auf der Platte als Float16). Für sehr
  große Bibliotheken wäre ein Index mit Lazy Loading (z. B. SQLite FTS5) der nächste Schritt.

## Lizenz

NotifyAI ist Open Source unter der [MIT-Lizenz](LICENSE). Verwendete Bibliotheken und Modelle mit ihren Lizenzen stehen
in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) und in der App unter Einstellungen → Allgemein → Lizenzen.
