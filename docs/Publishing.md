# NotifyAI veröffentlichen

NotifyAI erscheint für iPhone, iPad und Mac ausschließlich im App Store. Auch Updates kommen von dort.

```
scripts/release.sh ──▶ App Store Connect ──▶ TestFlight ──▶ App-Prüfung ──▶ App Store
```

---

## 1. Einmalige Einrichtung

### 1.1 Apple-Konto

- [ ] **Xcode → Einstellungen → Accounts:** Apple-ID des Developer-Accounts hinzufügen, Team
      `36B9A7K3RP` muss erscheinen. Die Zertifikate für den Store legt Xcode beim ersten Upload an.
- [ ] **App Store Connect → Business:** die Vereinbarungen akzeptieren. Für eine kostenlose App
      reicht die Standardvereinbarung. Steuer- und Bankdaten brauchst du erst für kostenpflichtige
      Apps oder In-App-Käufe.
- [ ] **EU-Händlerstatus (Digital Services Act):** in App Store Connect unter *Business* angeben.
      Ohne diese Angabe erscheint die App in der EU nicht. Als **Händler** werden Adresse, Telefon und
      E-Mail im App Store öffentlich angezeigt. Wer die App kostenlos und ohne Gewinnabsicht anbietet,
      kann **kein Händler** angeben. Im Zweifel rechtlich beraten lassen.

### 1.2 Metal-Toolchain

Der Release-Build übersetzt die Metal-Shader von MLX. Nach jeder neuen Xcode-Version einmal ausführen:

```sh
xcodebuild -downloadComponent MetalToolchain
```

### 1.3 App-Eintrag in App Store Connect

