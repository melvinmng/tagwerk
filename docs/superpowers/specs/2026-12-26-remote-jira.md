# Remote in Tagwerk · Entwurf und Abnahme für #115

## Oberfläche

Der Filter „Remote“ belegt den Platz von „GitHub“. Er zeigt alle verbundenen Dienste. Bei zwei Verbindungen lässt sich die Auswahl auf einen Dienst einschränken. Der Vorgangsschlüssel und der Dienst bleiben auch außerhalb dieses Filters sichtbar. Das Plus bietet jedes verbundene Schreibziel separat an. Die bestehende Gliederung nach Datum, die Geste zum Planen, „Warte auf“, Erinnerungen und der Editor bleiben gleich.

[Ansichten mit Beispieldaten](../mockups/2026-12-26-remote.html)

Der [Prüfkatalog](2026-12-26-remote-verifikation.md) ordnet die GitHub-Funktionen und gemeinsamen Ansichten konkreten Testfällen zu.

## Anmeldung und Kontakte

Eine Installation kann einen voreingestellten Anmeldedienst verwenden. Ohne Vorgabe bietet Tagwerk in der Einrichtung und unter „Remote · Jira“ die Adresseingabe, eine technische Prüfung und eine teilbare Servervorlage mit Anleitung an. Der Betreiber richtet den Dienst einmal ein. Alle Nutzer melden sich persönlich bei Atlassian an. Die Sitzung und der zugehörige Dienst bleiben bis zur Abmeldung oder zum Ablauf der Freigabe im gerätegebundenen Schlüsselbund. Ein geänderter Standarddienst erhält keine vorhandenen Tokens.

Die gemeinsame Ansicht „Remote-Kontakte“ gruppiert GitHub- und Jira-Konten nach ausdrücklich ausgewählten Freunden oder Adressbuchkontakten. Die Zuordnung verwendet für GitHub den bisherigen Login und für Jira die Instanz mit einem aus der Account-ID abgeleiteten Schlüssel. Gleiche Namen erzeugen keine Verknüpfung. Bei Zuweisungen bleibt das native Konto sichtbar. Bei der Auswahl einer einzelnen Quelle bleibt der jeweilige Anbietername erhalten.

## Inventar vor der Änderung

Stand 9af78105. Ausgangspunkte sind `GitHubTaskProvider`, `GitHubMapping`, `GitHubAPI`, `TaskListModel`, `TaskEditorModel`, `NewTaskSheet`, `ProjectProgressSources.live`, `ProjectBoardMoving`, `SearchModel`, `AppTools`, `AppEnvironment` und die zugehörigen Tests.

## Verhalten je Verbindung

| Verbindung | Aufgaben und Projektfortschritt | Neue Aufgabe | Bei Ausfall |
| --- | --- | --- | --- |
| Nur GitHub | Remote mit GitHub-Inhalten, keine zweite Dienstauswahl | Repository, Projects, Startstatus und Personen wie bisher | GitHub-Cache und bisheriger Anmeldeweg |
| Nur Jira | Remote mit Vorgangsschlüssel, Projekt und Status, keine zweite Dienstauswahl | Projekt, Typ und das dafür verfügbare Formular | Zuletzt geladener Stand, Zeitpunkt und erneuter Abruf nur für Jira |
| Beide | Unter Remote zusätzlich „Beide Dienste“, „GitHub“ oder „Jira“ | Im Einzelfilter ist der gewählte Dienst voreingestellt. Ohne Einschränkung bleibt GitHub das erste Ziel. | Jeder Dienst führt Ladezustand, Auswahl, Schreibsperren, Suchergebnis und Anmeldung getrennt. |
| Keiner | Die vorhandenen lokalen Quellen bleiben verfügbar. | Lokal und Erinnerungen gemäß Zugriff | Kein fehlendes Jira-Konto als allgemeiner Fehler |

