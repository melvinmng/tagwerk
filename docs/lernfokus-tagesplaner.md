# Lernfokus aus dem Tagesplaner

## Übergabe

Der Tagesplaner behält für jede angezeigte Zuteilung den `StudyGoalArchive`-Stand, aus dem er den Plan berechnet hat. Beim bewussten Start einer Einheit ruft er auf dem Main Actor den vorhandenen Timer auf.

```swift
await environment.focus.requestStudyFocus(
    goalID: allocation.goalID,
    unitID: allocation.unitID,
    original: original
)
```

- `allocation` ist die konkrete `StudyPlan.Allocation`. Beide UUIDs müssen zum übergebenen Archiv passen. Titel, Position in der Liste, Fälligkeit und Uhrzeit eignen sich nicht zur Zuordnung.
- `original` ist der unveränderte Zielstand mit Abrufverlauf aus derselben Planung. Bei fehlendem Stand oder Änderungen den Plan aktualisieren und die Auswahl erneut anbieten. Kein automatischer zweiter Versuch mit einem neuen Stand.
- Den Start über eine Seite im Hauptfenster anbieten. Ein eigenes Auswahlfenster vorher schließen. Die bestehenden Fenster für Dauer, Profil und Timer werden von der App geöffnet. Bei `focus.studyStartFailed` den Zugriff und den Plan prüfen und den Hinweis nach dem Anzeigen zurücksetzen. Bei laufendem oder angefordertem Fokus den Start ausblenden. Konkurrierende Anfragen übernehmen die laufende Sitzung nicht.
- Die Zuteilung legt keine Timerdauer fest. Es gelten die Fokus-Einstellungen und die bewusste Auswahl beim Start. Eine geplante Vorbereitung oder abgelaufene Zeit erhöht weder `preparedMinutes` noch die Zahl der Abrufe. Wenn ausschließlich Vorbereitung bestätigt werden soll, ist das eine eigene Aktion des Tagesplaners.

## Abschluss und Aktualisierung

„Lernen abschließen und bewerten“ beendet die aktuelle Sitzung und zeigt im selben Fenster die ausgewählte Einheit. Der Timer prüft die Sitzungs-ID. Eine weitere Fokusrunde behält die Auswahl und erhält eine neue Sitzungs-ID. Abbruch, Schließen ohne Bewertung und reine Systemaktionen speichern keine Antwort.

Erst „Sitzt“ (`.easy`), „Wackelt“ (`.hard`) oder „Neu“ (`.again`) ruft `StudyGoalStore.record(_:in:)` auf. Die Antwort verwendet die Sitzungs-UUID und den lokalen Tag der Bewertung. Der zurückgegebene Wiederholungstag erscheint nach erfolgreicher Speicherung. Der Tagesplaner liest den geänderten Zielstand und berechnet die Zuteilungen erneut. Er schreibt selbst keine zweite Antwort.

Die Zuordnung bleibt im Arbeitsspeicher. Nach einem Prozessneustart kann der Timer weiterlaufen. Die Bewertung ist dann über „Abruf bewerten“ an der bewusst gewählten Einheit möglich. Das Lernzielmodul, der ursprüngliche Zielstand und der Zugriff auf verknüpfte Quellen werden vor dem Start und der Bewertung geprüft. Verlauf, Live Activity und Benachrichtigung des Timers verwenden nur „Lernfokus“. Die Zuordnung erweitert weder das Speicherschema noch die Telemetrie.
