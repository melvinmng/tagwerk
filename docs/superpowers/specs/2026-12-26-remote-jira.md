# Remote in Tagwerk · Entwurf und Abnahme für #115

## Oberfläche

Der Filter „Remote“ belegt den Platz von „GitHub“. Er zeigt alle verbundenen Dienste. Bei zwei Verbindungen lässt sich die Auswahl auf einen Dienst einschränken. Der Vorgangsschlüssel und der Dienst bleiben auch außerhalb dieses Filters sichtbar. Das Plus bietet jedes verbundene Schreibziel separat an. Die bestehende Gliederung nach Datum, die Geste zum Planen, „Warte auf“, Erinnerungen und der Editor bleiben gleich.

[Ansichten mit Beispieldaten](../mockups/2026-12-26-remote.html)

## Inventar vor der Änderung

Stand 9af78105. Ausgangspunkte sind `GitHubTaskProvider`, `GitHubMapping`, `GitHubAPI`, `TaskListModel`, `TaskEditorModel`, `NewTaskSheet`, `ProjectProgressSources.live`, `ProjectBoardMoving`, `SearchModel`, `AppTools`, `AppEnvironment` und die zugehörigen Tests.

| Bestehender Weg über GitHub | Entsprechung und Entscheidung für Jira Cloud |
| --- | --- |
| Gerätegrant, Schlüsselbund, Erneuerung, Abmelden | Ein verteilter OAuth-Client mit Systembrowser, separatem Token-Tausch und rotierenden Refresh-Tokens. Auswahl unter den freigegebenen Sites. |
| Offene eigene Issues in ausgewählten offenen Projects, Katalog mit Repositories | Eigene offene Vorgänge, optional auf Projekte, gespeicherte Filter und Boards begrenzt. Auswahlen als Vereinigung, Duplikate über Site und interne Vorgangs-ID entfernen. |
| Titel, Markdown, Labels, Kommentare, öffnen im Browser | Summary, ADF-Beschreibung und Kommentare, Labels, HTTPS-Link. Strukturierte Inhalte vor verlustbehafteter Bearbeitung schützen. |
| Priority P1–P5, Due date, Estimate (h) und (MDs), wählbare Ziel-Projects | Reihenfolge der Jira-Prioritäten und zulässige Werte des Projekts, Kalendertag, ursprüngliche Zeitschätzung in Minuten. Keine Umrechnung von Story Points. Felder gehören zum Vorgang, nicht jeder Ansicht. |
| Erstellen im Repository mit optional mehreren Projects und Startstatus | Typ und Projekt aus aktuellen Create-Metadaten. Pflichtfelder und initialer Status kommen aus dem Workflow. Board und Filter sind Sichten, keine Schreibziele. |
| Mehrere Zuweisungen, Übergabe, auswählbare Logins, Abhängigkeiten | Eine Zuweisung über accountId, erlaubte Personen und sichtbare Sperrbeziehungen. Keine Zuordnung anhand von Anzeigenamen. |
| Label „epic“, Unteraufgaben, übergeordnete Frist | Hierarchiestufe und parent, eigene und übergeordnete Epics in den wichtigen Fristen. |
| Abhaken, rückgängig, Wiederöffnen, Status je Project, „nicht geplant“ | Nur aktuelle Übergänge des Vorgangs. Erledigt über die Statuskategorie, keine Übersetzung von Spaltennamen. Mehrdeutige oder formularpflichtige Schritte gezielt behandeln. Kein physisches Löschen. |
| Projekt- und Repository-Fortschritt, Zeit, Änderungen, Board mit Feldern, Drag & Drop, Menü und VoiceOver | Projekt-, Board- und Filteransichten, alle sichtbaren Vorgänge. Spalten anhand ihrer Status-IDs. Änderungen erneut auf erlaubte Übergänge prüfen. |
| Datumsgruppen, Kalenderblöcke, Fälligkeit, Fokus, Erinnerungen, Widget, Watch, Warten, Rückblick | Stabile TaskID in den vorhandenen Regeln. Arbeitstag und Block bleiben lokal. Nur explizite Feldänderungen gehen an Jira. |
| Lokale und Online-Suche, geschlossene und fremde Issues, Zielsuche | Schlüssel, Titel, Projekt und Labels lokal, begrenzte Jira-Suche mit maskierten Eingaben. Getrennte Fehler je Dienst. |
| Aufgabenkontext, bestätigte Aktionen, Repository-Dateien, Pull Requests und GitHub-spezifische Vorschläge | Allgemeine Aufgabenaktionen über TaskProvider. Repository-, Pull-Request- und Multi-Project-Operationen bleiben GitHub vorbehalten. |
| Sofortiger Cache, Vordergrund, Netzrückkehr, Hintergrund, Konflikt und erneutes Lesen | Eigener Cache pro Site und Konto, kein Token darin. Version prüfen, nur Differenzen senden. Kein Replay unklarer Schreibvorgänge. |

## Daten und Migration

Bestehende Quellwerte, GitHub-Node-IDs, GitHub-Projektauswahl, Kontakte, SwiftData-Datensätze, Kalender-URLs und Sicherungen bleiben erhalten. Jira ergänzt einen Quellwert. Die interne Jira-ID überlebt eine Umbenennung oder einen Projektwechsel. Site und Kontoinhaber grenzen Cache und Auswahl ab. Abmelden eines Dienstes darf den anderen Dienst nicht abmelden oder dessen Cache leeren. Gesicherte Aufgabenverweise dürfen auch ohne Anmeldung bestehen bleiben.

## Reihenfolge und Abnahme

1. Sicheren Zugang und Transport unabhängig von den App-Daten prüfen. Tests verwenden erfundene Antworten und einen lokalen OAuth-Gegenpart.
2. Jira-Daten lesend laden. Für Schrittfolgen, Pflichtfelder, Konflikte, Teilerfolge und Rechte kontrollierte Antworten verwenden.
3. Liste, Editor, Neu, Suche, Fortschritt, Planung und Einstellungen in den bestehenden Ansichten verdrahten.
4. Bestehende GitHub-Tests, Jira allein und beide Dienste zusammen am selben Commit prüfen. Bei abgelaufener Anmeldung, Netzfehlern und unlesbarem Schlüsselbund die anderen Dienste erneut prüfen.

## Schnittstellen

- [Atlassian OAuth 2.0 und Rotation](https://developer.atlassian.com/cloud/jira/platform/oauth-2-3lo-apps/) und [Vorgaben für verteilte Apps](https://developer.atlassian.com/cloud/jira/platform/basic-auth-for-rest-apis/)
- [Projekte](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-projects/), [Filter](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-filters/), [Boards und erweiterte Board-Suche](https://developer.atlassian.com/cloud/jira/software/rest/api-group-board/)
- [JQL-Suche mit Seitentoken](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-search/), [Vorgänge, Metadaten und Übergänge](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/), [Kommentare](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-comments/), [zuweisbare Personen](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-user-search/)