Der Schlüssel bleibt in der Liste, im Suchergebnis, in der Projektkarte und im Titel eines neu angelegten Zeitblocks sichtbar. „APP-42“ und „#42“ können gleichzeitig vorkommen. Eine reine Nummer löst keine Jira-Verknüpfung aus.

## Funktionsvergleich im Detail

Die Bestandsaufnahme bezieht sich auf den Stand vor der Integration. Für die API sind die unten verlinkten Atlassian-Beschreibungen maßgeblich. Eine verfügbare Operation der API sagt allein noch nichts über die Rechte eines Kontos oder die Konfiguration eines einzelnen Vorgangs aus.

### Zugang, Auswahl und Lesen

| Ausgangspunkt bei GitHub | Jira Cloud und Umsetzung in Tagwerk | Grenze oder Rückfall |
| --- | --- | --- |
| Device Flow, TokenManager, SecureStore | Einmalige Freigabe über den Systembrowser. Ein vertraulicher Dienst tauscht den Autorisierungscode mit Atlassian. Tagwerk liest die freigegebenen Sites und prüft das Konto auf der gewählten Site. | Die [Betriebsanleitung](../../../services/jira-oauth/README.md) beschreibt Registrierung, HTTPS-Adresse und Schlüsselbund. Kein Client-Secret in der App. Pro Installation kann gleichzeitig eine Jira-Site aktiv sein. |
| Sitzung erneuern, 401 erneut prüfen, abmelden | Gleichzeitig laufende Anfragen teilen eine Erneuerung. Bei einem vorübergehend gesperrten Schlüsselbund wartet die nächste Nutzung auf die Speicherung des neuen Tokens. | Eine abgelaufene Berechtigung betrifft nur diese Anmeldung. Die serverseitige Freigabe lässt sich bei Atlassian widerrufen. |
| ProjectsQuery, GitHubCatalog und gespeicherte Projektauswahl | Projekt- und Filtersuche über die Plattform, Board-Verzeichnis über Jira Software. Start mit allen eigenen offenen Vorgängen. Ausdrückliche Auswahl als Vereinigung aus Projekten, Boards und gespeicherten Filtern. | Keine Auswahl und eine bewusst leere Menge haben unterschiedliche Bedeutung. Ein verlorener Filter darf die Suche nie auf alle Vorgänge ausweiten. |
| Unzugewiesene GitHub-Issues | GitHub zeigt sie als „Unzugewiesen“ in der Aufgabenliste und im Posteingang mit Filtern nach Project und Repository. | Jira behält die persönliche Aufgabenliste. Offene Suchtreffer können nach Prüfung der Berechtigungen übernommen werden. |
| Mehrere Project-Platzierungen desselben Issues | Die native Board-Abfrage berücksichtigt die Jira-Sicht. Projekt und gespeicherter Filter werden über ihre numerischen IDs abgefragt. Für die persönliche Liste gelten zusätzlich aktuelle Zuweisung und offene Statuskategorie. | Ein Vorgang erscheint einmal, die Zugehörigkeiten bleiben erhalten. Gleichlautende Nummern von Board, Projekt und Filter kollidieren nicht. |
| Seitenweise Abfrage und Detailabruf per Node-ID | Kataloge verwenden Offsets, die erweiterte Suche verwendet Seitentoken. Fehlende Details für Board-Treffer und übergeordnete Vorgänge werden in Gruppen von bis zu 50 IDs nachgeladen. | Eine abgebrochene Seitenfolge ersetzt keine vollständige Aufgabenliste. Die Fortschrittsansicht markiert das Limit von 1.000 Vorgängen je Sicht. |
| Lokale Volltextsuche, Nummer, Online-Suche, Repo- und Project-Treffer | Lokale Treffer und Zielsuche zuerst. Eine ausdrückliche Suche in Jira nutzt Schlüssel oder Suchwörter und kann fremde und erledigte Vorgänge liefern. Treffer öffnen den Editor oder die Weboberfläche. | Bis zu 100 Online-Treffer vor Abzug der geladenen Aufgaben. Eingaben aus dem Suchfeld werden nicht als freies JQL ausgeführt. Öffnen fügt einen Treffer keiner Liste hinzu. |
| Links aus Notizen, Kalender und Suchergebnissen | Aufgabenverweise tragen Quelle und stabile interne Identität. Der Browser-Link zeigt den lesbaren Jira-Schlüssel. | Eine alte GitHub-URL oder eine GitHub-Nummer behält die bisherige Bedeutung. Ein mehrdeutiger Kurzverweis wird nicht willkürlich zugeordnet. |

