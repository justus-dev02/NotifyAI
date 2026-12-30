# Ausfälle, Caches, Datenqualität, Trade-offs

Kurze Notizen dazu, was passiert, wenn etwas schiefgeht, und warum es so gebaut ist. Aufbau und Regeln stehen in
[Architecture.md](Architecture.md), alle Messwerte in [Quality.md](Quality.md) und [Performance.md](Performance.md).

NotifyAI hat keinen Server. Ausfälle passieren auf dem Gerät, und niemand kann sie aus der Ferne beheben. Daraus folgt der Grundsatz:
Die Aufnahme ist das Einzige, was sich nicht wiederholen lässt. Alles andere wird daraus abgeleitet und darf neu berechnet werden.

## 1. Ausfälle

| Was ausfällt | Was passiert | Code |
|---|---|---|
| App stürzt während der Aufnahme ab | Die Datei (AAC in CAF) bleibt bis dahin lesbar | `RecordingSink` |
| Speicher läuft voll | Unter 200 MB startet keine Aufnahme, unter 50 MB endet sie geordnet; der Nutzer erfährt den Grund | `AudioRecorder`, `AudioCaptureContext` |
| Platte stockt | Ringpuffer mit 15 s Reserve; der Audio-Thread wartet nie auf die Platte | `AudioCapture` |
| Mikrofon fällt weg | Sichtbare Pause mit Begründung; „Fortsetzen“ greift erst, wenn das Gerät wieder läuft | `RecordingController+Disruptions` |
| iOS beendet die Hintergrundzeit | Der Job geht an den Anfang der Warteschlange und setzt beim letzten gespeicherten Schritt fort (Transkript, Kapitel) | `ProcessingCoordinator` |
| Sprachmodell scheitert an einem Abschnitt | Seine wichtigsten Sätze fließen wörtlich ein | `NotifyAISummarization` |
| Kein Sprachmodell verfügbar | Einfache Zusammenfassung, klar gekennzeichnet | `NotifyAISummarization` |
| Datenbank lässt sich nicht öffnen | Sie wird auf Wunsch verschoben, nicht gelöscht. Aufnahmen ohne Notiz werden neu angelegt und verarbeitet. | `AppLaunch`, `OrphanedRecordingRecovery` |

Bei der Wiederherstellung ist ein Detail wichtig: Schlägt die Abfrage der vorhandenen Notizen fehl, bricht sie ab. „Fehler“ als „keine
Notizen“ zu lesen, würde jede Aufnahme verdoppeln.

## 2. Cache-Invalidierung

Abgeleitete Daten tragen einen Schlüssel aus allem, was in sie eingeht. Passt er nicht mehr, werden sie neu berechnet.

| Cache | Schlüssel | Ungültig, wenn |
|---|---|---|
| Suchindex, je Notiz | Fingerabdruck aus Formatversion, Vektorraum, `contentRevision` und Metadaten | Text, Titel, Personen oder Labels sich ändern oder ein neues Suchmodell kommt |
| Suchindex, gesamt | Formatversion im Manifest | Das Format sich ändert: verwerfen und neu aufbauen, keine Migration |
| Kapitel-Zwischenstände | Hash aus Zeitgrenzen und Text des Kapitels | Das Kapitel sich ändert; gelöscht, wenn die Zusammenfassung fertig ist oder „Neu zusammenfassen“ gewählt wird |
| Geladene Modelle im Speicher | – | 20 s nach der letzten Nutzung oder bei Speicherdruck |

- **`contentRevision` statt Text-Hash:** Ein Zähler steigt, wenn Text, Transkript oder Zusammenfassung ersetzt werden. So prüft die App
  Hunderte Notizen, ohne einen Text zu laden. Der Preis: Kein Schreibweg darf den Zähler umgehen. Deshalb erhöht ihn das Modell selbst
  beim Setzen, und die App kann Notizen nur über Use Cases ändern; das erzwingt der Compiler (`public package(set)`).
- **Reihenfolge der Schreibvorgänge:** Schreiben und Löschen im Index laufen nacheinander. Sonst könnte ein spätes Speichern eine gelöschte
  Notiz zurückbringen.
- **Live-Kapitel:** Kapitelgrenzen sind deterministisch. Was schon während der Aufnahme zusammengefasst wurde, passt danach unverändert zum
  Schlüssel und wird wiederverwendet.

## 3. Datenqualität ohne Telemetrie

Es gibt keine Alarme aus dem Betrieb, weil die App nichts automatisch sendet. Qualität wird deshalb an drei anderen Stellen geprüft:

1. **Vor der Auslieferung:** `QualityEvaluationTests` messen Suche, Sprechertrennung und Kapitelgrenzen auf gelabelten Daten. Fällt ein Wert
   unter seine Untergrenze (`QualityLevels`), schlägt der Test fehl und nennt den Messwert.
2. **Zur Laufzeit:** `SummaryGrounding` verwirft Aussagen, die der Text nicht stützt, egal welches Modell sie geschrieben hat. Findet
   die Suche nichts Passendes, sagt die App das, statt zu antworten.
3. **Beim Nutzer:** Fehler, gekürzte Notizen und nicht berücksichtigte Stellen werden angezeigt. Ein Diagnosebericht ohne Notizinhalte
   lässt sich bewusst teilen.

Der Preis: Probleme auf fremden Geräten werden nur bekannt, wenn jemand sie meldet. Der Prüfkorpus ist klein und teils synthetisch; seine
Untergrenzen schützen vor Rückschritten, belegen aber keine Qualität im Alltag.

## 4. Trade-offs

| Entscheidung | Gewinn | Preis |
|---|---|---|
| Alles auf dem Gerät | Gespräche verlassen das Gerät nicht, funktioniert offline | Kleinere Modelle, hohe Systemanforderungen, keine Ferndiagnose |
| Ein Job nach dem anderen | Modelle konkurrieren nicht um Neural Engine und Speicher | Mehrere Aufnahmen warten aufeinander |
| Aufnahme hat Vorrang vor Verarbeitung | Das Live-Transkript hält Schritt | Fertige Notizen kommen später |
| Live-Transkript ist das endgültige | Halbe Rechenzeit, weniger Akku | Kein zweiter, genauerer Durchlauf; neu transkribieren nur auf Wunsch |
| Nicht belegte Aussagen verwerfen | Weniger erfundene Inhalte | Auch eine richtige, aber frei formulierte Aussage kann wegfallen |
| Suchindex vollständig im Speicher | Einfach und schnell | Wächst mit der Bibliothek; für sehr große wäre z. B. SQLite FTS5 der nächste Schritt |
| Index neu aufbauen statt migrieren | Kein Migrationscode für ableitbare Daten | Einmalige Rechenzeit nach einem Formatwechsel |
