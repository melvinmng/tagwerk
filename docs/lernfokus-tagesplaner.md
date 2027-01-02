# Lernfokus aus dem Tagesplaner

## Übergabe

Im Tages-, Wochen- oder Monatsplan öffnet ein Tipp auf die bestätigte „Lernzeit“ das Termindetail. „Lernfokus starten“ steht für einen eindeutigen, noch laufenden oder bevorstehenden Block des heutigen Tages zur Verfügung. Der Kalender enthält nur den allgemeinen Titel und einen undurchsichtigen Link. Der Titel allein reicht für die Zuordnung nicht aus.

Beim Öffnen ermittelt `StudyBlockFocus.resolve(_:using:)` über `StudyGoalStore.schedule(using:)` und `StudySchedule.session(for:)` die konkrete Zuteilung samt Zielstand. Nach dem Schließen des Termindetails liest die App den Plan erneut. Nur wenn die Auswahl unverändert ist, ruft sie `focus.requestStudyFocus` mit Ziel-ID, Einheiten-ID, ursprünglichem Archiv und Buchung auf. Eine laufende Sitzung, auch ein Lesefokus, behält ihre Zuordnung.

Die Dauer folgt dem gewählten Profil und den Fokus-Einstellungen. Nach der Profilwahl prüft die App Kalenderzugriff, Terminversion, Zeitfenster und Zuordnung erneut. Eine geplante Vorbereitung oder abgelaufene Zeit erhöht weder `preparedMinutes` noch die Zahl der Abrufe.

## Abschluss und Aktualisierung

„Lernen abschließen und bewerten“ beendet die aktuelle Sitzung und zeigt im selben Fenster die ausgewählte Einheit. Der Timer prüft die Sitzungs-ID. Eine weitere Fokusrunde behält die Auswahl und erhält eine neue Sitzungs-ID. Abbruch, Schließen ohne Bewertung und reine Systemaktionen speichern keine Antwort.

Bei der Bewertung darf die gebuchte Zeit bereits verstrichen sein. Die App prüft die ursprüngliche Buchung am Tag des Blocks. Wenn der Eintrag fehlt, sich geändert hat oder der Zugriff entzogen wurde, bleibt die Antwort ungespeichert.

Erst „Sitzt“ (`.easy`), „Wackelt“ (`.hard`) oder „Neu“ (`.again`) ruft `StudyGoalStore.record(_:in:)` auf. Die Antwort verwendet die Sitzungs-UUID und den lokalen Tag der Bewertung. Der zurückgegebene Wiederholungstag erscheint nach erfolgreicher Speicherung. Der Tagesplaner liest den geänderten Zielstand und berechnet die Zuteilungen erneut. Er schreibt selbst keine zweite Antwort.

Die Zuordnung bleibt im Arbeitsspeicher. Nach einem Prozessneustart kann der Timer weiterlaufen. Die Bewertung ist dann über „Abruf bewerten“ an der bewusst gewählten Einheit möglich. Das Lernzielmodul, der ursprüngliche Zielstand und der Zugriff auf verknüpfte Quellen werden vor dem Start und der Bewertung geprüft. Verlauf, Live Activity und Benachrichtigung des Timers verwenden nur „Lernfokus“. Die Zuordnung erweitert weder das Speicherschema noch die Telemetrie.