### Bearbeitung, Projektfelder und Workflows

| GitHub-Funktion | Jira-Entsprechung | Entscheidung |
| --- | --- | --- |
| Titel und Beschreibung mit Markdown | Summary und Atlassian Document Format (ADF) | Text und Absätze sind bearbeitbar. Bei strukturierten Inhalten bleibt die Beschreibung lesbar, der Link öffnet den vollständigen Editor in Jira. Eine Titeländerung schreibt die Beschreibung nicht zurück. |
| Freie Labels und Kommentare | Labels des Vorgangs, neue Kommentare als ADF | Kommentare benötigen eine eigene Berechtigung. Ein erfolgreicher Post wird bei fehlendem Folgeabruf nicht wiederholt. |
| P1 bis P5 | Die native Priorität wird mit ID und Namen geführt. Die Position in den zulässigen Feldwerten wird auf fünf Stufen abgebildet. Ohne bekannte Reihenfolge bleibt der native Wert erhalten. | Die globale Prioritätensuche würde Konfigurationsrechte verlangen. Der Editor nutzt die Werte der Vorgangsmaske. Eine Änderung eines anderen Feldes schreibt die Priorität nicht neu. |
| Due date, geplantes Datum und Zeitblock | Das Fälligkeitsdatum ist ein Kalendertag in Jira. Erinnerungszeitpunkt, Planungsdatum und Arbeitsblock sind eigene Tagwerk-Daten. | Kein Zeitzonenversatz durch UTC-Mitternacht. Fehlende Planungsrechte in Jira betreffen die Änderung der Frist. Die lokale Einteilung bleibt möglich. |
| Estimate in Stunden oder Personentagen, Projektauswahl für das Zielfeld | Die ursprüngliche Zeitschätzung kommt in Sekunden und wird in Minuten zurückgeschrieben. Ein zusätzliches numerisches Schätzfeld eines ausgewählten Boards stammt aus dessen Konfiguration. | Story Points und andere Board-Zahlen werden separat angezeigt. Die App rechnet sie nicht in Stunden um. Bei der Bearbeitung gelten Feld-ID, numerisches Schema, aktuelle Board-Konfiguration und Schreibrechte des Vorgangs. |
| Projects eines Issues und Status je Platzierung | Ein Jira-Vorgang gehört zu einem Projekt. Board und Filter bilden Sichten darauf. Der Workflow gehört zum Vorgang. | Eine Bearbeitung wirkt in sämtlichen zutreffenden Sichten. Es gibt keinen zweiten, von Jira unabhängigen Status pro Board. |
| Neue Issues mit optionaler Project-Auswahl und Startstatus | Projekt, Typ und aktuelle Create-Metadaten. Die App kennt Pflichtfelder für Text, mehrzeiligen Text, Zahlen, Datum und einfache Auswahllisten zusätzlich zu den Standardfeldern. | Der Startstatus folgt dem Jira-Workflow. Nicht unterstützte Pflichtfelder werden benannt. Das Formular bietet dann den Wechsel zu Jira an. |
| Mehrere Personen, Assignable Users, Übergabe | Eine Zuweisung anhand der Account-ID, live aus den zulässigen Personen. Anzeige mit Namen, Gleichnamige erfordern eine eindeutige Auswahl in Jira. | Ein Filterwechsel ist keine Übergabe. Nur eine echte Abgabe einer gelisteten Aufgabe kann ihre künftigen Blöcke entfernen. |
| Epic-Label, übergeordnete Frist, Unteraufgaben | Hierarchiestufe, Elternschlüssel und Parent mit Frist. Der Editor kann den übergeordneten Vorgang ändern, soweit das Feld beschreibbar ist. | Bei Unteraufgaben ist der Parent erforderlich. Validierungen der jeweiligen Projekthierarchie bleiben bei Jira. |
| Erledigen, erneut öffnen und Rückgängig | Entscheidung nach Zielkategorie und verfügbaren Übergängen. Bei genau einem passenden Schritt ohne Pflichtangaben ist die direkte Aktion möglich. | Mehrere Wege zum selben Status bleiben im Editor getrennt. Ein Abschlussgrund wird nur als konkrete Option eines aktuell angebotenen Übergangs gesendet. |
| „Als nicht geplant schließen“ | Ein projektspezifischer Abbruch oder eine andere Resolution steht über den jeweiligen Workflow zur Verfügung. | Kein allgemeines DELETE und kein erfundener Abbruchstatus. Die bisherige GitHub-Aktion bleibt erhalten. |
| Zielspalten, Karten, Drag & Drop, Menü und VoiceOver | Board-Spalten werden aus Status-IDs zusammengesetzt. Bei Projekten, Filtern oder fehlender Konfiguration wird nach Status gruppiert. Die Karte kann zusätzlich Typ, Version, Labels, Parent, Zuständigkeit und Unteraufgaben zeigen. | Verschieben verlangt genau einen passenden Übergang und ein eindeutiges Ziel. Die App prüft die Version vor dem Übergang und liest den tatsächlichen Status danach. |
| Projektfortschritt, Zeit, Änderungen und Rückblick | Auch fremde und erledigte Vorgänge sind im Fortschritt sichtbar. Die persönliche Tages- und Wochenzählung verwendet Auflösungszeitpunkte aus Jira und entfernt Überschneidungen zwischen Sichten. | Ohne Auflösungszeitpunkt lässt sich ein Abschluss keinem Zeitraum sicher zuordnen. Das lokale Aktivitätsprotokoll bildet keine vollständige Jira-Historie ab. |
| Warten, Nachfassen, Blocker und Personen | Die gerichteten Standardverknüpfungen vom Typ „Blocks“ liefern sichtbare offene Abhängigkeiten. Manuelle Wartevermerke bleiben lokal. | Projektindividuell benannte Beziehungstypen werden nicht automatisch als Blockade gewertet. |
| Aufgabenkontext und bestätigte Aktionen | Projekt- und Typsuche, Vorgangssuche, Kommentare, verwandte Vorgänge, zulässige Personen, Erstellen, Zuweisung und Übergänge. Schreibaktionen werden einzeln bestätigt. | Verwandte Vorgänge und Kommentare werden bei Bedarf gelesen. Roh-IDs von Personen gehören nicht in die Antwort. Repository-Dateien, README, Codesuche und Pull Requests bleiben GitHub-Funktionen. |
| Offline, erneutes Laden, Konflikte und Workflow-Nachlauf | Getrennte Kontoverzeichnisse, veralteter Stand mit Zeitpunkt, aktiver Abruf nach Netzrückkehr, Vergleich des Änderungsmarkers und erneutes Lesen nach dem Schreiben. | Eine Versionsprüfung vor dem Schreiben ist keine atomare Sperre. Zwei Jira-Aufrufe für Felder und Übergang können teilweise gelingen. Die Meldung trennt Teilerfolg, unklaren Ausgang und bestätigte Neuanlage. |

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
- [Schätzfelder in Jira Software](https://developer.atlassian.com/cloud/jira/software/rest/api-group-issue/), [JQL-Felder und Parent](https://support.atlassian.com/jira-software-cloud/docs/jql-fields/), [Berechtigungen](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-permissions/) und [Prioritäten](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-priorities/)
- [JQL-Suche mit Seitentoken](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-search/), [Vorgänge, Metadaten und Übergänge](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/), [Kommentare](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-comments/), [zuweisbare Personen](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-user-search/)