[appstoreconnect.apple.com](https://appstoreconnect.apple.com) → *Apps → + → Neue App*:

| Feld | Wert |
|---|---|
| Plattformen | **iOS und macOS** ankreuzen (iPadOS ist in iOS enthalten). Beide teilen sich Bundle-ID und Eintrag. |
| Name | `NotifyAI`. Der Name muss im ganzen App Store frei sein. Ist er belegt, z. B. „NotifyAI – Meeting-Notizen“. |
| Primäre Sprache | English (U.S.) |
| Bundle-ID | `com.justus.NotifyAI`. Erscheint, nachdem Xcode einmal signiert hat. Sonst unter developer.apple.com → Identifiers anlegen. |
| SKU | `notifyai` (nur intern sichtbar) |

### 1.4 Website

- [ ] Angaben in `website/impressum.html` und `website/datenschutz.html` prüfen. Das Impressum ist in
      Deutschland Pflicht, die Datenschutzerklärung verlangt Apple. Die App verlinkt beide Seiten
      (`NotifyAI/Features/Settings/AppLink.swift`); ändert sich die Adresse der Website, dort anpassen.
- [ ] GitHub → *Settings → Pages → Source: GitHub Actions*. Beim nächsten Push auf `main`, der
      `website/` ändert, veröffentlicht `.github/workflows/pages.yml` die Seite unter
      **https://justus-dev02.github.io/NotifyAI/**. Von Hand: *Actions → Website → Run workflow*.
- [ ] Optional eine eigene Domain (z. B. `notifyai.app`): unter *Settings → Pages → Custom domain*
      eintragen und beim Domain-Anbieter einen CNAME auf `justus-dev02.github.io` setzen.

Solange noch Platzhalter in `website/` stehen, bricht der Website-Workflow bewusst ab. Ein
Impressum ohne Anschrift soll nicht online gehen.

### 1.5 Releases über GitHub Actions (optional)

*Actions → Release → Run workflow* läuft auf deinem Mac (self-hosted Runner, siehe [CI.md](CI.md)): erst die
komplette CI, dann `scripts/release.sh`. Ohne die Secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` und `ASC_PRIVATE_KEY`
(App-Store-Connect-API-Schlüssel, Rolle Admin) nutzt der Runner den Apple-Account aus Xcode.

### 1.6 Prüfen vor der ersten Einreichung

- [ ] App auf einem **echten iPhone** über TestFlight testen: Aufnahme im Hintergrund, Live Activity,
      Modell-Download, App-Sperre, Export, Widgets.
- [ ] Auf einem Gerät **ohne Apple Intelligence** testen. Die Prüfer nutzen oft solche Geräte. Die
      einfache Zusammenfassung muss funktionieren und verständlich gekennzeichnet sein.
- [ ] Die Mac-App über TestFlight testen: Mikrofon, Systemton aus Zoom und Teams, Obsidian-Ordner nach einem
      Neustart der App, Modell-Download, Menüleisten-Modus.
- [ ] Keine Platzhalter, „Beta“-Hinweise oder Testdaten in der App.

---

## 2. Texte für App Store Connect

Primäre Sprache des Eintrags: **English (U.S.)**. Grenzen: Untertitel 30 Zeichen, Werbetext 170,
Schlüsselwörter 100, Beschreibung 4000. Die Texte können ohne neuen Build geändert werden, der
Werbetext sogar ohne neue Prüfung.

**Name**

> NotifyAI

**Subtitle** (29 Zeichen)

> Record, transcribe, summarize

**Promotional Text** (153 Zeichen)

> Record meetings, lectures and interviews, read along live and get a summary of how the conversation went – entirely on your device. No account, no cloud.

**Short description** (für Portfolio, Website, Social Media; kein Feld in App Store Connect)

> NotifyAI records conversations and meetings, transcribes them live and turns them into an overview and the course of the conversation – privately, on your iPhone, iPad and Mac.

**Description** (knapp 2000 von 4000 Zeichen)

> NotifyAI turns conversations, meetings, lectures and interviews into searchable notes. Record,
> read along as the transcript appears, jot down your own notes, and get a summary that shows
> how the conversation went. Everything happens on your device – your recordings never leave it.
>
> RECORD AND READ ALONG
> • Live transcript that appears word by word while you speak
> • Add your own notes during the recording – each one keeps the moment it was written
> • Mark important moments with a single tap
> • Keeps recording in the background, with Live Activity and Dynamic Island
> • Three speech engines: Apple Speech, Whisper and Parakeet
>
> SUMMARIES THAT POINT TO THE SOURCE
> • An overview and the course of the conversation: its parts in order, each with a title and one sentence
> • Tap any part to jump to the moment it was said
> • Your own notes flow into the summary
> • Custom templates with your own sections and instructions
> • Long recordings of several hours, split into chapters
> • Summaries with Apple Intelligence, or with an open language model such as Qwen, Llama or Gemma that you download once and run on your device
>
> ORGANIZE AND FIND
> • Detects and names speakers, and recognizes voices in later recordings
> • Ask questions across all your notes – answers cite their sources
> • Labels, collections and related notes
> • Correct the transcript and remove filler words
>
> SHARE
> • Export as Markdown, PDF, Word and subtitles, optionally anonymized
> • Save notes to your Obsidian vault
>
> PRIVATE BY DESIGN
> No account, no cloud, no ads, no tracking. NotifyAI only goes online when you download a speech
> or language model. An optional app lock with Face ID keeps
> your notes private.
>
> Summaries with Apple Intelligence require a device that supports Apple Intelligence. Without
> it, NotifyAI creates a simpler, clearly labelled summary, or uses a downloaded language model
> (iOS 27 or later, on devices with enough memory).

**Description für macOS** (eigenes Feld): derselbe Text, aber statt der Zeile „Keeps recording in the background,
with Live Activity and Dynamic Island“:

> • Record online meetings: your microphone and the sound of Zoom, Teams, Discord or your browser, kept apart as “Me” and “Others”
> • Start and control recordings from the menu bar

**Keywords** (97 Zeichen; keine fremden Marken wie „Whisper“ oder „Zoom“, das lehnt Apple ab;
Wörter aus Name und Untertitel nicht wiederholen)

> transcribe,transcription,meeting,notes,minutes,dictation,lecture,interview,summary,recorder,voice

**What’s New** (Version 1.0.0)

> The first release of NotifyAI. Record, transcribe and summarize – privately, on your device.

**Deutsche Lokalisierung (optional):** In App Store Connect unter *Lokalisierungen → Deutsch*
hinzufügen, sonst sehen deutsche Nutzer den englischen Eintrag. Die App selbst ist bereits
zweisprachig.

**Weitere Felder**

| Feld | Wert |
|---|---|
| Support-URL | `https://justus-dev02.github.io/NotifyAI/#support` |
| Marketing-URL | `https://justus-dev02.github.io/NotifyAI/` |
| Datenschutzrichtlinien-URL | `https://justus-dev02.github.io/NotifyAI/datenschutz.html` |
| Kategorie | Produktivität (zweite: Wirtschaft) |
| Copyright | `2026 <dein Name>` |
| Preis | Kostenlos |
| Altersfreigabe | Fragebogen: überall „Nein“ / „Keine“ → 4+ |
| App-Datenschutz | „Daten werden nicht erfasst“. Das stimmt: Der Entwickler erhält keine Daten. |
| Exportkontrolle | erledigt: `ITSAppUsesNonExemptEncryption = NO` in beiden Info.plist-Dateien |

**Screenshots** (Pflicht, je Gerätegröße mindestens einer, höchstens zehn):

```sh
scripts/screenshots.sh     # → ~/Downloads/NotifyAI-Screenshots
```

Das Skript startet die App mit englischer Oberfläche und englischen Beispielnotizen (nur in
Debug-Builds enthalten) und speichert die Bildschirme für iPhone 6,9″ (1320 × 2868), iPad 13″
(2064 × 2752) und Mac (2880 × 1800, das Fenster vor einem Hintergrund). Mit `iphone`, `ipad` oder `mac` als
Argument nur diese. Das sind genau die Größen, die App Store Connect verlangt. Die Navigation
steht in `NotifyAIUITests/ScreenshotTests.swift`, die Notizen in
`Packages/NotifyAIKit/Sources/NotifyAIServices/ScreenshotSampleData.swift`.

**Hinweise für die App-Prüfung** (*App Review Information → Notes*):

> NotifyAI needs no account. All processing happens on device.
> - Recording: tap the record button. The app uses the "audio" background mode so recordings continue when the app is in the background or the screen is locked (Live Activity shows the running recording).
> - Summaries use Apple Intelligence (Foundation Models). On devices without Apple Intelligence the app creates a simpler, clearly labelled summary.
> - Optional speech models (Whisper, Parakeet) are downloaded from Hugging Face only when the user starts the download in Settings → Recording. Apple Speech works without any download.
> - Mac: the app can record the sound of other apps (Core Audio process taps, "System Audio Recording" permission) so that online meetings can be transcribed. This only happens while the user runs a recording with that source; a consent confirmation is required before every recording.
> - "processing" background mode: long recordings are summarized with BGContinuedProcessingTask / BGProcessingTask.
> - Optional language models (Settings → Summary → Language Model, iOS 27 or later) are downloaded from Hugging Face only when the user starts the download. They run on device with MLX; while one of them writes a summary it keeps 1–4 GB of weights in memory, which is why the app uses the "increased memory limit" entitlement. Without a downloaded model, Apple Intelligence or the simpler summary is used.

---

## 3. Eine Version veröffentlichen

### Vorbereitung

1. Versionsnummer festlegen, z. B. `1.0.0`. Mac und iOS bekommen dieselbe.
2. `release-notes/1.0.0.md` schreiben (siehe `release-notes/README.md`), committen und auf `main` pushen.

3. `scripts/release.sh 1.0.0` baut iOS und macOS und lädt beide zu App Store Connect hoch
   (`… 1.0.0 ios` oder `… 1.0.0 macos` für nur eine Plattform).
4. Nach 10–30 Minuten: App Store Connect → *TestFlight*. Builds auf dem eigenen iPhone und Mac testen.
5. Für iOS und macOS jeweils: *App Store → Version 1.0.0* (beim ersten Mal *+ Version*): Build auswählen, Neuerungen eintragen
   (Text aus den Release-Notes), Screenshots und Texte prüfen.
6. *Zur Prüfung hinzufügen → Zur Prüfung einreichen.* Die Prüfung dauert meist 1–2 Tage.
   Bei Ablehnung steht der Grund im *Resolution Center*: beheben oder dort antworten, neuen Build
   hochladen, erneut einreichen.
7. Nach der Freigabe: Veröffentlichung automatisch oder per Klick. Danach in `website/index.html` den
   App-Store-Button aktivieren (Kommentar dort), committen, pushen.

### Häufige Fehler

| Meldung | Ursache, Lösung |
|---|---|
| `Die Metal-Toolchain fehlt` | Abschnitt 1.2 |
| Upload: `The bundle version must be higher …` | Diese Build-Nummer ist schon hochgeladen. Neuen Commit machen, die Build-Nummer ist die Anzahl der Commits. |
| Upload: `No suitable application records were found` | App-Eintrag fehlt: Abschnitt 1.3 |
