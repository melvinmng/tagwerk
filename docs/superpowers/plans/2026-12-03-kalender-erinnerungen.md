# Erinnerungen an Kalendereinträgen und Zeitblöcken (KE1–KE6) – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> **Status:** Stand 03.12.2026, nach den Entscheidungen des Nutzers vom selben Tag (KE1b, KE2a mit zwei zusätzlichen Vorgaben, KE3b, KE4b, KE5b, KE6b) und seiner Durchsicht dieses Plans am selben Tag: Annahmen A1, A3, A4 und A5 bestätigt, A2 geändert (das Glockensymbol wird gebaut, Strang D), die drei Folgen bestätigt. Nichts gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `c7ff835c` (Branch `feat/custom-calendar-reminders`). Alle Zeilenangaben wurden für diesen Plan im Quelltext nachgelesen; wo der Befund der Mockup-Datei nicht stimmte, steht das unter „Abweichungen vom Mockup-Befund“. Zwei Verhaltensfragen von EventKit sind nicht belegt und nur am Gerät zu klären (Task Z1); ebenso nicht gemessen ist, was das Mitlesen der Alarme je Termin kostet (Task D1, G8).

> **Issue:** [#358](https://github.com/melvinmng/tagwerk/issues/358). Jeder Pull Request dieses Plans nennt `Refs #358`; `Closes #358` steht nur im letzten (Strang D, Tasks D2–D3; siehe „Reihenfolge und Abhängigkeiten“).

**Goal:** Die Erinnerung eines Termins oder Zeitblocks ist im Detailblatt mit einer Zeile erreichbar und auf einer Unterseite einstellbar (KE1b); die Auswahl bietet zusätzlich „2 Stunden vorher“ und „2 Tage vorher“ (KE2a+); Zeitblöcke haben einen eigenen Standard, der beim Einplanen auf jedem Weg gesetzt wird (KE3b); Termine aus schreibgeschützten Kalendern und Einladungen bekommen Tagwerk-Mitteilungen innerhalb des bestehenden Kontingents (KE4b); „Duplizieren“ erbt die Hinweise, neu angelegte Blöcke bekommen den Standard (KE5b); die Vorschau einer Uhrzeit-Erinnerung nennt den Abstand, den der Kalender tatsächlich speichert (KE6b); Termine und Zeitblöcke mit eigener Erinnerung tragen in Stundenraster und Listen ein Glockensymbol (Strang D).

**Architecture:** Vier Stränge auf eigenen Branches. Regeln liegen als reine Funktionen in `TagwerkCore` (`ReminderChoices`, `ReminderKind`, `ReminderStoredDistance` (neu), `ReminderOverride`, `notificationPlanResult`), EventKit-Zugriffe in `RemindersKit` (`BlockDraft`, `EventKitGateway.createBlock`), die Oberfläche bleibt dünn: eine neue Unterseite `EventReminderPage` mit einem Modell `EventReminderModel`, das aus den vorhandenen Bausteinen `ReminderListModel` und `ReminderSelectionRows` besteht. Es entsteht kein neues SwiftData-Modell und kein neues Attribut: Der Standard „Zeitblöcke“ ist ein weiterer Schlüssel im vorhandenen JSON `reminderDefaultsData`, die Mitteilungsliste eines Termins ein weiterer Schlüsselraum (`event:`) im vorhandenen `ReminderOverrideRecord`. Für die Glocke bekommt der Wertetyp `CalendarEvent` ein Feld `alarms`, das `RemindersKit` beim Lesen füllt; es wird nirgends gespeichert. Ob eine Glocke erscheint, entscheidet eine reine Funktion in `TagwerkCore` (`EventReminderMark`).

**Tech Stack:** Swift 6, SwiftUI (iOS 27), SwiftData, EventKit, UserNotifications, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Grundlagen:** Mockups und Befund `docs/superpowers/mockups/2026-12-03-kalender-erinnerungen-mockups.html`; Entscheidungen des Nutzers vom 03.12.2026; Plan `2026-11-20-g1-planen-fokus-erinnerungen.md` (Strang E: ER1b–ER9b, deren Formregeln hier weiter gelten) und `2026-11-19-p4-reminders.md`. GitHub-Issue: #358 (https://github.com/melvinmng/tagwerk/issues/358).

**Nicht in diesem Plan:**
- KE1c (Schnellmenü am Eintrag), KE2c („Zuletzt verwendet“), KE5c (Hinweis gehört zur Aufgabe), KE6c (Tagwerk stellt die Uhrzeit nach).
- Tagwerk-Mitteilungen vor Zeitblöcken (mit Ruhezeiten oder „Fokus starten“): Zeitblöcke bleiben beim Kalenderhinweis (Annahme A1).
- Eine Glocke für die Deadline-Erinnerungen eines Deadline-Termins (Schlüsselraum `deadline:`): Die Glocke aus Strang D zählt bei Deadline-Terminen nur Kalenderhinweise (Offene Fragen 7).
- Eine Glocke in den Tageszellen der Monatsansicht und im zusammengefassten Block überlappender Termine (Begründung in Task D3).
- Dieselbe Abweichung „Uhrzeit angezeigt, Abstand gespeichert“ bei Apple-Erinnerungen mit Uhrzeit (Offene Fragen 3).

## Annahmen – vom Nutzer bestätigt (03.12.2026)

Der Nutzer hat den Plan am 03.12.2026 gesehen und alle Annahmen bestätigt, außer A2: Das Glockensymbol wird gebaut (Strang D). Die Spalte „Wenn anders“ bleibt als Begründung der Alternativen stehen; offen ist keine Zeile mehr.

| Nr. | Status | Frage | Entschieden (so geplant) | Begründung | Wenn anders |
|---|---|---|---|---|---|
| **A1** | bestätigt | Mechanismus der Erinnerung an Zeitblöcken | Kalenderhinweis (`EKAlarm`), wie bei Terminen | Kostet kein Mitteilungskontingent (44 Plätze für Aufgaben und Deadlines), wandert beim Verschieben mit, ist in Apple Kalender sichtbar; alle Mockup-Varianten setzen das voraus. Preis: Ruhezeiten und Fokus-Filter von Tagwerk gelten nicht. | Eigenes Vorhaben; B2–B4 blieben gültig, nur der Schreibweg in `createBlock` änderte sich. |
| **A2** | **geändert: wird gebaut** | Glockensymbol an Terminen und Zeitblöcken | Termine und Zeitblöcke mit eigener Erinnerung tragen in Stundenraster und Listen eine Glocke (Strang D, Tasks D1–D3). Regel: Termin mit mindestens einem Kalenderhinweis oder einer wirksamen Tagwerk-Terminliste; Zeitblock, dessen Hinweise vom Standard „Zeitblöcke“ abweichen. | Ursprüngliche Annahme war „keines in dieser Runde“, weil `CalendarEvent` keine Alarme trägt (`TagwerkCore/CalendarEvent.swift:4–28`). Der Nutzer will das Symbol; das Feld kommt in D1 dazu, gefüllt an der einzigen Stelle, die im Produktcode ein `CalendarEvent` baut (`EventKitGateway.swift:518–548`). | — |
| **A3** | bestätigt | Wortlaut der Zeile | Etikett „Erinnerungen“, Wert ist die Kurzform (`ReminderText.summary`, Subjekt `.event`: „Zum Beginn“, „15 Minuten vorher + 1 weitere“), ohne Hinweis „Keine“; kein Vorsatz „Standard ·“. Für Termine und Zeitblöcke gleich. | Entspricht der Deadline-Zeile heute (`EntrySheet.swift:242`) und dem Bild KE1b. Die Seite darunter benennt den Mechanismus („Hinweise im Kalender“, „Tagwerk-Mitteilungen“). | Nur Texte in A2/C3. |
| **A4** | bestätigt | Schreibzeitpunkt der Unterseite | Einmal beim Zurückgehen von der Unterseite zum Detailblatt. Serien fragen dann mit dem Dialog aus ER8b („Nur am …“ / „Ab … für alle folgenden“ / „Abbrechen“), der am Formular des Detailblatts hängt; „Abbrechen“ verwirft. Solange die Unterseite ungespeicherte Änderungen hat, lässt sich das Blatt nicht herunterziehen (`interactiveDismissDisabled`). | Ein Schreibzugriff statt eines je Tipp; die Serienfrage käme sonst bei jedem Häkchen. Die Sperre verhindert, dass Änderungen beim Wegwischen still verloren gehen oder ohne Serienfrage geschrieben werden. | Alternative „Sichern“-Knopf auf der Unterseite: A2 ändert nur den Auslöser (`commit` bleibt). |
| **A5** | bestätigt | Deadline-Zeile: Blatt oder Unterseite | Zieht auf dieselbe Unterseite um (Task A4, zuletzt, eigener Commit) | Sonst öffnet „Erinnerungen“ je nach Termin einmal eine Seite und einmal ein Blatt über dem Blatt (`EntrySheet.swift:191`), entgegen der Regel aus PR #202. Bis A4 gilt: Wo die Deadline-Zeile steht, erscheint die neue Zeile nicht zusätzlich. | A4 entfällt ersatzlos; der Rest ist unabhängig davon. |

Dazu drei **Folgen der Entscheidungen**; der Nutzer hat alle drei am 03.12.2026 bestätigt (jeweils „so lassen“):

1. **KE2a+ gilt für alle Arten.** `ReminderChoices.common` hat genau einen Aufrufer, `ReminderChoices.rows` (`ReminderChoices.swift:18`), und der wird über `ReminderListModel.choiceRows` (`ReminderListModel.swift:68`) von jeder Auswahl genutzt: Aufgaben-Editor, „Neue Aufgabe“, Deadline-Termine, Standard-Erinnerungen, „Termin bearbeiten“. „2 Stunden vorher“ und „2 Tage vorher“ erscheinen damit auch bei Aufgaben und Deadlines (sieben statt fünf Zeilen mit Uhrzeit, vier statt drei ohne). **Bestätigt: gewollt.** Eine Liste mit einer Bedeutung ist leichter zu lernen als zwei fast gleiche; der Sonderfall bräuchte einen Parameter `subject` durch `rows`, `choiceRows` und alle Aufrufer. Preis: In der größten Schriftstufe rutscht „Eigene …“ zwei Zeilen tiefer (Audit in B1).
2. **KE4b ohne eigenen Schalter.** Die Mitteilungen gewöhnlicher Termine hängen nicht am Schalter „Deadline-Termine“ (`SettingsView.swift:118`), sondern nur an der Mitteilungserlaubnis: Sie entstehen nur, wo der Nutzer an einem Termin selbst eine Liste gesetzt hat. **Bestätigt: kein neuer Schalter.**
3. **Deadline hat Vorrang.** Ist ein Termin als Deadline markiert oder liegt er in einem Deadline-Kalender und ist der Schalter „Deadline-Termine“ an, gelten seine Deadline-Erinnerungen; eine zuvor gesetzte Terminliste (`event:`) bleibt gespeichert, ruht aber. So entsteht nie eine doppelte Mitteilung unter derselben Kennung `tagwerk.event.<id>#n`. **Bestätigt.** Für die Glocke heißt das: Eine ruhende Terminliste zählt nicht (D2).

## Entscheidungen (Nutzer, 03.12.2026)

| Kürzel | Entschieden | Folge für die Umsetzung |
|---|---|---|
| KE1b | Zeile „Erinnerungen“ im Detailblatt für Termine und Zeitblöcke, Auswahl als Unterseite im Navigationsstapel | Neue Zeile in `EntrySheet` nach „Beginn/Dauer“; `EventReminderPage` als Seite (`navigationDestination`), kein Blatt auf Blatt; Serienfrage am Formular. „Termin bearbeiten“ behält seinen Abschnitt. |
| KE2a+ | Fünf Vorgaben und „Eigene …“, zusätzlich „2 Stunden vorher“ und „2 Tage vorher“; ganztägig zusätzlich „2 Tage vorher“ | `ReminderChoices.common`: mit Uhrzeit 0, 15 min, 1 h, 2 h, 1 Tag, 2 Tage, 1 Woche; ganztägig 0, 1, 2 Tage, 1 Woche. Gilt für alle Arten (Folge 1). |
| KE3b | Eigene Art „Zeitblöcke“ in den Standard-Erinnerungen, Vorgabe „Keine“, beim Einplanen gesetzt, alle Wege | `ReminderKind.timeBlock`; `BlockDraft.alarms`; ein Eingriff in `BlockPlanner.createBlock`. Sechste Zeile der Übersicht, Unterseite direkt die Auswahl (nur „mit Uhrzeit“). |
| KE4b | Schreibgeschützte Kalender und Einladungen: Tagwerk-Mitteilung statt Kalenderhinweis, zwei Abschnitte wie ER5b, Kontingent beachten | Schlüsselraum `event:` in `ReminderOverride`; dritter Eingang im Mitteilungsplan; zählt zu den 44 Plätzen „Aufgaben und Deadlines“, `NotificationBudget` bleibt unverändert. |
| KE5b | „Duplizieren“ erbt die Hinweise; neu angelegte Blöcke bekommen den Standard | `duplicateBlock` reicht die Alarme des Originals durch; alle übrigen Aufrufer von `createBlock` bekommen ohne Änderung den Standard. |
| KE6b | Vorschau nennt bei „N Tage vorher um HH:MM“ den gespeicherten Abstand | Satz unter der Vorschau in `ReminderOffsetPicker`, nur bei Kalenderhinweisen an Einträgen mit Uhrzeit. |
| A2 (Glocke) | Glockensymbol an Terminen und Zeitblöcken mit eigener Erinnerung, in Liste und Tagesraster, analog ER4b | `CalendarEvent.alarms` (gefüllt in `EventKitGateway.calendarEvent`), Regel `EventReminderMark`, Anzeige in `TimelineCanvas`, `TimelineLine` (Tagesliste, Woche), Ganztägig-Zeile, Tagesdetail des Monats, Gruppenliste, Suche. Strang D. |

## Global Constraints

- **Texte:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine neuen und geänderten Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`, sonst wird `app/test-all.sh` in der Stufe „string catalogs“ rot. Ändert ein Task einen deutschen Text, entfällt der alte Schlüssel in `en.json` und in `AuditAllowlist.swift`, falls er dort als Muster steht. Texte aus `TagwerkCore` und `RemindersKit` stehen im Katalog des jeweiligen Pakets (`Sources/<Paket>/Resources/Localizable.xcstrings`), Texte der App in `app/Tagwerk/Localizable.xcstrings`. Kataloge nie von Hand zusammenführen: Quelltext zusammenführen, Skripte neu laufen lassen.
- **Mitteilungskontingent:** `NotificationBudget` bleibt 44/17/1/2 (`NotificationBudget.swift:8–15`, `NotificationBudgetTests.swift:10–15`). Kein Task ändert eine dieser Zahlen oder einen Test, der sie nennt. Kalenderhinweise (KE1b, KE3b, KE5b) belegen keinen Platz. Tagwerk-Mitteilungen für Termine (KE4b) teilen sich die 44 Plätze mit Aufgaben und Deadlines über die vorhandene Grenze `rules.limit` und den rollierenden Plan (`NotificationScheduler.swift:150, 160–164`).
- **Gespeicherte Werte:** Kein neues SwiftData-Modell, kein neues Attribut, kein neues Feld in `AppSettings.swift` oder `BackupDTOs.swift` (Begründung unter „Abweichungen“ und in der Ausgangslage). Das neue Feld `CalendarEvent.alarms` (D1) ist ein gelesener Wert ohne Speicherung und fällt nicht darunter. Stellt ein Umsetzer fest, dass er dort doch ein Feld braucht: anhalten und die Hauptsitzung fragen; falls bestätigt, optional bzw. mit Standardwert und am Blockende anfügen. Gespeicherte Rohwerte (`ReminderKind`, Schlüssel `task:`, `deadline:`) werden nicht umbenannt. Sicherungen von vor diesem Plan müssen unverändert lesbar sein und sich wie vorher verhalten (Tests in B2 und C2).
- **Navigation:** Auswahlseiten öffnen als Seite im Navigationsstapel, nie als Blatt an einer Zeile oder einem Abschnitt (PR #202). Dialoge und `navigationDestination` hängen am Formular, nicht an einem Abschnitt (`EntrySheet.swift:180–184` erklärt, warum). Kein Blatt über einem Blatt.
- **Barrierefreiheit:** Neue Seiten laufen durch den Audit in Standardgröße und in AX5/dunkel. Ein neuer Eintrag in `AuditAllowlist.swift` nur mit Elementmuster, Bildschirmname und schriftlichem Grund im Eintrag und im Pull Request; keine Pauschalausnahme je Audit-Typ. Werte in Zeilen dürfen umbrechen, nicht abschneiden (`LabeledContent`). Auswahl nie nur über Farbe (Merkmal „ausgewählt“, `ReminderSelection.swift:70`).
- **Datenschutz:** Durch diesen Plan geht nichts Neues an Apple, GitHub oder ChatGPT. Tagwerk-Mitteilungen für Termine zeigen Titel und Beginn auf dem Sperrbildschirm, wie Deadline-Mitteilungen heute.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Commits im Stil `feat: …`/`fix: …`, ohne Hinweis auf KI, ohne Co-Authored-By. Branches ohne Präfix `claude/`.
- Neue Parameter haben Standardwerte; bestehende Aufrufer und Tests bleiben gültig.
- Höchstens drei Umsetzer gleichzeitig; Simulatoren nach dem Lauf löschen (`scripts/clean-test-env.sh`).
- **Issue #358:** Jeder Pull Request nennt im Text `Refs #358`. `Closes #358` steht ausschließlich im letzten Pull Request (D2–D3) und erst, wenn die Ergebnisse von Z1 dort eingetragen sind. Commit-Nachrichten nennen die Nummer nicht mit einem schließenden Schlüsselwort (`Closes`, `Fixes`, `Resolves`), sonst schließt der erste Merge das Issue.

**Testbefehle:**

- `FAST` = `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh` (alle Pakete, App-Tests, Katalogprüfung); nach jedem Task, erwartet `ALL TESTS PASSED`.
- `UI <Klassen>` = `TAGWERK_UI_ONLY="<Klassen>" app/test-all.sh` (nur die genannten UI-Testklassen, durch Leerzeichen getrennt); nach jedem Task, der einen Bildschirm ändert.
- `ALL` = `app/test-all.sh`; am Ende jedes Strangs und vor dem Merge.
- Einzelne Suite während der Arbeit: `cd app/Packages/<Paket> && swift test --filter <Suite>` für Pakete, die auf dem Mac laufen (Zuordnung `PACKAGE_TEST_PLATFORM` in `app/test-all.sh`).

## Abweichungen vom Mockup-Befund (nachgelesen)

| Mockup-Aussage | Stand im Code | Folge |
|---|---|---|
| Beim Arbeitstagwechsel ohne Mitverschieben werden Blöcke „gelöscht und neu angelegt“ (Z. 644, 742) | `PlanningModel.swift:644` und `:742` rufen nur `deleteFutureBlocks`; angelegt wird dort nichts. | Für KE5b ist an diesen Stellen nichts zu tun. Blöcke, die der Nutzer danach neu einplant, laufen über `createBlock` und bekommen den Standard. |
| Die Sicherung brauche eine Ergänzung für die neue Art (`BackupDTOs.swift` Z. 1540) | `reminderDefaultsData` wird als `Data?` unverändert durchgereicht (`BackupDTOs.swift:1540, 1543, 1649`); `ReminderOverrideBackup` kopiert `itemKey` als Text (`:1171–1200`). | Kein DTO-Feld nötig, nur Tests für den Hin- und Rückweg. |
| „Alle Wege laufen durch `BlockPlanner.createBlock`“ | Bestätigt. Aufrufer: `PlanningModel.swift:680, 855, 1582, 1688`, `AI/AIPlanner.swift:501`, `AI/AppTools.swift:349`. | Ein Eingriff genügt (B3). |
| KE6: „Zu einer Uhrzeit“ ist nur ungenau | Zusätzlich: Liegt die Uhrzeit **nach** dem Beginn (z. B. „Am Tag selbst um 18:00“ bei einem Termin um 10:00), schreibt `EventKitGateway.alarm(for:…)` (`:221–227`) einen Alarm nach dem Beginn. `AlarmMapping.offset` liest solche Alarme nicht zurück (`AlarmMapping.swift:18`), und `replaceAlarms` lässt sie stehen (`EventKitGateway.swift:482–483`): Der Hinweis wäre in Tagwerk weder sichtbar noch löschbar. Aus dem Lesen abgeleitet, nicht ausgeführt. | A3 sperrt „Hinzufügen“ in diesem Fall mit Begründung (kleiner Zusatz zu KE6b; Offene Fragen 2). |

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/Tagwerk/` bzw. `app/Packages/<Paket>/Sources/<Paket>/`.

| Stelle | Ist |
|---|---|
| `Planning/EntrySheet.swift:36, 146` | Das Detailblatt hat einen `NavigationStack` und bereits Unterseiten („Mit Aufgabe verknüpfen …“ als `NavigationLink`). |
| `EntrySheet.swift:90–103, 105–113` | Abschnitt „Beginn/Dauer“ nur für Termine mit Uhrzeit; danach „Zählt als“. Dazwischen steht nichts. |
| `EntrySheet.swift:117–119, 238–250, 191` | Zeile „Erinnerungen“ nur, wenn `deadlineCalendarNotifications` an ist und der Termin Deadline ist; sie öffnet `DeadlineReminderSheet` als Blatt über dem Blatt. |
| `EntrySheet.swift:170–172, 326–330` | „Bearbeiten …“ nur bei `isEditable && !isInvitation`; Sperrgrund als Fußtext. |
| `EntrySheet.swift:183–209` | Blätter und Dialoge hängen über `eventPresentations` am Formular. |
| `Planning/EventEditSheet.swift:28–34, 66–73, 124–128` | „Termin bearbeiten“ lädt die Alarme über `model.alarms(ofEvent:)`, zeigt `ReminderSelectionRows` unter „Hinweise im Kalender“ und schreibt sie nur, wenn sich die Liste geändert hat. Neue Termine starten mit dem Standard `.event`. |
| `EventEditSheet.swift:88, 93–96` | Serienfrage „Dieser Termin wiederholt sich“ beim Sichern. |
| `TagwerkCore/ReminderChoices.swift:6–12, 17–24` | Vorgaben mit Uhrzeit 0, 15 min, 1 h, 1 Tag, 1 Woche; ganztägig 0, 1 Tag, 1 Woche. `rows` ergänzt gesetzte eigene Abstände. |
| `TagwerkCore/ReminderDefaults.swift:5–9, 44–52, 64–66` | Fünf Arten (`event, appleReminder, githubIssue, localTask, deadline`). Beim Lesen werden unbekannte Schlüssel übergangen (`compactMap`, Z. 46): Eine ältere App liest Daten mit einer neuen Art ohne Fehler, verliert die Art aber beim nächsten Schreiben. Fehlt ein Schlüssel, liefert `offsets(for:)` die leere Liste. |
| `TagwerkCore/ReminderText.swift:8–17` | `ReminderKind.subject` als vollständige `switch`-Anweisung; eine neue Art bricht den Build, bis sie zugeordnet ist. |
| `Reminders/ReminderDefaultsModel.swift:17, 39–56`, `Settings/ReminderDefaultsView.swift:15–25, 49–56, 66–74` | `slots` entsteht aus `ReminderKind.allCases` mal zwei; die Übersicht listet `allCases` in Deklarationsreihenfolge; jede Art öffnet eine Zwischenseite „Mit Uhrzeit / Ganztägig“. Test `ReminderDefaultsModelTests.swift:85–94` erwartet neun übrige Listen. |
| `RemindersKit/CalendarStore.swift:5–17, 36, 83–89` | `BlockDraft` ohne Alarme. `EventDraft.alarms == nil` lässt Alarme stehen; `moveBlock` baut den Entwurf aus dem Termin (`alarms == nil`): Verschieben behält die Hinweise. |
| `RemindersKit/EventKitGateway.swift:397–410, 468–491` | `createBlock` setzt Titel, Zeit, URL, Notiz, keine Alarme. `replaceAlarms` ist privat und schreibt eine Liste über `alarm(for:anchor:isAllDay:calendar:)`. |
| `RemindersKit/EventKitGateway.swift:439–443, 538–539`, `CalendarStore.swift:117–121` | `updateEvent` lehnt schreibgeschützte Termine und Einladungen ab (`checkEditable`). `isInvitation` = hat Teilnehmende und der Organisator ist nicht der Nutzer; `isEditable` = Kalender erlaubt Änderungen. Ob EventKit einen Alarm an einer Einladung speichern würde, ist nicht belegt (Z1). |
| `RemindersKit/AlarmMapping.swift:15–19, 34–39` | Für Einträge mit Uhrzeit wird nur der Abstand zum Beginn gespeichert und als größte ganze Einheit zurückgelesen (`ReminderOffset.largestUnit`): „1 Tag vorher um 18:00“ an einem Termin um 10:00 wird „16 Stunden vorher“. |
| `Planning/BlockPlanner.swift:14, 37–46` | `createBlock(for:start:minutes:)` ist der einzige Ort, der `store.createBlock` ruft; `settings` ist dort vorhanden. |
| `Planning/PlanningModel.swift:1684–1694` | `duplicateBlock` ruft `blocks.createBlock` ohne Bezug auf die Alarme des Originals. |
| `Planning/PlanningModel.swift:1766, 1818–1822` | `alarms(ofEvent:)` und `updateEventReportingErrors` (wirft, statt `lastError` zu setzen) sind vorhanden. |
| `Reminders/ReminderOffsetPicker.swift:20–27, 43–52, 79` | „Zu einer Uhrzeit“ für jede Art; die Vorschau kennt weder den Beginn des Eintrags noch den Mechanismus. Einziger Aufrufer: `ReminderSelection.swift:73–77`. |
| `TagwerkCore/ReminderOverride.swift:38–41`, `Reminders/ReminderOverrideRecord.swift:11–12` | Schlüssel `task:<key>` und `deadline:<Serie>`; der Datensatz speichert den Schlüssel als Text ohne feste Liste erlaubter Präfixe. |
| `Reminders/DeadlineReminderModel.swift:39–46, 75–77, 90–127`, `DeadlineReminderSheet.swift:25–56, 70–84` | Zwei Listen (Tagwerk-Mitteilungen, Kalenderhinweise), Kalenderhinweise bei schreibgeschützten Terminen nur lesbar mit Grund; Speichern je Vorkommen (`.occurrence`) oder ab einem Tag (`.seriesFrom`); „Sichern“/„Abbrechen“ in der Leiste, Serienfrage mit `ReminderReachText`. |
| `TagwerkCore/NotificationPlan.swift:25, 34–36, 129–130, 172–189, 227–236` | Der Plan kennt Aufgaben und `deadlineEvents`; Kennung `tagwerk.event.<id>#n`, im Kontingent gezählt (`isBudgeted`); der Text beginnt immer mit „Deadline …“. |
| `Notifications/NotificationScheduler.swift:23, 129–134, 145–153, 203–212`, `App/AppEnvironment.swift:345–352, 1147–1157` | Liest Deadline-Termine 60 Tage voraus aus den Deadline-Kalendern und den Kalendern markierter Termine; ohne Kalenderzugriff bleiben anstehende Termin-Mitteilungen stehen (Z. 132). Eine Änderung an den Listen stößt über `reminderOverrides.revision` einen neuen Lauf an. |
| `App/DemoData.swift:302, 320–341`, `App/UITestMode.swift:20–34` | Die UI-Tests laufen gegen echtes EventKit im Simulator mit angelegten Demo-Kalendern; alle sind schreibbar. Einen schreibgeschützten Kalender kann die App nicht anlegen. |
| `TagwerkCore/CalendarEvent.swift:4–28`, `RemindersKit/EventKitGateway.swift:518–548` | `CalendarEvent` (`Hashable`) trägt keine Alarme. Im Produktcode baut genau eine Stelle ein `CalendarEvent`: `EventKitGateway.calendarEvent(_:)` (einziger Treffer von `CalendarEvent(` außerhalb der Tests, Z. 521); alle Lesewege (`events(in:)` Z. 362–371, `event(id:)` Z. 373–375, die Rückgaben von `createBlock`, `createEvent`, `updateEvent`) laufen darüber. |
| `EKCalendarItem.h:91` (iOS-SDK), `EventKitGateway.swift:208–219, 455–458` | `EKEvent` erbt `hasAlarms` (`BOOL`, nur lesbar). `offsets(of:anchor:isAllDay:)` übersetzt `event.alarms` in die Liste, die Tagwerk zeigen kann (ohne Ortsalarme, ohne Alarme nach dem Beginn); `alarms(ofEvent:)` nutzt sie je Termin. Was `hasAlarms` und `alarms` je Termin beim Lesen eines ganzen Monats kosten, ist nicht gemessen (D1, G8). Kein Test im Repository baut einen `EKEvent` oder `EKAlarm` (Suche in `RemindersKitTests` und `TagwerkTests` ohne Treffer). |
| `TagwerkCore/ReminderOverride.swift:75–100`, `Tasks/TaskRow.swift:52–59, 139–145`, `Tasks/TaskListModel.swift:77–78, 164–171`, `App/AppEnvironment.swift:344` | Vorbild ER4b: `ReminderMark.of(task:overrides:defaults:)` liefert nichts, solange der Standard gilt, `.custom(count:)` für eine eigene Liste, `.none` für eine eigene leere; die Zeile zeigt `bell.fill` mit Anzahl bzw. `bell.slash`, VoiceOver „1 eigene Erinnerung“ / „keine Erinnerungen“. Die Eingaben kommen über eine nachträglich gesetzte Closure (`reminderMarkInputs`). |
| `Planning/TimelineCanvas.swift:71, 338–400, 583–624` | Block im Stundenraster: Titelzeile (`HStack` aus Auswahlhaken und Titel, zwei Zeilen), darunter eine Zeile Zeit plus Textmarken (`EntryStyle.suffix`: „Frei“, „🔒“, „Einladung“, „↻“), eine Zeile, die abschneidet. Die Karte ist für VoiceOver ein Element (`children: .combine`). Spalten unter 150 pt gelten als schmal (`narrowColumnWidth`). Zeitblock heißt hier `taskID != nil && model.canEditAsBlock(event)` (Z. 602). |
| `Planning/TimelineLine.swift:6–39, 82–119, 122–153` | `TimelineLine` (Zeit, Farbbalken, Titel, Detailzeile als `String`, `children: .combine`) ist die gemeinsame Zeile von `EventEntryRow` und `BlockEntryRow`. Diese beiden nutzt die Tagesliste (`DayView.swift:210–219`), die Woche (`WeekView.swift:145–156`) und die Vorschau der Nachbarseite (`DayPagePreview.swift:71–82`). |
| `Planning/DayView.swift:125–140`, `WeekView.swift:132–141` | Ganztägige Termine: im Tag als Kapseln mit dem Titel in einer waagerecht rollenden Zeile, in der Woche als `TimelineLine` ohne Zeit. |
| `Planning/MonthView.swift:113–141, 166–177` | Die Tageszelle des Monats zeigt Tageszahl, Kapazitätsbalken und höchstens ein 8-pt-Symbol für KI-Vorschläge; Termine zeigt sie nicht. Erst das Tagesdetail unter dem Raster listet Termine (Zeit, Titel, eine Zeile). |
| `Planning/CollapsedGroupBlock.swift:21–76, 102–134` | Der zusammengefasste Block überlappender Termine zeigt nur Anzahl, Zeit und Titel (keine Marken, VoiceOver-Text aus den Titeln); die Liste dahinter zeigt je Zeile Zeit und `suffix`. |
| `Search/SearchRows.swift:19–70, 83` | Die Suche zeigt Termine mit Datum, Titel, Kalender, Ort; Aufgabenzeilen tragen dort bereits die Erinnerungsmarke. |
| `TagwerkUITests/AuditAllowlist.swift:26, 31–33, 238` | Die Ausnahmen des Stundenrasters gelten nur für die Bildschirmnamen in `gridScreens` und für die Texte in `gridCellLabels`. Ein Audit unter einem neuen Bildschirmnamen meldet die dort bereits begründeten Befunde erneut. |
| `App/AppEnvironment.swift:1147–1157`, `Reminders/ReminderOverrideStore.swift:8–13` | `ReminderOverrideStore` ist `@Observable` und zählt jede Änderung in `revision`; der Mitteilungsplan beobachtet den Zähler. `PlanningModel` kennt den Store nicht (`PlanningModel.swift:225–229`). |

## Review Focus

1. **Nichts ändert sich ohne Zutun.** Mit dem Standard „Zeitblöcke“ = „Keine“ (Vorgabe, auch nach Wiederherstellen einer alten Sicherung) entsteht jeder Block wie heute ohne Hinweis. Öffnen und Schließen der neuen Unterseite ohne Tipp schreibt nichts in den Kalender und stellt keine Serienfrage. → A1, B2, B3.
2. **Kontingent (KE4b).** `NotificationBudget` und seine Tests sind unverändert. Termin-Mitteilungen zählen in `rules.limit` mit; bei mehr Wünschen als Plätzen gewinnen die frühesten, der Rest folgt über `nextRefill`. Ein Termin ohne eigene Liste erzeugt nie eine Mitteilung. → C1, C2.
3. **Keine doppelte Mitteilung.** Ein Termin, der zugleich Deadline ist, wird einmal geplant (als Deadline). Kennungen kollidieren nicht. → C1 (`eventReminder_ofADeadline_isPlannedOnceAsDeadline`).
4. **Alle Wege, ein Eingriff (KE3b, KE5b).** Der Standard wird in `BlockPlanner.createBlock` gesetzt, an keiner zweiten Stelle; die sechs Aufrufer bleiben unverändert bis auf `duplicateBlock`. Eine Kopie eines Blocks ohne Hinweis bleibt ohne Hinweis, auch wenn ein Standard gesetzt ist. Verschieben behält die Hinweise (Regressionstest). → B3, B4.
5. **Rückwärtskompatibel.** Daten und Sicherungen ohne `timeBlock` und ohne `event:`-Listen lesen sich unverändert; die bestehenden Rohwerte von `ReminderKind` sind nicht angefasst; keine Änderung an `AppSettings.swift` und `BackupDTOs.swift`. → B2, C2.
6. **Serien.** Beim Zurückgehen mit Änderungen fragt ein Serientermin genau einmal; „Abbrechen“ verwirft; „Nur am …“ schreibt `.thisEvent`, „Ab … für alle folgenden“ `.futureEvents`. Das Blatt lässt sich mit offenen Änderungen nicht wegwischen. → A2.
7. **KE2a+ ist bewusst global.** Kein Aufrufer bekommt eine eigene Vorgabenliste; die Tests der Aufgaben- und Deadline-Auswahl sind auf sieben bzw. vier Zeilen angepasst, nicht umgangen. → B1.
8. **KE6b nur, wo es stimmt.** Der Satz erscheint ausschließlich bei Kalenderhinweisen an Einträgen mit Uhrzeit; nie bei Tagwerk-Mitteilungen (dort bleibt die Uhrzeit erhalten, `ReminderOffset.fireDate`), nie ganztägig. → A3.
9. **Audit ohne stille Ausnahme.** Neue Bildschirme sind im Audit; jeder neue Allowlist-Eintrag hat Muster, Bildschirm und Grund. → A2, B2, C3.
10. **Gerätetests mit Rückfall.** Doppelter Standardhinweis von iOS und Alarme an Einladungen haben je einen Prüfablauf und einen benannten Rückfall; die Lesezeit mit Alarmen ist am Gerät gemessen; das Ergebnis steht im Pull Request. → Z1.
11. **Glocke: eine Regel, ein Ort.** Ob ein Eintrag eine Glocke trägt, entscheidet allein `EventReminderMark.of` (TagwerkCore); keine Ansicht prüft `event.alarms` selbst. Termin: Glocke ab einem Kalenderhinweis oder einer wirksamen Tagwerk-Terminliste, unabhängig vom Standard „Kalendertermine“. Zeitblock: keine Marke, solange seine Hinweise dem Standard „Zeitblöcke“ entsprechen; Glocke bei abweichender Liste; durchgestrichene Glocke bei leerer Liste trotz gesetztem Standard. Eine ruhende Terminliste (Deadline hat Vorrang) zählt nicht. → D2.
12. **Glocke: ein Lesepfad.** `CalendarEvent.alarms` wird nur in `EventKitGateway.calendarEvent(_:)` gefüllt, mit derselben Übersetzung wie `alarms(ofEvent:)` (`offsets(of:anchor:isAllDay:)`); `event.alarms` wird nur gelesen, wenn `event.hasAlarms` wahr ist. Die Bearbeitung (Strang A) liest weiter frisch über `alarms(ofEvent:)`. Kein Zugriff auf den Kalender oder auf SwiftData beim Zeichnen eines Eintrags. → D1, D2.
13. **Glocke: nie nur sichtbar.** Jede Stelle, die das Symbol zeigt, nennt es VoiceOver als Text mit Anzahl; wo das Symbol aus Platzgründen entfällt (schmale Spalte), bleibt der Text. Das Symbol skaliert mit der Schrift, ist ein Formzeichen (keine reine Farbinformation) und steht im Raster in der Farbe des Titels. Der Audit läuft auf einem Zustand mit Glocke; die Erweiterung von `gridScreens` ist im Pull Request begründet. → D3.

## Stränge, Branches und Dateien

| Strang | Branch | Tasks | Dateien (ändern; **neu** fett) |
|---|---|---|---|
| **A** Zugang und Vorschau (KE1b, KE6b, A5) | `feat/ke-entry-reminders` (A1–A3), `feat/ke-deadline-row-page` (A4) | A1–A4 | **`Reminders/EventReminderModel.swift`**, **`Reminders/EventReminderPage.swift`**, `Planning/EntrySheet.swift`, **`TagwerkCore/ReminderStoredDistance.swift`**, `Reminders/ReminderOffsetPicker.swift`, `Reminders/ReminderSelection.swift`, `Planning/EventEditSheet.swift:67–68`, `Reminders/DeadlineReminderSheet.swift` (A3: ein Parameter; A4: Umzug), **`TagwerkUITests/EventReminderUITests.swift`**, `AuditAllowlist.swift`, `ui-test-durations.txt` |
| **B** Vorgaben und Zeitblöcke (KE2a+, KE3b, KE5b) | `feat/ke-time-block-defaults` | B1–B4 | `TagwerkCore/ReminderChoices.swift`, `ReminderDefaults.swift`, `ReminderText.swift:8–17`, `Reminders/ReminderDefaultsModel.swift`, `Settings/ReminderDefaultsView.swift`, `Settings/SettingsSearchIndex.swift:157`, `RemindersKit/CalendarStore.swift:5–17`, `EventKitGateway.swift:397–410`, `TagwerkTests/Fakes/FakeCalendarStore.swift:34–41`, `Planning/BlockPlanner.swift:35–46`, `Planning/PlanningModel.swift:1684–1694`, **`TagwerkUITests/ReminderDefaultsUITests.swift`**, `AuditAllowlist.swift`, `ui-test-durations.txt` |
| **C** Schreibgeschützte Termine (KE4b) | `feat/ke-readonly-event-notifications` (C1–C2), `feat/ke-readonly-event-page` (C3) | C1–C3 | `TagwerkCore/ReminderOverride.swift:37–42`, `NotificationPlan.swift`, `Notifications/NotificationScheduler.swift`, `App/AppEnvironment.swift:345–352`, **`Reminders/EventNotificationModel.swift`**, `Reminders/DeadlineReminderModel.swift` (nur falls die Schreiblogik geteilt wird); C3: `Reminders/EventReminderPage.swift`, `EventReminderModel.swift`, `Planning/EntrySheet.swift`, `App/DemoData.swift`, `App/UITestMode.swift`, `TagwerkUITests/EventReminderUITests.swift` |
| **D** Glockensymbol (A2) | `feat/ke-event-alarm-field` (D1), `feat/ke-reminder-bell` (D2–D3) | D1–D3 | D1: `TagwerkCore/CalendarEvent.swift`, `RemindersKit/EventKitGateway.swift:518–548`, `TagwerkTests/Fakes/FakeCalendarStore.swift:18–24`; D2: **`TagwerkCore/EventReminderMark.swift`**, **`Planning/PlanningModel+ReminderMarks.swift`**, `Planning/PlanningModel.swift` (eine gespeicherte Eigenschaft bei Z. 209, eine Zeile in `reload()` Z. 308–335), `App/AppEnvironment.swift:344` (eine Zeile danach) und `:1147–1157`; D3: **`Planning/EventReminderMarkView.swift`**, `Planning/TimelineCanvas.swift:303–320, 338–400`, `Planning/TimelineLine.swift`, `Planning/CollapsedGroupBlock.swift:5–15, 113–125`, `Planning/DayView.swift:125–140`, `Planning/WeekView.swift:132–141`, `Planning/MonthView.swift:166–177`, `Search/SearchRows.swift:19–70`, **`TagwerkUITests/EventReminderMarkUITests.swift`**, `AuditAllowlist.swift:26`, `ui-test-durations.txt` |

**Gemeinsam berührte Dateien und Konfliktregeln:**

| Datei | Stränge | Regel |
|---|---|---|
| `Planning/EntrySheet.swift` | A (Zeile, `navigationDestination`, Serienfrage), C3 (Bedingung und Kurzform für schreibgeschützte Termine), A4 (Deadline-Zeile) | **A besitzt die Datei.** C3 beginnt erst, wenn A2 auf `main` ist; A4 erst nach C3. B fasst die Datei nicht an. |
| `Reminders/EventReminderPage.swift`, `EventReminderModel.swift` | A (legt an), C3 (zweiter Abschnitt), A4 (Deadline-Fall) | wie oben. A2 legt die Seite so an, dass ein zweiter Abschnitt ein zusätzlicher `Section`-Block ist (kein Umbau). |
| `TagwerkCore/ReminderDefaults.swift`, `ReminderText.swift` | nur B | A und C fügen keine Art hinzu; C nutzt für Termin-Mitteilungen **keine** Art (es gibt keinen Standard), der Text der Mitteilung steht in `NotificationPlan.swift`. |
| `TagwerkCore/ReminderOverride.swift` | nur C (eine Funktion nach Zeile 41) | — |
| `Reminders/ReminderSelection.swift`, `ReminderOffsetPicker.swift` | A (A3: Parameter `calendarAlarmStart`), B (B2: höchstens der Titel der Seite, Z. 105) | Verschiedene Zeilen. B ändert die Zeilen der Auswahl nur über `ReminderChoices`, nicht in der View. Wer zuletzt merged, übernimmt beide Parameter. |
| `Persistence/AppSettings.swift`, `Backup/BackupDTOs.swift` | keiner | Nicht anfassen (Global Constraints). Die Backup-Tests bekommen je einen Test von B und C: am Dateiende anfügen, der zweite Merge löst Nachbarzeilen. |
| `Planning/PlanningModel.swift` | B (`duplicateBlock`, Z. 1684–1694); A und C nur lesend (`alarms(ofEvent:)`, `updateEventReportingErrors`); C3 gegebenenfalls die Testhilfe im Ladepfad | A fügt dort keine Funktion hinzu; C3 läuft nach dem Merge von B. |
| `TagwerkTests/Fakes/FakeCalendarStore.swift` | B (`createBlock` merkt Alarme); A und C nutzen `alarmsByEvent` wie vorhanden | — |
| `TagwerkUITests/AuditAllowlist.swift`, `ui-test-durations.txt`, `nightly-only.txt` | alle | Einträge am Ende des jeweiligen Blocks anfügen; Konflikte sind Nachbarzeilen. D3 ergänzt als einziger Strang die Liste `gridScreens` (Z. 26) um seine Bildschirmnamen. Neue Klassen bekommen eine Dauer in `ui-test-durations.txt` (Verteilung der Shards über `scripts/ui-test-shards.py`). |
| `TagwerkUITests/EventReminderUITests.swift` | A (legt an), C3 (ein Test), A4 (ein Test) | C3 nach A2. B und D haben je eine eigene Klasse, damit parallel laufende Stränge keine Testdatei teilen. |
| Kataloge, `scripts/translations/en.json` | alle | nach jedem Rebase `sync-strings.sh` und `apply-translations.py` neu laufen lassen, nie von Hand zusammenführen. |
| `RemindersKit/EventKitGateway.swift` | B (B3: `createBlock`, Z. 397–410), D (D1: `calendarEvent`, Z. 518–548) | Verschiedene Funktionen. **D1 beginnt erst, wenn B auf `main` ist.** |
| `TagwerkTests/Fakes/FakeCalendarStore.swift` | B (B3: `createBlock`, Z. 34–41), D (D1: `events(in:)`, `event(id:)`, Z. 18–24) | wie oben; D1 nach dem Merge von B. D1 liest `alarmsByEvent`, das B3 beim Anlegen eines Blocks füllt. |
| `TagwerkCore/CalendarEvent.swift` | nur D (D1) | A, B und C lesen den Typ nur. Das neue Feld hat den Standardwert `[]`; kein bestehender Aufruf von `CalendarEvent(…)` ändert sich. |
| `Planning/PlanningModel.swift` (Ergänzung zur Zeile oben) | B (`duplicateBlock`), C3 (gegebenenfalls Testhilfe im Ladepfad), D (D2: eine Eigenschaft, eine Zeile in `reload()`) | C3 und D2 können beide den Ladepfad berühren: **D2 beginnt erst, wenn C3 auf `main` ist.** Alles Weitere von D2 steht in der neuen Datei `PlanningModel+ReminderMarks.swift` (Muster `PlanningModel+Travel.swift`). |
| `App/AppEnvironment.swift` | C (C2: Z. 345–352), D (D2: eine Zeile nach Z. 344, Beobachter Z. 1147–1157) | Nachbarzeilen: D2 nach dem Merge von C1–C2 (durch die Regel zu C3 ohnehin erfüllt). |
| `Planning/TimelineCanvas.swift`, `TimelineLine.swift`, `CollapsedGroupBlock.swift`, `DayView.swift`, `WeekView.swift`, `MonthView.swift`, `Search/SearchRows.swift` | nur D (D3) | A, B und C fassen diese Dateien nicht an. D fasst umgekehrt `EntrySheet.swift`, `EventReminderPage.swift`, `EventReminderModel.swift`, `DeadlineReminderSheet.swift`, `DemoData.swift`, `UITestMode.swift` und `EventReminderUITests.swift` **nicht** an; deshalb darf D2–D3 neben A4 laufen. |
| `TagwerkUITests/EventReminderMarkUITests.swift` | nur D (legt an) | Eigene Klasse, damit D3 keine Testdatei mit A4 teilt. Die Tests bedienen die Zeile „Erinnerungen“ aus A2 und setzen deren Merge voraus. |

## Reihenfolge und Abhängigkeiten

```
Welle 1 (drei Umsetzer):
A Zugang:        A1 ─► A2 ─► A3
B Zeitblöcke:    B1 ─► B2 ─► B3 ─► B4
C Mitteilungen:  C1 ─► C2

Welle 2 (zwei Umsetzer, nach Merge von A1–A3, B und C1–C2):
Umsetzer 1:      C3 (Seite für schreibgeschützte Termine)
Umsetzer 2:      D1 (Feld CalendarEvent.alarms; teilt keine Datei mit C3)

Welle 3 (zwei Umsetzer, nach Merge von C3 und D1):
Umsetzer 1:      A4 (Deadline-Zeile zieht um)
Umsetzer 2:      D2 ─► D3 (Regel, dann Anzeige; teilt keine Quelldatei mit A4)

Abschluss:       Z1 (Geräteprüfung; G1 kann vorgezogen werden, sobald B3 auf einem Gerät läuft;
                 G7 und G8 brauchen D3 bzw. D1)
```

- **Merge-Reihenfolge:** B, A (A1–A3), C (C1–C2), dann C3, D1, A4 und zuletzt D (D2–D3). Jeder Strang ist ein Pull Request; C3, D1 und A4 je ein eigener kleiner. Jeder nennt `Refs #358`; nur der letzte (D2–D3) trägt `Closes #358`. Verschiebt sich die Reihenfolge am Ende (A4 nach D2–D3), wandert `Closes #358` in den dann letzten Pull Request.
- B hängt an nichts aus A oder C. C1–C2 haben keine Oberfläche und sind ohne C3 wirkungslos (kein Termin hat eine Liste), also gefahrlos vorab zu mergen.
- **Warum D nicht in Welle 1 läuft:** D1 ändert `EventKitGateway.swift` und `FakeCalendarStore.swift` (beide in B3), D2 braucht `ReminderKind.timeBlock` (B2) und `ReminderOverride.key(eventSeries:)` (C1), D3 bedient im UI-Test die Zeile aus A2. Welle 1 ist mit drei Umsetzern ohnehin voll.
- **Warum D1 vor D2–D3 getrennt merged wird:** D1 ist ohne Anzeige verhaltensgleich zu heute (ein gelesenes Feld mehr) und klein zu prüfen; die Messung der Lesezeit (D1, Step 4) liegt damit vor, bevor die Anzeige darauf aufbaut. D2 wartet auf C3, weil beide den Ladepfad in `PlanningModel.swift` berühren können.
- D2–D3 und A4 laufen in Welle 3 nebeneinander: keine gemeinsame Quelldatei; gemeinsam sind nur `AuditAllowlist.swift`, `ui-test-durations.txt` und die Kataloge (Regeln oben). Wer zuletzt merged, rebased und lässt die Katalogskripte neu laufen.
- UI-Tests: je Commit `FAST` und die berührte UI-Klasse, `ALL` am Strangende und vor dem Merge.

---

## Strang A: Zugang und Vorschau

### Task A1: Modell der Kalenderhinweise eines Termins (KE1b, Regelteil)

**Files:**
- Create: `app/Tagwerk/Reminders/EventReminderModel.swift`
- Test: neu `app/TagwerkTests/EventReminderModelTests.swift` (mit `FakeCalendarStore`)

**Interfaces (Produces):**

```swift
/// The calendar alarms of one event or time block as the detail sheet edits them: loaded once, changed on the
/// selection page, written once when the page is left.
@MainActor
@Observable
final class EventReminderModel {
    /// The alarms of the calendar event; a list without a default behind it.
    let calendarAlarms: ReminderListModel

    init(event: CalendarEvent, alarms: [ReminderOffset])

    /// Whether the alarms can be changed: not for read-only calendars and invitations.
    var canEditCalendarAlarms: Bool { get }
    var hasChanges: Bool { get }
    /// A repeating event with changes asks for the reach before it is written.
    var asksReach: Bool { get }
    /// The row of the detail sheet: "Keine", "15 Minuten vorher", "15 Minuten vorher + 1 weitere".
    func rowSummary(calendar: Calendar, locale: Locale) -> String
    /// Writes the alarms when they changed and takes the written list as the new starting point.
    func commit(span: EventSpan, write: (_ alarms: [ReminderOffset], _ span: EventSpan) async throws -> Void) async throws
    /// Puts the list back to what was loaded or last written.
    func discard()
}
```

- Geschrieben wird über denselben Weg wie in `DeadlineReminderSheet.swift:98–102` (`EventDraft(event)` mit `alarms`, `updateEventReportingErrors`); `commit` ohne Änderung ruft `write` nicht.
- `ReminderListModel` hat kein „zurücksetzen“; `discard` nutzt `setList` (`ReminderListModel.swift:82–85`).

- [ ] **Step 1: Tests schreiben.** `openingAndClosing_writesNothing`, `toggle_marksAChange`, `commit_writesTheListOnce_withTheSpan`, `commit_twice_writesOnlyTheFirstTime`, `commit_failure_keepsTheChangeForARetry`, `discard_restoresTheLoadedList`, `asksReach_onlyForARepeatingEventWithChanges`, `readOnlyEvent_cannotEdit`, `invitation_cannotEdit`, `rowSummary_none_one_several` („Keine“, „Zum Beginn“, „15 Minuten vorher + 1 weitere“).
- [ ] **Step 2:** `FAST` läuft rot (Typ fehlt).
- [ ] **Step 3:** Modell umsetzen.
- [ ] **Step 4:** `FAST` grün.
- [ ] **Step 5:** Commit `feat: add the edit state for the calendar alerts of an event`.

### Task A2: Zeile „Erinnerungen“ und Unterseite im Detailblatt (KE1b)

**Files:**
- Create: `app/Tagwerk/Reminders/EventReminderPage.swift`, `app/TagwerkUITests/EventReminderUITests.swift`
- Modify: `app/Tagwerk/Planning/EntrySheet.swift` (Zustand Z. 14–21, Zeile nach Z. 103, `eventPresentations` Z. 183–209), `TagwerkUITests/ui-test-durations.txt`, bei Bedarf `AuditAllowlist.swift`

Verhalten:
- **Zeile:** eigener Abschnitt zwischen „Beginn/Dauer“ und „Zählt als“ (bei ganztägigen Terminen nach dem Kopf): `LabeledContent` mit dem Etikett „Erinnerungen“, Kurzform und Pfeil, als Knopf, der `showingReminders = true` setzt (Aufbau wie `EntrySheet.swift:241–249`). Sichtbar für Termine und Zeitblöcke mit `isEditable && !isInvitation`, **nicht**, solange die Deadline-Zeile erscheint (Bedingung aus `EntrySheet.swift:117`; fällt mit A4 weg), nicht für die Mittagspause. Schreibgeschützte Termine und Einladungen bleiben bis C3 ohne Zeile.
- **Laden:** Das Modell entsteht in `.task(id: event.id)` aus `model.alarms(ofEvent:)` (ein EventKit-Zugriff je Öffnen, nicht je Zeichnen).
- **Unterseite:** `.navigationDestination(isPresented: $showingReminders)` am Formular (in `eventPresentations`). `EventReminderPage`: Titel „Erinnerungen“; Abschnitt „Hinweise im Kalender“ mit `ReminderSelectionRows(model: calendarAlarms, subject: .event, defaultSwitchTitle: nil)` (Zeile „Eigene …“ wie im Bild KE1b), Fußtext „Antippen setzt oder entfernt. iOS meldet diese Hinweise selbst, auch in Apple Kalender. Ruhezeiten gelten dafür nicht.“
- **Schreiben (Annahme A4):** `.onChange(of: showingReminders)` auf `false`: ohne Änderung nichts; Einzeltermin `commit(span: .thisEvent)`; Serie öffnet den Dialog `ReminderReachText.title(.event)` mit `onlyThis`/`fromThis` (wie `DeadlineReminderSheet.swift:80–84`) und „Abbrechen“ (`discard`). `isPresented` bleibt wahr, während „Eigene …“ darüber liegt; deshalb hängt das Schreiben an dieser Bindung und nicht an `onDisappear` der Seite. `.interactiveDismissDisabled(…)` am Blatt, solange `hasChanges` wahr ist.
- **Fehler:** Lehnt der Kalender ab (Konflikt, Termin gelöscht), steht die Meldung als `Label` mit Warnsymbol über der Zeile (Muster `DeadlineReminderSheet.swift:21–23`), die Änderung bleibt für einen zweiten Versuch im Modell. Geschrieben wird mit dem aktuellen Stand des Termins (`current`, `EntrySheet.swift:51–59`), damit eine inzwischen geänderte Version keinen Konflikt auslöst.
- VoiceOver: „Erinnerungen, 15 Minuten vorher + 1 weitere, Taste“.

- [ ] **Step 1: UI-Test schreiben** (`EventReminderUITests`, Basisklasse `UITestCase`, Demo-Termin „Sprechstunde“, `DemoData.swift:322`): `testEventRowOpensThePageAndStoresAChoice` (Zeile zeigt „Keine“ → Seite → „15 Minuten vorher“ → zurück → Zeile zeigt „15 Minuten vorher“ → Blatt schließen, neu öffnen → Wert steht noch); `testOwnDistanceKeepsThePageOpenAndIsStoredOnce` („Eigene …“ → „Hinzufügen“ → zurück zur Auswahl → zurück zum Blatt; Wert steht in der Zeile); `testTimeBlockHasTheSameRow` (Block über den Aufgaben-Editor anlegen wie `PlanUITests.swift:13–36`, Blatt heißt „Zeitblock“, Zeile vorhanden); `testAuditEventReminderPage` (Audit „Termin › Erinnerungen“ in Standardgröße und als „AX5/dark Termin › Erinnerungen“; die AX5-Variante in `nightly-only.txt`, wenn die Laufzeit der PR-Auswahl sonst über das Shard-Gewicht steigt).
- [ ] **Step 2:** `UI EventReminderUITests` läuft rot.
- [ ] **Step 3:** Seite, Zeile, Bindung, Dialog umsetzen; Texte in Katalog und `en.json`.
- [ ] **Step 4:** `FAST`, `UI "EventReminderUITests PlanUITests"` grün. Audit-Befunde zuerst beheben; ein Allowlist-Eintrag nur mit Grund.
- [ ] **Step 5:** Commit `feat: set the alerts of an event or time block from a row in its detail sheet`.

### Task A3: Vorschau nennt den gespeicherten Abstand (KE6b)

**Files:**
- Create: `TagwerkCore/ReminderStoredDistance.swift`
- Modify: `app/Tagwerk/Reminders/ReminderOffsetPicker.swift:5–9, 20–27, 50–62`, `ReminderSelection.swift:8–19, 73–77, 87–100` (ein Parameter, durchgereicht), Aufrufer: `EventReminderPage.swift`, `Planning/EventEditSheet.swift:67–68`, `Reminders/DeadlineReminderSheet.swift:39–40` (nur der Abschnitt der Kalenderhinweise)
- Test: neu `TagwerkCoreTests/ReminderStoredDistanceTests.swift`; ein Abgleich in `RemindersKitTests/AlarmMappingTests.swift`

**Interfaces (Produces):**

```swift
// TagwerkCore
/// What the calendar keeps of a reminder at a time of day on an entry with a time: a distance to the start.
public enum ReminderStoredDistance: Equatable, Sendable {
    /// Stored as this distance ("16 Stunden vorher").
    case distance(ReminderOffset)
    /// The moment lies after the start; the calendar cannot keep it as an alert before the event.
    case afterStart

    /// nil for all-day entries and for everything that is not a time of day.
    public static func of(_ offset: ReminderOffset, start: Date, isAllDay: Bool, calendar: Calendar) -> ReminderStoredDistance?
    /// The sentence under the preview; nil when there is nothing to say.
    public static func note(for offset: ReminderOffset, start: Date, isAllDay: Bool, subject: ReminderSubject,
                            locale: Locale = .current, calendar: Calendar = .current) -> String?
}

// ReminderSelectionRows, ReminderSelectionPage, ReminderOffsetPicker
/// The start of the entry when the list is written as calendar alarms; nil for Tagwerk notifications and defaults.
var calendarAlarmStart: Date? = nil
```

- Text: „Der Kalender speichert das als „16 Stunden vorher“. Verschiebst du den Termin, verschiebt sich der Hinweis mit.“ Der Abstand entsteht wie beim Zurücklesen (`ReminderOffset.largestUnit`, `AlarmMapping.swift:18`), damit Vorschau und spätere Zeile dasselbe sagen. Der Wortlaut „Termin“ gilt auch für Zeitblöcke (das Blatt dazu heißt „Termin bearbeiten“).
- Nach dem Beginn: „Liegt nach dem Beginn. Der Kalender kann das nicht als Hinweis vor dem Termin speichern.“ und „Hinzufügen“ ist gesperrt (Zusatzbefund).
- Der Satz steht im Abschnitt „Vorschau“ unter der Vorschauzeile, als eigener Text (VoiceOver liest ihn nach der Vorschau), nicht nur farblich abgesetzt.
- In „Termin bearbeiten“ ist der Beginn `draft.start` (ändert sich mit der Eingabe), auf der Unterseite `event.start`.
- Nicht für die Standard-Erinnerungen (kein Beginn bekannt; Offene Fragen 1) und nie für Tagwerk-Mitteilungen.

- [ ] **Step 1: Tests schreiben.** `dayBeforeAt18_forAnEventAt10_is16Hours`, `wholeDays_readAsDays` („1 Tag vorher um 10:00“ bei 10:00 ist „1 Tag vorher“), `sameDayAfterTheStart_isAfterStart`, `allDay_hasNoNote`, `relativeDistance_hasNoNote`, `daylightSavingDay_usesTheRealDistance`, `note_isLocalizedInBothLanguages`; in `AlarmMappingTests`: `storedDistance_matchesWhatIsReadBack` (für mehrere Uhrzeiten derselbe Wert wie `AlarmMapping.offset(relativeOffset:isAllDay:)` nach `relativeOffset(for:…)`; dort, weil nur dieses Testziel beide Module sieht).
- [ ] **Step 2:** rot.
- [ ] **Step 3:** Funktion, Parameter, Satz, Sperre umsetzen; Texte im Paket-Katalog von `TagwerkCore`.
- [ ] **Step 4:** `FAST`, `UI EventReminderUITests` grün (`ALL` am Strangende).
- [ ] **Step 5:** Commit `feat: name the distance the calendar stores for an alert at a time of day`.

### Task A4: Deadline-Zeile zieht auf die Unterseite um (A5, bestätigt; Welle 3, nach C3)

**Files:**
- Modify: `app/Tagwerk/Planning/EntrySheet.swift` (Z. 14, 117–119, 191, 238–250 gehen in der neuen Zeile auf), `Reminders/EventReminderPage.swift`, `EventReminderModel.swift`, `Reminders/DeadlineReminderSheet.swift` (entfällt, wenn kein Aufrufer bleibt: vorher mit `grep -rn DeadlineReminderSheet app` prüfen)
- Test: `app/TagwerkTests/DeadlineReminderTests.swift` (bleibt grün, Modell unverändert), `EventReminderUITests`

- Für Deadline-Termine zeigt die Unterseite die zwei Abschnitte aus ER5b mit `DeadlineReminderModel` unverändert (Tagwerk-Mitteilungen mit Schalter „Standard verwenden“, Subjekt `.deadline`; Kalenderhinweise änderbar oder nur lesbar; Kasten „Doppelt“). Geschrieben wird wie in A2 beim Zurückgehen über `saveAll(reach:)` (`DeadlineReminderModel.swift:81–87`). Die Kurzform der Zeile bleibt die der Tagwerk-Mitteilungen (`EntrySheet.swift:244`).
- Nichts an den gespeicherten Listen ändert sich.

- [ ] **Step 1: Tests.** `EventReminderUITests.testDeadlineRowOpensAPageNotASheet` (Demo-Deadline „Abgabe Kurzbericht“, `DemoData.swift:341`: nach dem Tipp gibt es einen Zurück-Knopf und keinen Knopf „Sichern“); Audit der Seite.
- [ ] **Step 2–4:** rot, umsetzen, `ALL`.
- [ ] **Step 5:** Commit `feat: open the reminders of a deadline event as a page of its detail sheet`.

---

## Strang B: Vorgaben und Zeitblöcke

### Task B1: Zwei weitere Vorgaben (KE2a+)

**Files:**
- Modify: `TagwerkCore/ReminderChoices.swift:5–12`
- Test: `TagwerkCoreTests/ReminderChoicesTests.swift` (Z. 6–17 neue Erwartung; Z. 22 und 49 zählen Zeilen: 6 wird 8; Z. 31–34 und 39–42 bekommen die neuen Zeilen), `app/TagwerkTests/ReminderListModelTests.swift` und UI-Tests, die Zeilen der Auswahl zählen oder nach Position antippen (vorher im Ordner `app` nach `choiceRows`, „Stunden vorher“ und „Tage vorher“ in `TagwerkTests` und `TagwerkUITests` suchen)

- `common(isAllDay: false)` = 0, 15 Minuten, 1 Stunde, **2 Stunden**, 1 Tag, **2 Tage**, 1 Woche; `common(isAllDay: true)` = 0 Tage, 1 Tag, **2 Tage**, 1 Woche. Die Reihenfolge der Seite (nächste zuerst) ergibt sich aus `rows`.
- Keine neuen Texte: „… Stunden vorher“ und „… Tage vorher“ gibt es bereits (`ReminderText.swift:39–42`).
- Wirkung auf alle Auswahlseiten (Folge 1): im Pull Request benennen.

- [ ] **Step 1: Tests anpassen und ergänzen.** `common_withTime`, `common_withoutTime` auf die neuen Listen; neu `rows_ownTwoHours_isTheCommonRow_once` (eine gesetzte „120 Minuten vorher“ ergibt eine Zeile „2 Stunden vorher“).
- [ ] **Step 2:** rot.
- [ ] **Step 3:** umsetzen.
- [ ] **Step 4:** `FAST`; `UI "TaskFlowUITests AccessibilityAuditLargeTextUITests"` (Editor und AX5: „Eigene …“ bleibt erreichbar, nichts abgeschnitten).
- [ ] **Step 5:** Commit `feat: offer two hours and two days before as reminder presets`.

### Task B2: Art „Zeitblöcke“ in den Standard-Erinnerungen (KE3b, Einstellung)

**Files:**
- Modify: `TagwerkCore/ReminderDefaults.swift:5–9`, `TagwerkCore/ReminderText.swift:8–17`, `app/Tagwerk/Reminders/ReminderDefaultsModel.swift:17, 39–56`, `app/Tagwerk/Settings/ReminderDefaultsView.swift:15–25, 66–74`, `Settings/SettingsSearchIndex.swift:157`
- Create: `app/TagwerkUITests/ReminderDefaultsUITests.swift`
- Test: `TagwerkCoreTests/ReminderDefaultsTests.swift`, `app/TagwerkTests/ReminderDefaultsModelTests.swift` (Z. 85–94), Backup-Tests (`grep -rn reminderDefaultsData app/TagwerkTests` nennt die Datei)

**Interfaces (Produces):**

```swift
public enum ReminderKind: String, Codable, CaseIterable, Hashable, Sendable {
    case event
    /// Time blocks Tagwerk writes into the plan calendar, applied when a block is planned.
    /// Declared after "event": the order of the cases is the order of the settings page.
    case timeBlock
    case appleReminder, githubIssue, localTask
    case deadline
}
// ReminderKind.subject: .timeBlock -> .event ("Zum Beginn")
```

- Die bestehenden Rohwerte bleiben; `timeBlock` kommt hinzu. `legacy(…)` bleibt unverändert (kein Schlüssel = leere Liste = „Keine“).
- `ReminderDefaultsModel.slots`: für `timeBlock` nur die Liste mit Uhrzeit (elf statt zehn Listen). `kindTitle`: „Zeitblöcke“.
- Übersicht: sechste Zeile an zweiter Stelle; Fußtext „Gilt für alles ohne eigene Erinnerungen. Für Kalendertermine und Zeitblöcke nur beim Anlegen in Tagwerk.“ (ersetzt den Text aus `ReminderDefaultsView.swift:24`; alter Schlüssel entfällt). Die Zeile „Zeitblöcke“ öffnet direkt `ReminderSelectionPage` (Titel „Zeitblöcke“, ohne Zwischenseite) mit dem Fußtext „Wird beim Einplanen eines Zeitblocks übernommen, auch bei KI-Vorschlägen. Bestehende Zeitblöcke bleiben unverändert.“ `ReminderSelectionPage` setzt den Titel heute fest auf „Erinnerungen“ (`ReminderSelection.swift:105`): Die Seite bekommt einen Parameter für den Titel mit dem heutigen Wert als Standard (einzige Berührung dieser Datei durch Strang B).
- Ältere App-Version: überliest die Art und verliert sie beim nächsten Schreiben der Standards (`ReminderDefaults.swift:46`). Hingenommen; steht unter Risiken.

- [ ] **Step 1: Tests schreiben.** Core: `timeBlock_withoutStoredList_isEmpty`, `legacy_hasNoTimeBlockReminders`, `roundTrip_keepsTheTimeBlockList`, `decode_dataFromBeforeTheKind_readsAsBefore` (festes JSON ohne den Schlüssel), `decode_unknownKind_isIgnored` (sichert das Verhalten, auf das ältere Versionen angewiesen sind), `existingRawValues_areUnchanged`. App: `kindTitle_forEveryKind` ergänzen, `slots_timeBlock_hasOnlyTheTimedList`, `changingOneList_keepsTheOtherTen` (umbenannt, `others.count == 10`), `rowSummary_timeBlock_saysZumBeginn`. Backup: `backup_keepsTheTimeBlockDefault`, `restore_backupWithoutTimeBlock_hasNone`. UI: `ReminderDefaultsUITests.testTimeBlocksRowOpensTheSelectionDirectly` (Einstellungen › Standard-Erinnerungen › „Zeitblöcke“ zeigt „Keine“; Tipp öffnet die Auswahl mit „Zum Beginn“; die Wahl steht danach in der Übersicht) und `testAuditReminderDefaults` (Audit „Einstellungen › Standard-Erinnerungen“ und „Einstellungen › Standard-Erinnerungen › Zeitblöcke“).
- [ ] **Step 2:** rot (der Build bricht an den `switch`-Anweisungen `ReminderText.swift:11–15`, `ReminderDefaultsModel.swift:40–46, 52–55`, `ReminderDefaultsView.swift:67–73`; jede davon bewusst zuordnen, kein `default:`).
- [ ] **Step 3:** umsetzen; Texte in Katalog und `en.json`; Suchstichwort „Zeitblöcke“ in `SettingsSearchIndex.swift:157`.
- [ ] **Step 4:** `FAST`, `UI "ReminderDefaultsUITests SettingsNavigationUITests"`.
- [ ] **Step 5:** Commit `feat: add a default reminder for time blocks to the settings`.

### Task B3: Standard beim Einplanen setzen (KE3b, ein Eingriff)

**Files:**
- Modify: `RemindersKit/CalendarStore.swift:5–17`, `RemindersKit/EventKitGateway.swift:397–410`, `app/TagwerkTests/Fakes/FakeCalendarStore.swift:34–41`, `app/Tagwerk/Planning/BlockPlanner.swift:35–46`
- Test: `app/TagwerkTests/BlockPlannerTests.swift`, `AIPlannerTests.swift`

**Interfaces (Produces):**

```swift
// RemindersKit
public struct BlockDraft: Sendable, Equatable {
    /// Alarms of the new block; an empty list writes none.
    public var alarms: [ReminderOffset]
    public init(title: String, start: Date, end: Date, taskID: TaskID, alarms: [ReminderOffset] = [])
}

// BlockPlanner
/// Without alarms (nil) the block gets the default for time blocks from the settings; a list, also an empty one,
/// is written as given.
@discardableResult
func createBlock(for task: TaskItem, start: Date, minutes: Int, alarms: [ReminderOffset]? = nil) throws -> CalendarEvent
```

- `EventKitGateway.createBlock` fügt vor `store.save` je Eintrag einen Alarm über das vorhandene `Self.alarm(for:anchor:isAllDay:calendar:)` hinzu (`isAllDay: false`, `anchor: draft.start`), normalisiert wie `replaceAlarms` (Z. 486). Bei leerer Liste bleibt der Ablauf, wie er ist.
- `FakeCalendarStore.createBlock` legt `draft.alarms` in `alarmsByEvent` ab (nur wenn nicht leer, damit bestehende Tests dieselben Werte sehen).
- Kein Aufrufer wird geändert: `PlanningModel.swift:680, 855, 1582`, `AIPlanner.swift:501`, `AppTools.swift:349` bekommen den Standard über den Standardwert `nil`. Die Demo-Blöcke (`DemoData.swift:206, 211`) entstehen mit „Keine“ wie heute.
- Der Rückfall für einen von iOS selbst ergänzten Standardhinweis ist hier **nicht** gebaut; er hängt am Ergebnis von Z1 (G1).

- [ ] **Step 1: Tests schreiben.** `createBlock_defaultNone_writesNoAlarms`, `createBlock_withDefault_writesTheDefault`, `createBlock_explicitEmptyList_writesNoneDespiteTheDefault`, `createBlock_explicitList_winsOverTheDefault`, `moveBlock_keepsTheAlarms` (Regression zu `CalendarStore.swift:83–89`: Alarm setzen, `moveFutureBlocks`, Alarm steht noch); `AIPlannerTests`: `appliedSuggestion_getsTheTimeBlockDefault`.
- [ ] **Step 2:** rot.
- [ ] **Step 3:** umsetzen.
- [ ] **Step 4:** `FAST`; dazu neu `ReminderDefaultsUITests.testNewBlockCarriesTheDefault` (Standard „Zum Beginn“ setzen, Block über den Aufgaben-Editor anlegen, Blatt des Blocks › „Bearbeiten …“ › im Abschnitt „Hinweise im Kalender“ trägt „Zum Beginn“ das Merkmal „ausgewählt“; der Weg über „Bearbeiten …“ macht den Test unabhängig von Strang A), `UI "ReminderDefaultsUITests PlanUITests"`.
- [ ] **Step 5:** Commit `feat: give new time blocks the default reminder for time blocks`.

### Task B4: „Duplizieren“ erbt die Hinweise (KE5b)

**Files:**
- Modify: `app/Tagwerk/Planning/PlanningModel.swift:1684–1694`
- Test: die Suite in `app/TagwerkTests`, die `duplicateBlock` heute prüft (`grep -rn duplicateBlock app/TagwerkTests`), sonst neu `BlockDuplicateTests.swift`

- `duplicateBlock` liest `calendarStore.alarms(ofEvent: block.id)`, lässt feste Zeitpunkte weg (`.absolute`: an der Kopie zu einer anderen Zeit ohne Sinn) und übergibt die Liste als `alarms:`. Eine leere Liste wird als leere Liste übergeben: Die Kopie eines Blocks ohne Hinweis bleibt ohne Hinweis.
- „Rückgängig“ der Kopie (`undoDuplicate`, Z. 1696–1700) löscht wie heute.

- [ ] **Step 1: Tests schreiben.** `duplicate_copiesTheAlarmsOfTheOriginal`, `duplicate_ofABlockWithoutAlarms_staysWithoutDespiteTheDefault`, `duplicate_dropsFixedMoments`, `duplicate_keepsRelativeDistances_atTheNewStart` („15 Minuten vorher“ bleibt „15 Minuten vorher“).
- [ ] **Step 2–4:** rot, umsetzen, `ALL` (Strangende).
- [ ] **Step 5:** Commit `feat: copy the alerts of a time block when it is duplicated`.

---

## Strang C: Schreibgeschützte Termine und Einladungen

### Task C1: Mitteilungsplan mit Terminlisten (KE4b, Regelteil)

**Files:**
- Modify: `TagwerkCore/ReminderOverride.swift` (nach Z. 41), `TagwerkCore/NotificationPlan.swift:118–193, 196–236`
- Test: `TagwerkCoreTests/ReminderOverrideTests.swift`, `NotificationPlanTests.swift`, `NotificationPlanMultipleTests.swift`; `NotificationBudgetTests.swift` bleibt unverändert

**Interfaces (Produces):**

```swift
extension ReminderOverride {
    /// Key of the Tagwerk notifications of an ordinary calendar event; "baseID" is the identifier of the series
    /// without the occurrence part. Result: "event:<baseID>".
    public static func key(eventSeries baseID: String) -> String
}

/// "eventReminders": ordinary events that may carry a list of their own. An event without such a list plans nothing;
/// an event that is also planned as a deadline is skipped.
public func notificationPlanResult(tasks: [TaskItem], deadlineEvents: [CalendarEvent], eventReminders: [CalendarEvent] = [],
                                   rules: NotificationRules, now: Date, calendar: Calendar,
                                   locale: Locale = .current) -> NotificationPlanResult
```

- Auflösung wie bei Deadlines (`NotificationPlan.swift:176–179`) mit `key(eventSeries: rules.seriesKey[event.id] ?? event.id)` und leerem Standard; geplant wird nur bei `resolved.isCustom && resolved.storage == .tagwerk`. Kennung `PlannedNotification.identifier(forEvent:)`, Ziel `.event(id:day:)`: beides vorhanden, zählt über `isBudgeted` zum Kontingent. Ruhezeiten und Fokus-Filter gelten über `deliveries` wie bei allen anderen.
- Text (Vorschlag; Offene Fragen 5): mit Uhrzeit „Termin heute um 10:15“ / „Termin morgen um 10:15“ / „Termin am Mo., 7.12. um 10:15“; ganztägig „Termin heute, ganztägig“; nach dem Beginn zugestellt (Ruhezeit): „Termin hat heute um 06:30 begonnen“. Aufbau wie `eventBody` (Z. 227–236), eigene Funktion, kein „Deadline“ im Text.
- `notificationPlan(…)` (Z. 122–126) reicht den neuen Parameter durch, ebenfalls mit Standardwert.

- [ ] **Step 1: Tests schreiben.** `key_eventSeries`; `eventReminder_withOwnList_isPlanned`, `eventReminder_withoutOwnList_plansNothing`, `eventReminder_emptyOwnList_plansNothing`, `eventReminder_ofADeadline_isPlannedOnceAsDeadline`, `eventReminder_ofAMarkedEvent_whileDeadlinesAreOff_isPlannedAsEvent`, `eventReminder_series_usesTheSeriesListAndTheOccurrenceList`, `eventReminder_allDay_countsFromTheStartOfTheDay`, `eventReminder_respectsQuietHours`, `eventReminders_shareTheLimitWithTasksAndDeadlines` (40 Aufgaben und 10 Terminlisten bei `limit: NotificationBudget.tasksAndDeadlines`: 44 geplant, 6 ausgelassen, die frühesten gewinnen), `eventReminder_text_hasNoDeadlineWording_inBothLanguages`, `existingCallers_withoutTheParameter_planAsBefore`.
- [ ] **Step 2:** rot.
- [ ] **Step 3:** umsetzen; Texte im Paket-Katalog von `TagwerkCore`.
- [ ] **Step 4:** `FAST`.
- [ ] **Step 5:** Commit `feat: plan Tagwerk notifications for calendar events that carry their own list`.

### Task C2: Planer liest Termine mit Liste, Modell schreibt sie (KE4b, App-Teil ohne Oberfläche)

**Files:**
- Create: `app/Tagwerk/Reminders/EventNotificationModel.swift`
- Modify: `app/Tagwerk/Notifications/NotificationScheduler.swift:36–68, 129–157, 201–212`, `app/Tagwerk/App/AppEnvironment.swift:345–352`
- Test: `app/TagwerkTests/NotificationSchedulerRemindersTests.swift`, neu `EventNotificationModelTests.swift`, Backup-Tests

**Interfaces (Produces):**

```swift
// NotificationScheduler.init, new parameter with a default so existing tests stay valid
/// Events of all calendars in the interval; nil without calendar access. Only read while a list for an event exists.
eventsWithReminders: @escaping (DateInterval) -> [CalendarEvent]? = { _ in [] }

/// The Tagwerk notifications of an ordinary event: a list without a default behind it, stored as an override.
@MainActor
@Observable
final class EventNotificationModel {
    enum Reach: Equatable { case onlyThis, allFollowing }
    let list: ReminderListModel
    init(event: CalendarEvent, overrides: ReminderOverrideStore, calendar: Calendar)
    var hasChanges: Bool { get }
    var asksReach: Bool { get }
    /// The list the notification plan uses for the event; empty without an own list.
    static func offsets(for event: CalendarEvent, overrides: ReminderOverrideStore, calendar: Calendar) -> [ReminderOffset]
    func save(reach: Reach) throws
}
```

- **Planer:** Gibt es unter den Listen (`reminderOverrides.overrides()`) keinen Schlüssel mit `event:`, wird nichts zusätzlich gelesen. Sonst ein Lesezugriff über alle Kalender für denselben Horizont (`eventHorizonDays`, 60 Tage), gefiltert auf Termine, deren `key(eventSeries: seriesIdentifier(of: id))` eine Liste hat; `seriesKey` (Z. 145–146) bekommt auch diese Termine. Ohne Kalenderzugriff (`nil`) bleiben anstehende Termin-Mitteilungen stehen wie heute (Z. 132). Verdrahtung in `AppEnvironment` wie `deadlineEvents` (Z. 347–349) mit `calendarIDs: nil`.
- **Modell:** Schlüssel und Reichweiten wie `DeadlineReminderModel.save` (Z. 90–111): Einzeltermin und „nur dieser“ `.occurrence(event.id)`, „alle folgenden“ `.seriesFrom(day)` und spätere Einzellisten entfernen. Eine leere Liste entfernt den Eintrag, außer eine breitere Serienliste würde sonst gelten (dann wird die leere Liste gespeichert). Die Schreiblogik darf mit `DeadlineReminderModel` geteilt werden (gemeinsame Hilfsfunktion mit dem Schlüssel als Parameter), wenn `DeadlineReminderTests` unverändert grün bleibt; sonst eigenständig.
- Nach dem Speichern `notifications.scheduleSoon()` (Aufrufer in C3); der Beobachter über `reminderOverrides.revision` (`AppEnvironment.swift:1154`) greift ohnehin.
- Vor dem Umsetzen nachlesen, wodurch ein Planerlauf nach einer Kalenderänderung ausgelöst wird (Termin verschoben oder gelöscht); für diesen Plan nicht nachgelesen. Gilt derselbe Auslöser wie für Deadline-Termine, ist nichts zu tun, sonst im Pull Request benennen.

- [ ] **Step 1: Tests schreiben.** Planer: `eventWithList_getsARequest`, `noEventLists_readsNoCalendars` (Zähler im Test-Closure), `removedList_removesTheRequest`, `withoutCalendarAccess_keepsPendingEventRequests`, `eventRequests_countAgainstTheSharedLimit`. Modell: `newEvent_hasNoList`, `save_singleEvent_storesAnOccurrenceList`, `save_series_onlyThis_and_allFollowing`, `save_emptyList_removesTheEntry`, `save_emptyList_whileASeriesListApplies_storesTheEmptyList`, `openingAndClosing_writesNothing`. Backup: `backup_keepsEventLists`, `restore_backupWithoutEventLists_plansNoEventNotifications`.
- [ ] **Step 2–4:** rot, umsetzen, `ALL` (Strangende C1–C2).
- [ ] **Step 5:** Commit `feat: schedule and store the notification list of a calendar event`.

### Task C3: Seite für schreibgeschützte Termine und Einladungen (KE4b, Oberfläche; Welle 2, nach A2)

**Files:**
- Modify: `app/Tagwerk/Reminders/EventReminderPage.swift`, `EventReminderModel.swift`, `app/Tagwerk/Planning/EntrySheet.swift` (Bedingung und Kurzform der Zeile), `app/Tagwerk/App/DemoData.swift`, `App/UITestMode.swift` (Testhilfe, siehe unten), `app/TagwerkUITests/EventReminderUITests.swift`

- **Zeile:** auch bei `!isEditable || isInvitation`; die Kurzform ist dann die der Tagwerk-Mitteilungen (`EventNotificationModel.offsets`).
- **Seite, zwei Abschnitte wie ER5b mit vertauschten Rollen:** „Tagwerk-Mitteilungen“ (Glocke) mit `ReminderSelectionRows` (`subject: .event`, `defaultSwitchTitle: nil`, `quietContext` aus Beginn und Ruhezeiten wie `DeadlineReminderSheet.swift:24–26`) und Fußtext „Kommen als Mitteilung von Tagwerk, nur auf diesem Gerät. Ruhezeiten und Fokus-Filter gelten.“ (plus Ruhezeit-Hinweis wie `DeadlineReminderSheet.swift:30–35`); „Hinweise im Kalender (Apple)“ (Wecker) nur lesbar mit den vorhandenen Alarmen oder „Keine“ und dem Grund (Texte aus `DeadlineReminderModel.swift:42–46`: „Dieser Kalender ist schreibgeschützt.“ / „Einladungen lassen sich hier nicht ändern.“). Der Abschnitt „Tagwerk-Mitteilungen“ erscheint auch bei einem inzwischen schreibbaren Termin, solange er eine solche Liste hat (damit sie nicht unsichtbar weiterläuft).
- **Schreiben:** wie A2 beim Zurückgehen; Serien fragen mit `ReminderReachText`. Danach `environment.notifications.scheduleSoon()`.
- **Erlaubnis:** Ist die Mitteilungserlaubnis noch nicht entschieden, fragt das erste Speichern einer nicht leeren Liste über `environment.notifications.requestAuthorization()` (Muster `Routines/BibleStudySettingsView.swift:116`); ist sie verweigert, steht im Abschnitt „Mitteilungen sind für Tagwerk ausgeschaltet.“ (Farbe `.secondaryText`, Kontrast im Audit).
- **Testhilfe:** Die Demo-Kalender sind alle schreibbar, und die App kann keinen schreibgeschützten Kalender anlegen. Vorschlag: ein Startparameter `-TagwerkUITestReadOnlyCalendar <Titel>` in `UITestMode` (nur `DEBUG && targetEnvironment(simulator)` wie alle anderen, `UITestMode.swift:33`), den das Planungsmodell beim Übernehmen gelesener Termine auswertet (`isEditable = false` für Termine dieses Kalenders). Die Stelle im Ladepfad ist für diesen Plan **nicht** nachgelesen; der Umsetzer bestimmt sie und nennt sie im Pull Request. **Rückfall**, wenn das mehr als eine Stelle im Produktcode berührt: kein UI-Test für den schreibgeschützten Fall, stattdessen die Modelltests aus C2 und die Sichtprüfung G3; das steht dann als Lücke im Pull Request.

- [ ] **Step 1: Tests schreiben.** `EventReminderUITests.testReadOnlyEventOffersTagwerkNotifications` (Start mit der Testhilfe: Zeile zeigt „Keine“; Seite hat beide Abschnitte, der zweite ohne antippbare Zeilen und mit dem Grund; „1 Stunde vorher“ wählen, zurück, Zeile zeigt „1 Stunde vorher“) und Audit „Termin › Erinnerungen (schreibgeschützt)“ in Standardgröße und AX5/dunkel. Modell: `EventReminderModelTests`: `readOnlyEvent_rowSummary_usesTheNotificationList`, `writableEventWithANotificationList_showsBothSections`.
- [ ] **Step 2–4:** rot, umsetzen, `ALL`.
- [ ] **Step 5:** Commit `feat: remind of read-only events and invitations with Tagwerk notifications`.

---

## Strang D: Glockensymbol an Terminen und Zeitblöcken

Auftrag (Nutzer, 03.12.2026, Annahme A2 geändert): Termine und Zeitblöcke, die eine eigene Erinnerung haben, tragen in Liste und Tagesraster ein Glockensymbol, analog ER4b bei Aufgaben.

### Was „eigene Erinnerung“ bei Terminen und Zeitblöcken heißt (Entscheidung dieses Plans, mit Begründung)

ER4b zeigt bei Aufgaben nur die Abweichung vom Standard (`ReminderOverride.swift:75–76`: „a symbol only carries information when it marks the exception“). Das trägt dort, weil der Standard einer Aufgabe **laufend** gilt: Keine Marke heißt „es erinnert nach Standard“. Bei Kalendereinträgen ist der Standard nur eine **Vorbelegung beim Anlegen**; was erinnert, steht am Eintrag selbst. Daraus folgen zwei verschiedene Regeln:

| Eintrag | Regel | Begründung |
|---|---|---|
| **Termin** (auch „verknüpft“, also mit Aufgabe, aber kein Zeitblock) | Glocke, sobald der Termin mindestens einen Kalenderhinweis hat, den Tagwerk zeigen kann, oder eine wirksame, nicht leere Tagwerk-Terminliste (`event:`, Strang C). Der Standard „Kalendertermine“ spielt keine Rolle. Nie eine durchgestrichene Glocke. | Die meisten Termine entstehen außerhalb von Tagwerk (Apple Kalender, Abos, Einladungen) und sind dem Tagwerk-Standard nie gefolgt. Ein Vergleich mit dem Standard wäre mehrdeutig: Ohne Marke hieße sowohl „meldet sich wie der Standard“ als auch „meldet sich gar nicht“. Die Frage, die das Symbol beantworten soll, ist hier „meldet sich dieser Termin?“. |
| **Zeitblock** (`taskID != nil && canEditAsBlock`, wie `TimelineCanvas.swift:602`) | Vergleich mit dem **heutigen** Standard „Zeitblöcke“ (B2): gleiche Liste → keine Marke; abweichende, nicht leere Liste → Glocke; leere Liste, obwohl der Standard nicht leer ist → durchgestrichene Glocke (wie `ReminderMark.none`). | Zeitblöcke legt nur Tagwerk an, und alle Wege setzen den Standard (B3). Mit gesetztem Standard trüge sonst jeder Block eine Glocke (acht an einem Tag mit KI-Plan), ohne etwas zu sagen. Mit der Vorgabe „Keine“ ist die Regel gleichbedeutend mit „Block mit Hinweis“. Die durchgestrichene Glocke hält den Fall eindeutig, in dem der Nutzer einem Block den Hinweis bewusst genommen hat. |

Folgen, die der Umsetzer nicht „reparieren“ soll:
- Ändert der Nutzer den Standard „Zeitblöcke“, wechseln die Marken bestehender Blöcke (ein Block mit dem alten Standard weicht jetzt ab). Das ist richtig: Die Marke vergleicht mit dem, was ein neuer Block heute bekäme.
- „Duplizieren“ (KE5b) kopiert die Hinweise; die Kopie trägt dieselbe Marke wie das Original.
- Ergänzt iOS einem von Tagwerk angelegten Block von sich aus einen Standardhinweis (G1), trägt dieser Block eine Glocke. Das ist als Signal gewollt und macht G1 sichtbar.
- Gleiche Abstände gelten als gleich, wie auch immer geschrieben (`isEquivalent`, wie `ReminderOverride.swift:93–96`).
- **Deadline-Termine:** Ist der Termin Deadline und der Schalter „Deadline-Termine“ an, ruht seine Terminliste (Folge 3) und zählt nicht. Seine Deadline-Erinnerungen (`deadline:`) zählen ebenfalls nicht: Sie folgen einem laufenden Standard, die Flagge „⚑“ zeigt die Art bereits (Offene Fragen 7). Kalenderhinweise an einem Deadline-Termin zählen wie bei jedem Termin.
- Die Mittagspause ist kein Kalendereintrag und trägt nie eine Marke.

### Task D1: Termine tragen ihre Alarme (Datenweg; Welle 2, nach B)

**Files:**
- Modify: `app/Packages/TagwerkCore/Sources/TagwerkCore/CalendarEvent.swift` (Feld nach Z. 27), `app/Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift:518–548`, `app/TagwerkTests/Fakes/FakeCalendarStore.swift:18–24`
- Test: `app/TagwerkTests/PlanningModelTests.swift` oder neu `app/TagwerkTests/EventAlarmFieldTests.swift` (mit `FakeCalendarStore`); Versuch in `RemindersKitTests/CalendarBlockTests.swift` (siehe unten)

**Interfaces (Produces):**

```swift
// TagwerkCore, CalendarEvent
/// The alarms of the event that Tagwerk can show (no location alarms, none after the start), as the calendar read them
/// together with the event. Empty for an event without alarms. Editing reads them again through `CalendarStore.alarms(ofEvent:)`.
public var alarms: [ReminderOffset] = []
```

- **Warum eine Liste und kein `hasAlarms: Bool`:** Die Regel für Zeitblöcke vergleicht mit dem Standard und braucht die Abstände; die Anzahl steht in VoiceOver und in den Listenzeilen. Ein `Bool` reichte nur für Termine.
- **Füllen:** in `EventKitGateway.calendarEvent(_:)` nach Z. 541: nur wenn `event.hasAlarms` wahr ist, `result.alarms = Self.offsets(of: event.alarms, anchor: event.startDate, isAllDay: event.isAllDay)`. Das ist dieselbe Übersetzung wie in `alarms(ofEvent:)` (Z. 455–458): Ortsalarme und Alarme nach dem Beginn zählen nicht, die Glocke passt damit zur Zeile im Detailblatt. `calendarEvent` und `offsets` sind beide `nonisolated static`; es kommt kein weiterer Zugriff auf den Store dazu. Weil alle Lese- und Schreibrückgaben über diese Funktion laufen (Ausgangslage), ist das der einzige Eingriff im Paket.
- **Kosten (nicht belegt):** `hasAlarms` ist eine Eigenschaft von `EKCalendarItem` (`EKCalendarItem.h:91`). Ob sie und `alarms` beim Lesen eines Monats mit vielen Terminen messbar Zeit kosten, ist aus dem Lesen nicht zu beantworten. Step 4 misst es; G8 wiederholt es am Gerät mit einem echten Kalender. **Rückfall**, wenn die Lesezeit eines Monats um mehr als etwa ein Zehntel steigt: Feld auf `hasAlarms`-Kurzschluss allein reduzieren ist nicht möglich (die Block-Regel braucht die Liste), stattdessen die Liste nur für den gezeigten Tag und die Nachbarseiten füllen (Parameter an `events(in:calendarIDs:)` mit Standardwert) und die Entscheidung der Hauptsitzung vorlegen.
- **Gleichheit:** `CalendarEvent` ist `Hashable`; das Feld geht in den Vergleich ein. Gewollt: `DayEntry` (`TimelineCanvas.swift:5`) und `WeekEntry` (`WeekEntries.swift:7`) sind `Equatable` und zeichnen damit neu, wenn sich nur die Hinweise ändern. `version` (Änderungsdatum) ändert sich beim Schreiben eines Alarms ohnehin.
- **Fake:** `FakeCalendarStore.events(in:calendarIDs:)` und `event(id:)` geben die Termine mit `alarms = alarmsByEvent[id] ?? []` zurück (eine private Hilfsfunktion). `alarmsByEvent` bleibt die eine Quelle im Fake; die gespeicherten `storedEvents` werden nicht verändert, damit Tests, die `storedEvents` direkt vergleichen, unverändert gelten.
- **Gateway-Test:** Kein Test im Repository baut heute einen `EKEvent`. Der Umsetzer versucht einen Test, der `EKEvent(eventStore: EKEventStore())` mit `addAlarm` baut und `calendarEvent(_:)` aufruft, ohne zu speichern. Ob das ohne Kalenderzugriff auf dem Testrechner trägt, ist nicht belegt. Trägt es nicht: kein Paket-Test für die Zuordnung, Deckung über den UI-Test in D3 (echtes EventKit im Simulator); das steht dann als Lücke im Pull Request.

- [ ] **Step 1: Tests schreiben.** `newEvent_hasNoAlarms` (Standardwert, bestehende Aufrufe unverändert); mit dem Fake: `readEvent_carriesTheAlarmsOfItsDraft`, `readEvent_withoutAlarms_carriesNone`, `updateEvent_withoutAlarmsInTheDraft_keepsThemOnTheEvent` (`EventDraft.alarms == nil`, `CalendarStore.swift:36`), `movedBlock_stillCarriesItsAlarms`, `eventByID_carriesTheSameAlarmsAsTheRangeRead`. Gateway (Versuch): `calendarEvent_mapsRelativeAlarms`, `calendarEvent_skipsLocationAlarmsAndAlarmsAfterTheStart`, `calendarEvent_withoutAlarms_readsNoAlarmList`.
- [ ] **Step 2:** `FAST` läuft rot (Feld fehlt).
- [ ] **Step 3:** Feld, Zuordnung, Fake umsetzen.
- [ ] **Step 4:** `FAST` grün. Messung im Simulator mit den Demo-Kalendern: Zeit von `events(in:calendarIDs:)` für einen Monat vor und nach der Änderung (`ContinuousClock` in einem vorübergehenden Debug-Ausdruck, nicht eingecheckt), je fünf Läufe, Median; Zahlen und Terminanzahl in den Pull Request. Die Demo-Kalender sind klein: Die Zahl belegt nur, dass nichts Grobes passiert; die belastbare Messung ist G8.
- [ ] **Step 5:** `ALL` (eigener Pull Request), Commit `feat: read the alerts of a calendar event together with the event`.

### Task D2: Regel und Modell der Marke (Welle 3, nach C3 und D1)

**Files:**
- Create: `app/Packages/TagwerkCore/Sources/TagwerkCore/EventReminderMark.swift`, `app/Tagwerk/Planning/PlanningModel+ReminderMarks.swift`
- Modify: `app/Tagwerk/Planning/PlanningModel.swift` (eine gespeicherte Eigenschaft bei Z. 209, eine Zeile in `reload()` Z. 308–335), `app/Tagwerk/App/AppEnvironment.swift` (eine Zeile nach Z. 344; Beobachter Z. 1147–1157)
- Test: neu `TagwerkCoreTests/EventReminderMarkTests.swift`, neu `app/TagwerkTests/EventReminderMarkModelTests.swift`

**Interfaces (Consumes):** `ReminderKind.timeBlock` (B2), `ReminderOverride.key(eventSeries:)` (C1), `ReminderOverrideResolution.resolve` (`ReminderOverride.swift:52–72`), `seriesIdentifier(of:)` (`DeadlineMarks.swift:107`), `CalendarEvent.alarms` (D1).

**Interfaces (Produces):**

```swift
// TagwerkCore
/// What a calendar entry says about its reminders in the grid and the lists.
public enum EventReminderMark: Equatable, Sendable {
    /// A bell: the number of calendar alerts and Tagwerk notifications of the entry.
    case reminders(count: Int)
    /// A crossed-out bell: a time block without alerts although the default for time blocks sets some.
    case none

    /// An event: a bell from the first alert or notification on; never `.none`.
    /// "notificationOffsets" is the list Tagwerk plans for the event (empty when it has none or when it rests).
    public static func of(event: CalendarEvent, notificationOffsets: [ReminderOffset]) -> EventReminderMark?
    /// A time block: `nil` while its alerts equal "timeBlockDefault", whatever their spelling.
    public static func of(timeBlock: CalendarEvent, timeBlockDefault: [ReminderOffset]) -> EventReminderMark?
}

// PlanningModel (stored property in PlanningModel.swift, the rest in PlanningModel+ReminderMarks.swift)
/// The reminder lists of all entries by item key; set by the environment, as `TaskListModel.reminderMarkInputs`.
var eventReminderOverrides: (() -> [String: [ReminderOverride]])?
/// The mark of an entry of the grid, the lists and the search; `nil` without a mark.
func reminderMark(for event: CalendarEvent, taskID: TaskID?) -> EventReminderMark?
/// Reads the lists of calendar events again; called after a reload and when a list changed.
func refreshEventReminderLists()
```

- **Zwischenspeicher statt Zugriff je Eintrag:** `refreshEventReminderLists()` liest `eventReminderOverrides?()` einmal, behält nur Schlüssel mit dem Präfix aus `key(eventSeries:)` und legt sie in einer beobachteten Eigenschaft ab (im Normalfall leer). `reminderMark(for:taskID:)` ist danach reine Rechnung: kein Kalender, kein SwiftData. Aufgerufen in `reload()` und aus dem Beobachter in `AppEnvironment` (Z. 1147–1157), der `reminderOverrides.revision` bereits verfolgt. Wie dieser Beobachter seine Folgen auslöst, ist für D nur bis Z. 1157 nachgelesen; der Umsetzer liest den Rest und ruft `refreshEventReminderLists()` an der Stelle auf, an der auch `scheduleSoon()` ausgelöst wird. Trägt das nicht, ist der Rückfall eine eigene kleine Beobachtung nur für `revision`.
- **Tagwerk-Terminliste eines Termins:** Auflösung wie im Mitteilungsplan (C1): `resolve(itemKey: key(eventSeries: seriesIdentifier(of: event.id)), occurrenceID: event.id, …, defaults: [])`; gezählt wird nur bei `isCustom && storage == .tagwerk`. Stellt C2 dafür bereits eine Funktion ohne Store-Zugriff bereit, nutzt D2 sie; `EventNotificationModel.offsets(for:overrides:calendar:)` (C2) nimmt den Store und ist für den Zeichenpfad nicht geeignet. Keine zweite, abweichende Auflösung schreiben: Der Test `mark_agreesWithTheNotificationPlan` hält beide zusammen.
- **Ruhende Liste:** Bei `isDeadlineEvent(event)` (`PlanningModel.swift:1133–1135`) und `settings.deadlineCalendarNotifications` wird `notificationOffsets` leer übergeben (Folge 3).
- **Zeitblock oder Termin:** `taskID != nil && canEditAsBlock(event)` → Block-Regel mit `settings.reminderDefaults.offsets(for: .timeBlock, isAllDay: false)`; sonst Termin-Regel.
- **Neue Datei statt `PlanningModel.swift`:** hält den Eingriff in die 2108-Zeilen-Datei auf zwei Stellen (Konfliktregeln).

- [ ] **Step 1: Tests schreiben.** Regel (`EventReminderMarkTests`): `event_withoutAlarms_hasNoMark`, `event_withOneAlarm_hasABellWithOne`, `event_alarmsEqualToTheEventDefault_stillHasTheBell` (kein Standard in der Signatur: der Test hält das fest), `event_withANotificationList_hasTheBell`, `event_withAlarmsAndANotificationList_countsBoth`, `event_neverHasTheCrossedBell`; `block_defaultNone_withoutAlarms_hasNoMark`, `block_defaultNone_withAnAlarm_hasTheBell`, `block_alarmsEqualToTheDefault_hasNoMark`, `block_sameDistanceInAnotherSpelling_hasNoMark` (60 Minuten und 1 Stunde), `block_alarmsDifferentFromTheDefault_hasTheBellWithItsCount`, `block_withoutAlarms_whileADefaultIsSet_hasTheCrossedBell`. Modell (`EventReminderMarkModelTests`, `FakeCalendarStore`): `mark_ofALinkedEventThatIsNoBlock_followsTheEventRule`, `mark_readOnlyEvent_withANotificationList_isABell`, `mark_seriesList_appliesToALaterOccurrence`, `mark_occurrenceList_appliesOnlyToThatOccurrence`, `mark_emptyNotificationList_isNoMark`, `mark_deadlineEvent_ignoresItsRestingEventList`, `mark_deadlineEvent_withACalendarAlarm_isABell`, `mark_markedEvent_whileDeadlineNotificationsAreOff_countsItsEventList`, `mark_afterTheListWasRemoved_isGone` (nach `refreshEventReminderLists()`), `mark_changesWhenTheTimeBlockDefaultChanges`, `mark_withoutTheClosure_usesOnlyTheCalendarAlarms`, `mark_agreesWithTheNotificationPlan` (derselbe Termin: Marke genau dann, wenn `notificationPlanResult` für ihn etwas plant oder er Kalenderhinweise hat).
- [ ] **Step 2:** `FAST` läuft rot.
- [ ] **Step 3:** umsetzen; in `AppEnvironment` `planning.eventReminderOverrides = { [reminderOverrides] in reminderOverrides.overrides() }`.
- [ ] **Step 4:** `FAST` grün.
- [ ] **Step 5:** Commit `feat: derive the reminder mark of calendar events and time blocks`.

### Task D3: Anzeige, Barrierefreiheit, Texte (Welle 3, nach D2)

**Files:**
- Create: `app/Tagwerk/Planning/EventReminderMarkView.swift` (Symbol und Texte), `app/TagwerkUITests/EventReminderMarkUITests.swift`
- Modify: `app/Tagwerk/Planning/TimelineCanvas.swift:303–320, 338–400`, `Planning/TimelineLine.swift:6–39, 82–153`, `Planning/CollapsedGroupBlock.swift:5–15, 113–125`, `Planning/DayView.swift:125–140`, `Planning/WeekView.swift:132–141`, `Planning/MonthView.swift:166–177`, `Search/SearchRows.swift:19–70` und der Aufrufer von `SearchEventRow` in `Search/SearchSheet.swift`, `TagwerkUITests/AuditAllowlist.swift:26`, `ui-test-durations.txt`, gegebenenfalls `nightly-only.txt`
- Test: neu `app/TagwerkTests/EventReminderMarkTextTests.swift`; `EventReminderMarkUITests`

**Interfaces (Produces):**

```swift
/// The spoken and written form of a mark: "1 Erinnerung", "2 Erinnerungen", "keine Erinnerungen".
enum EventReminderMarkText {
    static func text(_ mark: EventReminderMark, locale: Locale = .current) -> String
    /// "bell.fill" or "bell.slash".
    static func symbol(_ mark: EventReminderMark) -> String
}

/// The symbol of a mark, scaled with the text around it and named for VoiceOver.
struct EventReminderMarkView: View {
    let mark: EventReminderMark
    /// Shows the number behind the bell when there is more than one reminder (list rows); the grid shows the symbol only.
    var showsCount = false
}
```

**Wo die Marke erscheint (jede Stelle im Quelltext nachgelesen):**

| Ansicht | Stelle | Marke | Begründung |
|---|---|---|---|
| Stundenraster (Tag, auch im Blatt „Zeitblock verschieben“ über `DayGridScreen.swift:236, 498`) | `TimelineCanvas.entryContent`, Titelzeile (`HStack`, Z. 352–355) | Symbol ohne Zahl hinter dem Titel, in der Farbe des Titels, Schrift `.caption`. In schmalen Spalten (`narrow`, unter 150 pt) entfällt das sichtbare Symbol; der Text für VoiceOver bleibt. | Die Titelzeile bricht um (zwei Zeilen), die Zeitzeile schneidet ab (`lineLimit(1)`, Z. 358): Eine Marke in `suffix` verschwände in engen Blöcken stillschweigend. In schmalen Spalten bleiben dem Titel etwa sechs Zeichen (`TimelineGridMetrics.minimumColumnWidth`); dort hat der Titel Vorrang. |
| Zusammengefasster Block (BF1c) | `CollapsedGroupBlock` | **keine** | Er zeigt nur Anzahl, Zeit und Titel und lässt auch „🔒“, „↻“ und „Frei“ weg; sein VoiceOver-Text nennt die Titel. Eine Glocke für „einer von dreien“ wäre nicht zuzuordnen. |
| Liste hinter dem zusammengefassten Block | `CollapsedGroupRow` (neues Feld `reminderMark`), Zeile Z. 113–125 | Symbol mit Zahl in der Detailzeile | Dort steht jeder Eintrag einzeln mit seinen Marken. |
| Tagesliste, Woche, Vorschau der Nachbarseite | `TimelineLine` (neuer Parameter `reminderMark: EventReminderMark? = nil`), gesetzt in `EventEntryRow` und `BlockEntryRow` über `model.reminderMark(for:taskID:)` | Symbol mit Zahl am Ende der Detailzeile, nach „ · “, Farbe `.secondaryText` wie die Detailzeile | Ein Eingriff deckt drei Ansichten (`DayView.swift:210–219`, `WeekView.swift:145–156`, `DayPagePreview.swift:71–82`). Die Detailzeile bricht um, schneidet also nicht ab. Aufbau als zusammengesetzter `Text` (Muster `EveningSheet.swift:78`), damit Umbruch und Schriftgröße erhalten bleiben, mit ausdrücklichem `accessibilityLabel` der Detailzeile (Text der Zeile, Komma, Text der Marke): Ein Symbol in einem `Text` hat sonst keinen verlässlichen Namen. |
| Ganztägig, Tag | Kapseln in `DayView.swift:129–137` | Symbol ohne Zahl hinter dem Titel in der Kapsel | Die Zeile rollt waagerecht, Platz ist vorhanden; ganztägige Termine können Hinweise tragen. |
| Ganztägig, Woche | `WeekView.allDayRow` (`TimelineLine`) | wie Tagesliste | — |
| Monat, Tageszelle | `MonthView.cell` (Z. 113–141) | **keine** | Die Zelle zeigt keine Termine, nur Tageszahl, Kapazitätsbalken und in der einen Ecke ein 8-pt-Symbol für KI-Vorschläge. Eine Glocke hieße „irgendein Eintrag dieses Tages erinnert“, ist bei Deadline-Tagen (rote Füllung) kaum lesbar und skaliert in 8 pt nicht mit der Schrift. Kein Platz, kein Nutzen. |
| Monat, Tagesdetail | `MonthDayDetail` (Z. 166–177) | Symbol ohne Zahl hinter dem Titel | Das ist eine Liste einzelner Termine und Blöcke; der Titel bleibt einzeilig und wird vor dem Symbol gekürzt (`layoutPriority` am Symbol). Die Aufgabe eines Blocks kommt aus `plan.links[event.id]`. |
| Suche | `SearchEventRow` (neuer Parameter `reminderMark`, vom Aufrufer über `planning.reminderMark` gesetzt) | Symbol mit Zahl in einer eigenen kleinen Zeile wie „Deadline“ (Z. 41–43), Text der Marke in `accessibilityText` (Z. 65–70) | Aufgabenzeilen der Suche tragen die Marke bereits (`SearchRows.swift:83`). Ob die Suche zu einem Treffer die Aufgabe eines Blocks kennt, ist für D nicht nachgelesen: Kennt sie sie nicht, gilt für Treffer die Termin-Regel, und das steht im Pull Request. |
| Detailblatt | `EntrySheet` | **keine** (Datei gehört Strang A) | Die Zeile „Erinnerungen“ nennt die Liste im Wortlaut. |

**Barrierefreiheit:**
- **VoiceOver:** Text der Marke „1 Erinnerung“, „2 Erinnerungen“, bei der durchgestrichenen Glocke „keine Erinnerungen“ (vorhandener Katalogtext aus `TaskRow.swift:143`). Bewusst ohne „eigene“ (Wortlaut bei Aufgaben): Bei Terminen misst die Marke keine Abweichung. Im Raster ist die Karte ein Element (`children: .combine`, Z. 382): Das Symbol trägt den Text als `accessibilityLabel`; ist es in schmalen Spalten nicht gezeichnet, hängt derselbe Text an der Zeitzeile (`accessibilityLabel`, Z. 359–360). Der Test prüft den Namen des ganzen Elements, nicht das Symbol.
- **Dynamic Type:** SF-Symbol mit der Schrift der Nachbarzeile (`.caption` im Raster, `.caption` in Detailzeilen, `.subheadline` in den Kapseln), keine feste Punktgröße, keine feste Rahmengröße. In AX5 bricht die Titelzeile des Rasters um; das Symbol darf dabei in die zweite Zeile rutschen, nicht aus dem Block.
- **Kontrast:** Im Raster die Farbe des Titels (`.primary`), nicht `.gridTimeText`: Der Block hat eine durchscheinende Füllung, auf der der graue Ton im AX5-Lauf schon einmal gemeldet wurde (`CollapsedGroupBlock.swift:90–92`). In den Listen `.secondaryText` wie die Detailzeile und wie die Glocke der Aufgabenzeile (`TaskRow.swift:61–62`). Unterscheidung der beiden Symbole über die Form (Glocke, durchgestrichene Glocke), nicht über Farbe.
- **Audit:** Die Demo-Termine haben keine Hinweise (`DemoData.swift:308–318`), die bestehenden Audits sehen die Glocke also nie. D3 prüft einen Zustand mit Glocke unter eigenen Bildschirmnamen: „Planen (Tag, Erinnerung)“ und „AX5/dark Planen (Tag, Erinnerung)“ für das Raster, „Planen (Liste, Erinnerung)“ für die Tagesliste. Die bestehenden, begründeten Ausnahmen des Rasters hängen an `gridScreens` (`AuditAllowlist.swift:26`); ohne Ergänzung meldete der neue Lauf sie alle erneut. D3 nimmt die beiden Raster-Namen in `gridScreens` auf (derselbe Bildschirm in einem anderen Zustand, Grund im Pull Request) und fügt **keinen** Eintrag für die Glocke selbst hinzu: Ein Befund am Symbol wird behoben. `DemoData.swift` bleibt unberührt (gehört C3).

**Texte (String-Katalog der App, `app/Tagwerk/Localizable.xcstrings`):** neu „1 Erinnerung“ (EN „1 reminder“) und „\(count) Erinnerungen“ (EN „%lld reminders“); „keine Erinnerungen“ ist vorhanden. `TagwerkCore` bekommt keinen Text (die Regel liefert nur den Fall). Ablauf nach Global Constraints: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`, Prüfung mit `--check` und `--require-english`. Der Test `text_inBothLanguages` prüft Einzahl und Mehrzahl in beiden Sprachen.

- [ ] **Step 1: Tests schreiben.** Text (`EventReminderMarkTextTests`): `text_one_several_none`, `text_inBothLanguages`, `symbol_bellAndCrossedBell`. UI (`EventReminderMarkUITests`, Basisklasse `UITestCase`): `testEventWithAnAlertCarriesTheBellInGridAndList` (Demo-Termin „Sprechstunde“: Name der Karte im Raster ohne „Erinnerung“; über die Zeile „Erinnerungen“ aus A2 „15 Minuten vorher“ setzen; Karte heißt danach „… 1 Erinnerung“; „Als Liste zeigen“ (`DayView.swift:156`): die Zeile nennt „1 Erinnerung“; Hinweis wieder entfernen: beides verschwindet); `testTimeBlockWithAnAlertCarriesTheBell` (Block über den Aufgaben-Editor wie `PlanUITests.swift:13–36`; Standard „Zeitblöcke“ = „Keine“: Karte ohne Marke; Hinweis über die Zeile setzen: „1 Erinnerung“); `testAuditPlanWithReminderMarks` (Zustand des ersten Tests; Audit „Planen (Tag, Erinnerung)“, „Planen (Liste, Erinnerung)“ und „AX5/dark Planen (Tag, Erinnerung)“; die AX5-Variante in `nightly-only.txt`, wenn die PR-Auswahl sonst über das Shard-Gewicht steigt). Nur wenn C3 die Testhilfe für schreibgeschützte Kalender gebaut hat: `testReadOnlyEventWithATagwerkListCarriesTheBell`; sonst decken `mark_readOnlyEvent_withANotificationList_isABell` (D2) und G7 den Fall, und das steht als Lücke im Pull Request. Die durchgestrichene Glocke hat keinen UI-Test (Standard setzen, Block anlegen, Hinweis entfernen wäre ein langer Lauf): Regeltest in D2, Sichtprüfung G7.
- [ ] **Step 2:** `UI EventReminderMarkUITests` läuft rot.
- [ ] **Step 3:** `EventReminderMarkView` und die Stellen der Tabelle umsetzen, in dieser Reihenfolge: Raster, `TimelineLine`, Ganztägig, Gruppenliste, Tagesdetail des Monats, Suche. Texte in Katalog und `en.json`; Dauer der neuen Klasse in `ui-test-durations.txt`.
- [ ] **Step 4:** `FAST`, `UI "EventReminderMarkUITests PlanUITests PlanOverlapUITests NowMarkerUITests AccessibilityAuditUITests SearchUITests"` (die Klassen, die Raster, Listen und Suche bereits prüfen; ihre Erwartungen an Namen von Karten dürfen sich nicht ändern, solange kein Hinweis gesetzt ist). Audit-Befunde zuerst beheben.
- [ ] **Step 5:** `ALL` (Strangende, letzter Pull Request des Plans mit `Closes #358`, sobald Z1 eingetragen ist), Commit `feat: show a bell on events and time blocks that carry reminders`.

---

## Task Z1: Geräteprüfung (eigener Ablauf, mit Rückfall)

Voraussetzung: Stand mit B3 (für G1), C3 (für G2–G4), D1 (für G8) bzw. D3 (für G7) auf dem iPhone; Mitteilungen erlaubt. Ergebnis je Punkt mit Datum, iOS-Version und Kontoart (iCloud, Exchange, Google) im Pull Request.

### G1: Doppelter Standardhinweis von iOS an Terminen, die Tagwerk anlegt

Nicht belegt ist, ob iOS oder der Kalenderserver einem per EventKit angelegten Termin den Standardhinweis aus den iOS-Einstellungen der Kalender-App („Standardhinweise“) von sich aus mitgibt.

| Schritt | Aktion | Erwartet | Beobachtet |
|---|---|---|---|
| 1 | iOS-Standardhinweis „Termine“ auf „30 Minuten vorher“ stellen | — | |
| 2 | Tagwerk-Standard „Zeitblöcke“ = „Keine“; Zeitblock im Tagwerk-Kalender (iCloud) anlegen; in Apple Kalender öffnen | kein Hinweis | |
| 3 | Tagwerk-Standard „Zeitblöcke“ = „15 Minuten vorher“; Block anlegen; in Apple Kalender öffnen | genau ein Hinweis, 15 Minuten | |
| 4 | Schritt 3 nach 2 Minuten und nach einem Kalenderabgleich erneut ansehen | weiterhin genau einer | |
| 5 | Schritte 2–4 mit einem neuen Termin über „Neuer Termin“ (Standard „Kalendertermine“) | wie oben | |
| 6 | Schritte 2–3 in einem zweiten Konto, falls vorhanden (Exchange oder Google) | wie oben | |

**Rückfall, wenn ein zweiter Hinweis erscheint (Schritt 3, 4 oder 6):** `EventKitGateway.createBlock` und `createEvent` lesen den Termin nach dem Speichern neu und schreiben die gewünschte Liste über das vorhandene `replaceAlarms` ein zweites Mal, wenn die gelesenen Alarme abweichen; eigener Commit `fix: remove the alert iOS adds to events created by Tagwerk` mit einem Test am `FakeCalendarStore` (Speichern fügt einen Alarm hinzu). Erscheint der Zusatz erst nach dem Abgleich mit dem Server (Schritt 4), hilft das nicht: Dann bleibt es beim Ist-Zustand, und der Fußtext der Seite „Zeitblöcke“ bekommt den Satz „Standardhinweise aus den iOS-Einstellungen kommen dazu.“ **Erscheint schon in Schritt 2 ein Hinweis** (Tagwerk-Standard „Keine“), ist das der heutige Zustand und keine Folge dieses Plans; „Keine“ entfernt ihn bewusst nicht (Offene Fragen 4).

### G2: Alarme an Einladungen

Nicht belegt ist, ob EventKit das Speichern eines Alarms an einer Einladung in einem schreibbaren Konto zulässt; Tagwerk sperrt Einladungen pauschal (`CalendarStore.swift:117–121`). Entschieden ist KE4b; die Prüfung klärt nur, ob später der Kalenderhinweis möglich wäre.

| Schritt | Aktion | Erwartet | Beobachtet |
|---|---|---|---|
| 1 | Einladung von einem zweiten Konto annehmen; in Apple Kalender einen Hinweis „15 Minuten vorher“ setzen | Apple Kalender lässt es zu oder nicht | |
| 2 | In Tagwerk das Blatt der Einladung öffnen › „Erinnerungen“ | „Hinweise im Kalender (Apple)“ zeigt den Hinweis aus Schritt 1 nur lesbar, Grund „Einladungen lassen sich hier nicht ändern.“ | |
| 3 | „Tagwerk-Mitteilungen“: „Zum Beginn“ wählen, zurück; Termin 3 Minuten in der Zukunft | Mitteilung von Tagwerk trifft ein; Tipp öffnet den Tag | |
| 4 | Einladung mit Hinweis aus Schritt 1 und Tagwerk-Mitteilung zur selben Zeit | beide treffen ein (kein Kasten „Doppelt“ in dieser Runde; beobachten, ob das stört) | |

**Rückfall / Folge:** Lässt Apple Kalender in Schritt 1 eigene Hinweise an Einladungen zu, wird das als Folgepunkt notiert („Einladungen: Kalenderhinweis statt Tagwerk-Mitteilung prüfen“, eigener kleiner Versuch, ob EventKit das Speichern annimmt); an diesem Plan ändert sich nichts. Trifft die Mitteilung in Schritt 3 nicht ein: Fehler in C1/C2, vor dem Merge von C3 zu beheben.

### G3–G8: Sichtprüfung und Messung am fertigen Stand

| Nr. | Prüfung |
|---|---|
| G3 | Abonnierter Kalender (Feiertage oder Uni): Zeile „Erinnerungen“, „1 Tag vorher“ setzen; Mitteilung trifft ein; in der Ruhezeit verschoben mit „kommt 07:00“ auf der Seite. Termin verschwindet aus dem Abo-Kalender: keine Mitteilung mehr nach dem nächsten Planerlauf. |
| G4 | Kontingent: 44 Erinnerungen an Aufgaben (anlegen oder vorhandene zählen), dazu drei Terminlisten in der fernen Zukunft; die fernen fehlen zunächst und folgen, wenn frühere gefeuert haben. Nur Beobachtung, die Regel steht in den Tests. |
| G5 | Zeitblock: Hinweis setzen, Block ziehen, ±15 min, „Auf anderen Tag …“: Hinweis bleibt; „Duplizieren“: Kopie trägt ihn; KI-Plan mit Standard „Zum Beginn“: jeder Block meldet sich; mit acht Blöcken an einem Tag beurteilen, ob das zu viel ist. |
| G6 | KE6b: „1 Tag vorher um 18:00“ an einem Termin um 10:00: Vorschau nennt „16 Stunden vorher“; nach dem Speichern steht „16 Stunden vorher“ in der Zeile und in Apple Kalender. Serientermin: Frage erscheint einmal beim Zurückgehen; „Abbrechen“ lässt den Kalender unverändert. Größte Schriftstufe: Zeile bricht um, nichts abgeschnitten; VoiceOver liest Zeile und Häkchen. |
| G7 | **Glocke (Strang D).** (a) Termin ohne Hinweis: keine Glocke; in Apple Kalender einen Hinweis setzen, zu Tagwerk wechseln: Glocke erscheint ohne Neustart in Stundenraster, Tagesliste und Woche; Hinweis in Tagwerk über die Zeile entfernen: Glocke verschwindet. (b) Termin im abonnierten Kalender mit Tagwerk-Mitteilung (aus G3): Glocke; denselben Termin als Deadline markieren (Schalter „Deadline-Termine“ an): Glocke verschwindet, sofern er keinen Kalenderhinweis hat. (c) Zeitblock bei Standard „Keine“: ohne Marke; Hinweis setzen: Glocke. Standard „Zum Beginn“ setzen, neuen Block anlegen: ohne Marke; diesem Block den Hinweis nehmen: durchgestrichene Glocke; der Block aus dem ersten Schritt trägt weiter eine Glocke nur, wenn sein Hinweis vom Standard abweicht. (d) Drei überlappende Termine, einer mit Hinweis: der zusammengefasste Block ohne Glocke, die Liste dahinter mit Glocke an der richtigen Zeile. (e) Schmale Spalte (zwei Termine nebeneinander): Symbol fehlt, VoiceOver nennt „1 Erinnerung“. (f) Größte Schriftstufe, hell und dunkel: Symbol wächst mit, nichts ragt aus dem Block; auf grünem, blauem und rotem Block lesbar. (g) Monat: Tageszelle ohne Glocke, Tagesdetail mit Glocke. (h) Einladung mit Hinweis aus G2, Schritt 1: Glocke. (i) Ergänzt iOS in G1 einen Hinweis an einem Block, trägt der Block die Glocke: beobachten und bei G1 notieren. |
| G8 | **Lesezeit mit Alarmen (D1).** Mit dem eigenen, vollen Kalender: Monatsansicht öffnen und zwischen drei Monaten wechseln, einmal mit dem Stand vor D1 und einmal danach (zwei Builds oder die Messausgabe aus D1, Step 4). Ergebnis als Median in Millisekunden mit Terminanzahl in den Pull Request von D1 bzw. D. Spürbares Ruckeln beim Monatswechsel, das vorher nicht da war, löst den Rückfall aus D1 aus. |

## Offene Fragen (mit Empfehlung)

1. **KE6b auf den Seiten der Standard-Erinnerungen** („Kalendertermine“ mit Uhrzeit, „Zeitblöcke“). Dort gibt es keinen Beginn, also keinen nennbaren Abstand. **Empfehlung (so geplant):** kein Satz; die Abweichung zeigt sich am ersten angelegten Termin in der Zeile. Alternative: allgemeiner Satz „Der Kalender speichert den Abstand zum Beginn, keine Uhrzeit.“
2. **Uhrzeit nach dem Beginn** (Zusatzbefund). **Empfehlung (so geplant in A3):** „Hinzufügen“ sperren und begründen. Der Befund ist aus dem Lesen abgeleitet; A3 schreibt zuerst den Test.
3. **Apple-Erinnerungen mit Uhrzeit** nutzen denselben Alarmweg (`EventKitGateway.swift:221–227`); die Liste im Aufgaben-Editor zeigt aber die in Tagwerk gespeicherte Form. Ob dort dieselbe Abweichung beim Verschieben der Fälligkeit entsteht, ist nicht geprüft. **Empfehlung:** nicht in diesem Plan; als eigener Prüfpunkt notieren.
4. **Standard „Keine“ und ein von iOS ergänzter Hinweis** (G1, Schritt 2). **Empfehlung:** nichts entfernen; „Keine“ heißt „Tagwerk setzt nichts“, nicht „Tagwerk löscht“.
5. **Wortlaut der Termin-Mitteilung** (C1). **Empfehlung:** „Termin heute um 10:15“, analog zu „Deadline heute um 08:30“.
6. **Verwaiste Terminlisten.** Verschwindet ein Termin aus einem abonnierten Kalender, bleibt seine Liste gespeichert (wenige Bytes, keine Mitteilung, weil der Termin nicht mehr gelesen wird). Ein Aufräumen für Deadline-Listen wurde im Code nicht gefunden. **Empfehlung:** hinnehmen; aufräumen erst gemeinsam mit den Deadline-Listen.
7. **Glocke für Deadline-Erinnerungen** (Strang D). Ein Deadline-Termin erinnert über die Deadline-Regeln von Tagwerk; die Glocke aus D zählt das nicht mit. **Empfehlung (so geplant):** nicht zählen. Nahezu jeder Deadline-Termin trüge sonst eine Glocke neben der Flagge, ohne etwas zu sagen. Der genaue ER4b-Fall (Glocke nur, wenn die Deadline-Liste des Termins vom Standard „Deadlines“ abweicht) ist ein sinnvoller Folgepunkt und bräuchte in `EventReminderMark` einen dritten Eingang.
8. **Zahl hinter der Glocke.** **Empfehlung (so geplant):** im Raster und in den Kapseln nur das Symbol (Platz), in Listenzeilen die Zahl ab zwei Erinnerungen wie bei Aufgaben (`TaskRow.swift:55`); VoiceOver nennt die Zahl überall. Alternative: nirgends eine Zahl.
9. **Durchgestrichene Glocke an Zeitblöcken.** **Empfehlung (so geplant):** zeigen, sobald ein Block trotz gesetztem Standard keinen Hinweis hat; sonst wäre „kein Symbol“ bei gesetztem Standard zweideutig. Alternative, falls das am Gerät (G7) als Unruhe empfunden wird: weglassen; dann entfällt der Fall `.none` samt Test, sonst ändert sich nichts.

## Risiken

- **EventKit-Verhalten nicht belegt:** Standardhinweise von iOS (G1) und Alarme an Einladungen (G2). Beide haben einen Prüfablauf und einen Rückfall; B3 ist mit der Vorgabe „Keine“ verhaltensgleich zu heute und deshalb vor der Prüfung mergebar.
- **Schreiben beim Zurückgehen (A4):** `navigationDestination(isPresented:)` zusammen mit der gesperrten Wischgeste ist in `EntrySheet` neu. Risiken: Die Bindung meldet das Zurückgehen zu früh oder doppelt; der Dialog erscheint, während die Rückwärts-Animation läuft. Der UI-Test in A2 prüft den Weg einschließlich „Eigene …“; scheitert er, ist der Rückfall ein „Sichern“-Knopf auf der Unterseite (Annahme A4, Alternative).
- **Serien und „nur dieser“:** Ein Hinweis für ein einzelnes Vorkommen löst es in EventKit aus der Serie; das ist heute im Bearbeiten-Blatt genauso, wird durch die bequemere Zeile aber häufiger.
- **Lesezugriff über alle Kalender (C2):** einmal je Planerlauf, 60 Tage, nur wenn es Terminlisten gibt. Bei sehr vollen Kalendern messbar; der Test `noEventLists_readsNoCalendars` hält den Normalfall frei.
- **Kontingent:** Terminlisten in der nahen Zukunft verdrängen spätere Aufgaben-Erinnerungen aus den 44 Plätzen, bis frühere gefeuert haben. Das ist die bestehende Regel, wird durch KE4b aber wahrscheinlicher. Kein neuer Platz, keine neue Zahl.
- **KE2a+ global:** längere Liste in der größten Schriftstufe auch bei Aufgaben; der Audit in B1 zeigt, ob etwas abgeschnitten wird. Tests, die Zeilen zählen, sind anzupassen (bekannte Stellen in `ReminderChoicesTests`).
- **Ältere App-Version:** überliest `timeBlock` und verliert den Wert beim nächsten Speichern der Standards; Terminlisten (`event:`) bleiben dort gespeichert, werden aber nicht geplant. Betrifft nur, wer nach dem Update eine ältere Version auf denselben Daten startet.
- **Acht Hinweise am Tag:** Ein KI-Plan mit gesetztem Standard meldet sich vor jedem Block (G5). Vorgabe „Keine“; der Fußtext der Seite sagt „auch bei KI-Vorschlägen“.
- **Testhilfe für schreibgeschützte Kalender (C3):** greift in den Lesepfad des Produktcodes ein, wenn auch nur im Simulator-Debug-Build; der Rückfall (kein UI-Test, Modelltests und Sichtprüfung) ist benannt.
- **Kataloge:** Vier Stränge ändern dieselben Katalogdateien und `en.json`. Konflikte nie von Hand lösen.
- **Umfang:** Strang A und C teilen drei Dateien; die Reihenfolge C3 (Welle 2) vor A4 (Welle 3) ist verbindlich. Jeder Task ist ein eigener Commit, damit die Hauptsitzung entlang des Review Focus prüfen kann.
- **Glocke, Lesekosten (D1):** Jeder gelesene Termin mit Alarmen übersetzt seine Alarmliste, bei jedem Laden eines Tages, einer Woche, eines Monats und im 60-Tage-Lauf des Mitteilungsplans. Nicht gemessen; Messung in D1 und G8, Rückfall in D1 benannt.
- **Glocke, Gleichheit (D1):** Das neue Feld geht in den Vergleich von `CalendarEvent` ein. Stellen, die einen früher gelesenen Termin mit einem neu gelesenen vergleichen, sehen nach einer Alarmänderung einen Unterschied; `version` unterscheidet sich dort heute schon. Tests, die `storedEvents` des Fakes direkt vergleichen, bleiben gültig (der Fake ergänzt die Alarme nur in den Rückgaben).
- **Glocke, zwei Regeln (D2):** Termine („hat eine Erinnerung“) und Zeitblöcke („weicht vom Standard ab“) folgen bewusst verschiedenen Regeln. Das ist begründet, aber erklärungsbedürftig; die Sichtprüfung G7 (c) zeigt, ob der Wechsel der Marken nach einer Änderung des Standards irritiert.
- **Glocke, zwei Auflösungen (D2):** Die Marke und der Mitteilungsplan lösen die Terminliste getrennt auf (Zeichenpfad ohne Store). Laufen sie auseinander, zeigt die Glocke etwas anderes, als tatsächlich geplant wird; der Test `mark_agreesWithTheNotificationPlan` ist die Sicherung.
- **Glocke, Audit (D3):** Ein Symbol auf der durchscheinenden Füllung der Rasterblöcke kann im AX5/dunkel-Lauf als Kontrastbefund erscheinen (bekanntes Muster an den Rändern der durchscheinenden Leisten). Erst beheben (Farbe des Titels), keine Ausnahme für das Symbol. Die Erweiterung von `gridScreens` überträgt bestehende Ausnahmen auf einen weiteren Zustand desselben Bildschirms und ist im Pull Request zu begründen.
- **Glocke, UI-Test hängt an A2 (D3):** Die Tests setzen den Hinweis über die Zeile aus A2. Ändert A4 deren Verhalten für gewöhnliche Termine (nicht geplant), bricht D3; beide laufen in Welle 3 nebeneinander, der spätere Merge lässt `UI "EventReminderUITests EventReminderMarkUITests"` laufen.
