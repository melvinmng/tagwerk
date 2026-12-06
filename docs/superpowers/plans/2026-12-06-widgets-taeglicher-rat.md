# Rat des Tages (#364) und Planen-Widgets (#363) – Implementation Plan

> **For agentic workers:** Task für Task, jeweils mit TDD (erst der Test, dann der Code). Schritte als Checkbox (`- [ ]`). Umsetzer: Sonnet; Review durch die Hauptsitzung.

> **Status:** Stand 06.12.2026, nach den Entscheidungen des Nutzers vom selben Tag (WR1c, WR2b, WR3a, WR4b, WR5b, WR6b, WR7b, WR8a, WR9a; festes Startdatum; Deutsch und Englisch in derselben Runde). Nichts gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `eebe31d3` (Branch `feat/widgets-daily-advice`, Stand von `main` bei `db5b744f` plus Mockups). Alle Zeilenangaben wurden für diesen Plan im Quelltext nachgelesen; wo der Befund der Mockup-Datei nicht stimmte, steht das unter „Abweichungen vom Mockup-Befund“.

> **Issues:** [#363](https://github.com/melvinmng/tagwerk/issues/363) (mehr Widgets mit Einstieg ins Planen) und [#364](https://github.com/melvinmng/tagwerk/issues/364) (täglicher Rat aus den Carnegie-Lernkarten). Jeder Pull Request nennt `Refs #363` und/oder `Refs #364`. `Closes #363` steht nur im Pull Request von Strang C, `Closes #364` nur im Pull Request von Strang D (dem letzten).

**Goal:** Jeden Kalendertag zeigt Tagwerk eine der 30 Carnegie-Karten als „Rat des Tages“: als Abschnitt im Tagesstart und als Zeile in „Planen“ (WR1c), als Karte mit Vorder- und Rückseite (WR2b), in fester Reihenfolge nach Kalendertag (WR3a), mit einer Liste „Alle Karten“ (WR4b) und als eigenes Widget in klein, mittel und rechteckig auf dem Sperrbildschirm (WR5b). Dazu kommen drei Einstiege nach „Planen“: das Widget „Tagesplan“ groß und rund auf dem Sperrbildschirm sowie „Ungeplant“ klein (WR6b). Jedes Widget hat genau ein festes Ziel (WR7b), keines hat Tasten (WR8a). Der Rat hat Schalter in den Einstellungen und keine Mitteilung (WR9a). Alle Texte gibt es auf Deutsch und Englisch.

**Architecture:** Fünf Stränge auf eigenen Branches. Die Regeln liegen als reine Funktionen und Wertetypen in `TagwerkCore`: `AdviceDeck` (Karten aus einer JSON-Datei je Sprache), `AdviceRotation` (Karte aus dem Kalendertag, fester Anker), `SnapshotUnplanned` und `UnplannedRule` (Zahl und zwei Titel der ungeplanten Aufgaben), zwei neue Fälle in `AppRoute`. Die App bekommt ein kleines `AdviceModel` (Schalter, Tageskarte, „heute ausgeblendet“, „angesehen“) und drei Ansichten (Kartenansicht, Liste, Zeile in „Planen“); das Blatt hängt am vorhandenen Blatt-Platz der Routinen in `RootView`. Die Widget-Erweiterung bekommt drei neue Einträge im bestehenden `WidgetBundle`; es entsteht kein neues Ziel. Das Rat-Widget liest keinen Plan-Schnappschuss, sondern rechnet die Karte aus dem Datum und liest nur den Hauptschalter aus den `UserDefaults` der App Group (`ControlState`). Die Plan-Widgets lesen weiter nur `widget-snapshot.json`; die Datei bekommt ein optionales Feld, die Schemaversion bleibt 1.

**Tech Stack:** Swift 6, SwiftUI (iOS 27), WidgetKit, SwiftData (nur neue Attribute in `AppSettings`), Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch), JSON-Ressourcen im Paket.

**Grundlagen:** Mockups `docs/superpowers/mockups/2026-12-06-widgets-taeglicher-rat-mockups.html`; Entscheidungsliste `docs/superpowers/plans/2026-12-06-widgets-taeglicher-rat-entscheidungen.md`; Kartentexte im Kommentar von #364 (30 Karten als JSON, Urheberrecht vom Nutzer geklärt, die Texte dürfen im öffentlichen Repo liegen); Formvorlage `2026-12-03-kalender-erinnerungen.md`.

**Nicht in diesem Plan:**
- WR3b/WR3c (gemischte Folge, Fortschritt), WR4c (Favoriten, „Nächste Karte“), WR5c (Zeile im Widget „Heute“), WR6c (Widget „Woche“), WR7c (Routen mit Parameter), WR8b/WR8c (Tasten in Widgets), WR9b/WR9c (Mitteilungen).
- Eigene Kartensätze, eine Auswertung („wie oft angesehen“), Apple-Watch-Komplikation.
- Änderungen an den bestehenden Widgets „Als Nächstes“ und „Heute“.
- Ganztägige Einträge im Widget „Tagesplan“ (die bestehenden Widgets zeigen sie auch nicht).

## Entscheidungen (Nutzer, 06.12.2026)

| Kürzel | Entschieden | Folge für die Umsetzung |
|---|---|---|
| WR1c | Abschnitt im Tagesstart und Zeile in „Planen“ | Abschnitt in `MorningSheet` vor „Fokus“, Zeile `AdviceRow` im Kopf von „Planen“ unter den Routine-Karten; beide nur am heutigen Tag. |
| WR2b | Vorder- und Rückseite | Eine Ansicht `AdviceCardView` mit Zustand `isFlipped`; vorne Teil, Nummer, Titel, Prüffrage, „Antwort zeigen“; hinten Merksatz, Kernidee, „Warum es wirkt“, „Heute ausprobieren“. |
| WR3a | Feste Reihenfolge 1–30 nach Kalendertag, danach von vorn | `AdviceRotation.cardNumber(on:)`, ohne gespeicherten Fortschritt. |
| WR4b | Liste „Alle Karten“ | `AdviceListPage` in vier Abschnitten; erreichbar aus der Karte und aus Einstellungen › Routinen. Nur lesen. |
| WR5b | Eigenes Widget „Rat des Tages“: klein, mittel, Sperrbildschirm rechteckig | `AdviceWidget`, Art `tagwerk.advice`, eigener `AdviceTimelineProvider` ohne Schnappschuss. |
| WR6b | „Tagesplan“ groß und rund auf dem Sperrbildschirm, „Ungeplant“ klein | `DayPlanWidget` (`tagwerk.dayPlan`), `UnplannedWidget` (`tagwerk.unplanned`); neues optionales Feld `unplanned` im Schnappschuss. |
| WR7b | Feste Ziele je Widget | `AppRoute.planUnplanned` (`plan/unplanned`), `AppRoute.adviceToday` (`advice/today`); „Tagesplan“ nutzt `plan/today`. |
| WR8a | Keine Tasten | Jedes neue Widget hat genau ein `widgetURL`, keine `Link`- und keine `Button(intent:)`-Flächen. |
| WR9a | Nur Schalter, keine Mitteilung | Abschnitt „Rat des Tages“ in `RoutineSettingsView`; `NotificationBudget` bleibt unberührt. |
| Startdatum | Festes Datum statt Einschalttag | Karte 1 fällt auf Montag, 7. Dezember 2026 (`AdviceRotation.anchor`). Das Widget braucht aus der App nur den Hauptschalter. |
| Sprache | Deutsch und Englisch in derselben Runde | Strang E übersetzt alle 30 Karten (6 Textfelder) und die 4 Teilnamen; ohne E wird #364 nicht geschlossen. |
| Name | „Rat des Tages“ | Englisch „Daily advice“ (Vorschlag, A1). |

## Annahmen

| Nr. | Status | Frage | So geplant | Begründung | Wenn anders |
|---|---|---|---|---|---|
| **A1** | bestätigt (Nutzer, 06.12.2026) | Englischer Name | „Daily advice“ (Widget-Kopf „Daily advice · 7“, Galerie „Daily advice“) | Kurz genug für den Kopf des kleinen Widgets; „Advice of the day“ bräche dort um, „Tip of the day“ klänge nach Bedienhinweis der App. | Nur Texte in `scripts/translations/en.json`. |
| **A2** | bestätigt (Nutzer, 06.12.2026) | Schalter (WR9a) | Wie im Bild WR9a gezeichnet: Hauptschalter „Rat des Tages“, darunter „Im Tagesstart anzeigen“ und „In Planen anzeigen“. Das Widget folgt nur dem Hauptschalter. | Das angenommene Bild zeigt drei Schalter; mit WR1c sind zwei Orte getrennt abschaltbar, wie heute „In Planen anzeigen“ für die Routinen (`RoutineSettingsView.swift:105`). | Nur ein Schalter: zwei Felder und zwei Zeilen entfallen (Task B1, B6), sonst nichts. |
| **A3** | gesetzt | Anker | 7. Dezember 2026 = Karte 1. Tage vor dem Anker laufen rückwärts weiter (6. Dezember 2026 = Karte 30), es gibt keinen Tag ohne Karte. | Der Quelltext legt keinen besseren Anker nahe: Es gibt kein Installationsdatum, das App und Widget ohne geteilten Wert gleich läsen. Ein Montag als Anker lässt Teil 1 (Karten 1–3) am Wochenanfang beginnen. | Eine Konstante in `AdviceRotation`. |
| **A4** | gesetzt | Voreinstellung | Nach dem Update eingeschaltet (alle drei Schalter an). In UI-Tests ist der Rat aus, solange das Startargument `-TagwerkUITestAdvice` fehlt. | Abgeschaltet würde der Rat nicht gefunden (Bild WR9). Die Ausnahme im UI-Testmodus hält die bestehenden Audits und Lagetests von „Planen“ stabil (eine neue Zeile verschöbe alles darunter). | — |
| **A5** | gesetzt | Zeile in „Planen“ | Nur in der Tagesansicht von heute; „×“ blendet sie bis zum nächsten Tag aus; nach dem Umdrehen der Karte steht „angesehen“ statt „Karte n von 30“. Die Zeile wartet nicht auf andere Karten: Sie steht unter Tagesstart/Fokus und Wochenplanung. | Bilder WR1a/WR1c. Beide Tageswerte sind Tagesschlüssel in `AppSettings` wie `weekPlanningCardDismissedDayKey` (`AppSettings.swift:141`) und nicht Teil der Sicherung. | — |
| **A6** | gesetzt | Ziel `advice/today` bei abgeschaltetem Rat | Der Link öffnet Einstellungen › Routinen (`SettingsDestination.routines`), kein Blatt. Das Widget zeigt dann „In Tagwerk einschalten“. | Der Tipp führt dorthin, wo sich der Zustand ändern lässt. Der Link schreibt nichts (Link-Regel). | Alternativ nur „Planen heute“: eine Zeile in `RootView`. |
| **A7** | gesetzt | „Ungeplant“ | Dieselbe Regel wie die Ablage (`PlanningModel.swift:385`): offene Aufgaben ohne Tag oder mit einem Tag vor heute. Die zwei Titel folgen `sortedTasks` (Fälligkeit, Priorität, Quelle, Titel). | Widget und Ablage dürfen nie verschiedene Zahlen nennen; die Regel wird deshalb nach `TagwerkCore` gezogen und von beiden benutzt. | — |
| **A8** | bestätigt (Nutzer, 06.12.2026), Abweichung vom Bild | Ziel `plan/unplanned` | „Planen“ in der Wochenansicht der laufenden Woche mit der Ablage „Ungeplant“ in mittlerer Höhe. | Die Ablage gibt es nur in Woche und Monat (`WeekView.swift:125`, `MonthView.swift:65`), nicht in der Tagesansicht; das Bild WR6b nimmt sie in „Planen“ allgemein an. Die Woche ist die Ansicht, in der man Aufgaben auf Tage zieht. | Ablage auch in die Tagesansicht: eigenes Vorhaben (Ziehen auf die Zeitleiste). |
| **A9** | gesetzt | Sprache der Karten | Folgt der Sprache der Oberfläche (`Bundle.main.preferredLocalizations`, wie `IntentServices.swift:159`), nicht der Rezept- oder Einkaufssprache. | Der Rat ist Oberfläche, kein Inhalt des Nutzers. Gilt gleich in App und Widget-Erweiterung. | — |
| **A10** | gesetzt | Sperrbildschirm | Kartentexte sind nicht persönlich und werden nicht verborgen. Die Zahl im runden „Tagesplan“ bleibt sichtbar (nur eine Zahl, kein Titel). Titel in „Tagesplan“ und „Ungeplant“ tragen `privacySensitive()` wie in den bestehenden Widgets. | Bild WR5 („nicht persönlich“); `WidgetViews.swift:98, 126`. | — |

**A1**, **A2** und **A8** hat der Nutzer am 06.12.2026 bestätigt; die übrigen Annahmen sind gesetzt.

## Global Constraints

- **Texte der Oberfläche:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine neuen und geänderten Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`. Texte aus `TagwerkCore` stehen im Katalog des Pakets (`Sources/TagwerkCore/Resources/Localizable.xcstrings`), Texte der App in `app/Tagwerk/Localizable.xcstrings`, Texte der Widgets in `app/TagwerkWidget/Localizable.xcstrings`. Kataloge nie von Hand zusammenführen: Quelltext zusammenführen, Skripte neu laufen lassen.
- **Kartentexte:** stehen nicht im Katalog, sondern in `AdviceCards.de.json` und `AdviceCards.en.json` (Begründung in der Ausgangslage). Keine Ansicht enthält einen Kartentext als Literal.
- **Mitteilungen:** `NotificationBudget` bleibt 44/17/1/2. Kein Task plant eine Mitteilung.
- **Schnappschuss:** `WidgetSnapshot.currentSchemaVersion` bleibt 1. Neue Felder sind optional, stehen am Ende des Typs und haben Standardwerte in `init`. Eine Datei von vor diesem Plan muss unverändert lesbar sein; eine neue Datei muss von den bestehenden Widgets gelesen werden (Tests in A3).
- **Gespeicherte Werte:** Neue Attribute in `AppSettings` nur mit Standardwert, am Blockende. In `BackupDTOs.swift` nur optionale Felder; Sicherungen von vor diesem Plan müssen sich wie vorher lesen lassen und den Rat eingeschaltet lassen (Test in B1). Die zwei Tagesschlüssel (A5) gehören nicht in die Sicherung.
- **Links:** `AppRoute` bleibt eine feste Liste ohne Parameter; Links navigieren nur und schreiben nie (`AppRoute.swift:3–4`). „Karte angesehen“ wird erst durch den Tipp auf „Antwort zeigen“ gesetzt, nie durch das Öffnen eines Links.
- **Navigation:** Auswahlseiten und Listen öffnen als Seite im Navigationsstapel (PR #202). Das Kartenblatt ist das einzige Blatt; „Alle Karten“ und eine Karte aus der Liste sind Seiten in dessen Stapel. Im Tagesstart dreht die Karte an Ort und Stelle; dort öffnet sich kein Blatt über dem Blatt.
- **Barrierefreiheit:** Neue Bildschirme laufen durch den Audit in Standardgröße und in AX5/dunkel. Texte dürfen umbrechen, nicht abschneiden; im Widget gelten feste Zeilengrenzen mit `minimumScaleFactor` nur für Kopfzeilen. Mit „Bewegung reduzieren“ blendet die Karte über statt zu drehen. Ein neuer Eintrag in `AuditAllowlist.swift` nur mit Elementmuster, Bildschirmname und schriftlichem Grund.
- **UI-Tests und CI:** Jede neue UI-Testklasse bekommt eine Zeile in `app/TagwerkUITests/ui-test-durations.txt` (Schätzwert, nach dem ersten CI-Lauf aus den Zeilen „started“/„passed“ nachmessen). Jeder Audit ist eine eigene Testmethode mit frischem Start, keine Erweiterung von `testAuditDefaultSize`. Vor einem Audit auf einer gescrollten Seite `scrollPageClearOfBarEdges` benutzen. UI-Tests prüfen Kennungen und feste Oberflächentexte, nie den Wortlaut einer Karte.
- **Datenschutz:** Durch diesen Plan geht nichts Neues an Apple, GitHub oder ChatGPT. In die App Group kommen ein Wahrheitswert (Hauptschalter) sowie Zahl und zwei Titel ungeplanter Aufgaben; Aufgabentitel liegen dort heute schon als Einträge von Zeitblöcken.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Commits im Stil `feat: …`/`fix: …`, ohne Hinweis auf KI, ohne Co-Authored-By. Branches ohne Präfix `claude/`. Commit-Nachrichten nennen keine Issue-Nummer mit einem schließenden Schlüsselwort.
- Neue Parameter haben Standardwerte; bestehende Aufrufer und Tests bleiben gültig.
- Höchstens zwei Xcode-Umsetzer gleichzeitig; Simulatoren nach dem Lauf löschen (`scripts/clean-test-env.sh`).

**Testbefehle:**

- `FAST` = `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`; nach jedem Task, erwartet `ALL TESTS PASSED`.
- `UI <Klassen>` = `TAGWERK_UI_ONLY="<Klassen>" app/test-all.sh`; nach jedem Task, der einen Bildschirm ändert.
- `ALL` = `app/test-all.sh`; am Ende jedes Strangs und vor dem Merge.
- Einzelne Suite: `cd app/Packages/TagwerkCore && swift test --filter <Suite>`.

## Abweichungen vom Mockup-Befund (nachgelesen)

| Mockup-Aussage | Stand im Code | Folge |
|---|---|---|
| „Ein Tipp öffnet ‚Planen‘ mit aufgezogener Schublade ‚Ungeplant‘“ (WR6b) | `UnplannedDrawer` hängt nur an Woche und Monat (`WeekView.swift:125`, `MonthView.swift:65`); die Tagesansicht hat keine Ablage. Die Höhe ist ein privater `@State` (`UnplannedDrawer.swift:9`) und von außen nicht setzbar. | `plan/unplanned` öffnet die Wochenansicht (A8); die Ablage bekommt eine Anforderung über das Modell (Task C2). |
| „Das Rat-Widget braucht aus der App Startdatum und Hauptschalter“ | Mit dem festen Anker entfällt das Startdatum. | Nur ein Wahrheitswert in `ControlState` (Task B1). |
| Beispiel „6. Dezember 2026 = Karte 7“ | Mit dem Anker 7. Dezember 2026 ist der 6. Dezember Karte 30, der 13. Dezember Karte 7. | Die Bilder bleiben gültig, nur das Datum der Beispielkarte nicht. |
| „Am Abend zeigt die große Fläche ‚Morgen‘ wie die bestehenden Widgets“ | Bestätigt: `WidgetSnapshot.upcoming` (`WidgetSnapshot.swift:235–243`) liefert die Einträge von morgen, wenn heute nichts mehr ansteht. | „Tagesplan“ nutzt dieselbe Funktion; für „+ n weitere“ fehlt ihr die Gesamtzahl (Task A3). |
| „‚Tagesplan‘ rund: Zahl der heute noch offenen Einträge“ | Der Schnappschuss hält höchstens 12 Einträge mit Uhrzeit je Tag (`WidgetSnapshot.swift:109`). | Die Zahl ist auf 12 begrenzt; an Tagen mit mehr Einträgen zeigt das runde Widget höchstens 12. Hingenommen, im Test festgehalten. |

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/Tagwerk/`, `app/TagwerkWidget/` bzw. `app/Packages/TagwerkCore/Sources/TagwerkCore/`.

| Stelle | Ist |
|---|---|
| `TagwerkCore/AppRoute.swift:5–24, 29–33` | Feste Liste, zwölf Fälle; nach Planen führt nur `planToday`. Abfrageteile werden verworfen. |
| `App/AppRouter.swift:52–58` | Vollständige `switch`-Anweisung über alle Routen; ein neuer Fall bricht den Build, bis er zugeordnet ist. |
| `App/RootView.swift:283–316` | `openRouterTarget` schließt offene Blätter und verzweigt je Route; Routinen öffnen über `presentRoutine(afterSheetClosed:)` (`:337`). |
| `App/RootView.swift:32` | Ein Blatt-Platz für `RoutinesModel.Sheet` (`RoutinesModel.swift:19–35`: `start`, `evening`, `leftover`, `week`). |
| `Planning/DayView.swift:117–124` | Kopf von „Planen“: `PlanIntakeLine`, `RoutineCard`, `WeekPlanningCard` (beide nur Tagesansicht von heute), `DeadlineCard`, `DeadlineSuggestionCard`, `CapacityCard`. |
| `Routines/WeekPlanningCard.swift:9–31` | Muster einer Zeile mit „×“ (44 × 44 Punkte, Etikett „Heute ausblenden“), `thinMaterial`, Radius 14. |
| `Routines/RoutinesModel.swift:340–354`, `Persistence/AppSettings.swift:141` | „Heute ausgeblendet“ als Tagesschlüssel in den Einstellungen, nicht in der Sicherung. |
| `Routines/MorningSheet.swift:43–63` | Reihenfolge: Dream Log, „Dankbar für“, Brain Dump, Zeit mit Gott, Gewicht, Fokus (nur heute). Der UI-Test `RoutineUITests.testMorningSheetOrder` (`:68–79`) prüft die ersten drei. |
| `Routines/RoutineSettingsView.swift:73–109` | Abschnitte „Tagesstart“, „Wochenplanung“, „Planen“ mit Schaltern auf `environment.settings`. |
| `Backup/BackupDTOs.swift:1463, 1601, 1717` | Muster für ein optionales Einstellungsfeld in der Sicherung (`morningWeightEnabled`). |
| `Controls/Shared/ControlState.swift:27–46` | Werte in den `UserDefaults` der App Group, von App und Widget-Erweiterung gelesen (`project.yml:92` bindet den Ordner in beide Ziele ein). Tests: `TagwerkTests/ControlStateTests.swift`. |
| `TagwerkWidget/TagwerkWidgetBundle.swift:6–19, 22–46` | Zwei Widgets (`tagwerk.nextUp`: klein, rechteckig, einzeilig; `tagwerk.today`: mittel) und sieben Controls. Groß und rund fehlen. |
| `TagwerkWidget/SnapshotProvider.swift:26–54` | Liest nur die Schnappschuss-Datei; Zeitachse aus `timelineDates`, Ende `.atEnd`. Beispielinhalt für die Galerie in `WidgetSnapshot.sample` (`:56–75`). |
| `TagwerkWidget/WidgetViews.swift:6–61` | `WidgetContent` leitet aus dem Schnappschuss `stale`, `upcoming`, `tomorrow`, `nothingLeft` ab; Texte „Tagwerk öffnen, um den Plan zu laden“, „Heute nichts mehr geplant“. |
| `TagwerkCore/WidgetSnapshot.swift:62–82, 106–124` | `SnapshotDay` mit optionalen Feldern (`eventCount`, `blockCount`, `habits`), `WidgetSnapshot` mit `schemaVersion`, `createdAt`, `days`. |
| `WidgetSnapshot.swift:149–160` | `replacingToday` ersetzt nur Ernährung und Zähler, wenn die Aufgabenquellen nicht geladen sind; der Planteil bleibt. |
| `App/AppEnvironment.swift:1278–1284, 1314–1327` | `makeSnapshot` baut drei Tage; `writeSnapshot` schreibt den Planteil nur bei `taskList.allSourcesSettled`. |
| `Widget/WidgetSnapshotWriter.swift:35, 45–67` | Lädt alle Zeitachsen neu, wenn sich der Inhalt (ohne Zeitstempel) geändert hat. |
| `Planning/PlanningModel.swift:154, 352–353, 385` | `unplanned` entsteht beim Laden aus allen Zuordnungen: `open.filter { allAssignments[$0.id].map { $0 < today } ?? true }`. |
| `Planning/UnplannedDrawer.swift:9, 14–24, 28` | Drei Höhen (`collapsed` 64, `medium` 320, `large` 560), privater Zustand; die Ablage erscheint nur, wenn es ungeplante Aufgaben gibt. |
| `TagwerkCore/TaskSections.swift:59–73` | `sortedTasks`: Fälligkeit, Priorität, Quelle, Titel. |
| `TagwerkCore/Package.swift:16–17`, `ShoppingClassifier.swift:117`, `BibleVerseCounts.swift:42` | Ressourcen des Pakets (`.process("Resources")`), JSON wird über `Bundle.module.url(forResource:withExtension:)` gelesen. |
| `Intents/IntentServices.swift:159` | Sprache der Oberfläche: `Bundle.main.preferredLocalizations.first?.hasPrefix("en")`. |
| `scripts/sync-strings.sh:4–5, 116` | Katalogschlüssel kommen aus den `.stringsdata` des Compilers, also nur aus Zeichenketten-Literalen im Quelltext. |
| `App/UITestMode.swift:22–35` | Startargumente des UI-Testmodus (`-TagwerkUITestNow`, `-TagwerkUITestWeekday`, …). |
| `TagwerkUITests/RoutineUITests.swift:8` | Links werden nicht in UI-Tests geprüft, sondern in `AppRouteTests` und `AppRouterTests`. |
| `TagwerkUITests/ui-test-durations.txt`, `.github/workflows/tests.yml:148` | 4 Shards, je etwa 2430 s; Gewichte je Klasse (`RoutineUITests` 390, `PlanUITests` 235, `SettingsNavigationUITests` 150). |

### Wo die Kartentexte liegen (Entscheidung dieses Plans)

**Zwei JSON-Dateien im Paket `TagwerkCore`**, `Resources/AdviceCards.de.json` und `Resources/AdviceCards.en.json`, nicht der String-Katalog. Gründe:

1. Der Katalog wird aus Literalen im Quelltext erzeugt (`sync-strings.sh`). 184 Kartentexte müssten als 184 Swift-Literale im Code stehen; die Karten sind aber Daten.
2. Im Katalog ist der deutsche Text der Schlüssel. Jede Korrektur an einer deutschen Karte änderte den Schlüssel und ließe die englische Fassung verwaisen.
3. Eine Datei je Sprache hält Karte und Übersetzung als Ganzes zusammen; der Übersetzer arbeitet Feld für Feld an derselben Struktur, und ein Test vergleicht beide Dateien (gleiche Nummern, gleiche Teile, kein leeres Feld, Längengrenzen).
4. Das Paket ist schon Abhängigkeit der Widget-Erweiterung (`project.yml:94`); es entsteht keine doppelte Datei.

Was dadurch fehlt: `check-strings.py --require-english` sieht die Karten nicht. Der Test `AdviceDeckTests` übernimmt diese Prüfung (Task A1, E1). Die Texte der Oberfläche um die Karte herum („Rat des Tages“, „Antwort zeigen“, „Kernidee“, …) stehen wie alle anderen im Katalog.

Die Sprache wählt der Aufrufer: `AdviceDeck.shared(for: AdviceLanguage.current)`; `AdviceLanguage.current` liest `Bundle.main.preferredLocalizations` (A9). Fehlt die englische Datei oder ist sie unlesbar, fällt `AdviceDeck` auf Deutsch zurück; so bleiben die Stränge B bis D unabhängig von E baubar.

## Stränge, Branches und Dateien

| Strang | Branch | Inhalt | Xcode-Umsetzer | Issue | Aufwand |
|---|---|---|---|---|---|
| **A** Kern | `feat/advice-core` | Karten (deutsch), Wechselregel, Routen, Schnappschuss-Felder, Regel „ungeplant“ | ja | Refs #363, #364 | 5 h |
| **E** Englische Karten | `feat/advice-cards-english` | Übersetzung der 30 Karten und 4 Teilnamen, Prüfungen | nein (nur `swift test` im Paket) | Refs #364 | 3 h |
| **B** Rat in der App | `feat/advice-in-app` | Einstellungen, Modell, Karte, Liste, Zeile in „Planen“, Abschnitt im Tagesstart, Ziel `advice/today` | ja | Refs #364 | 10 h |
| **C** Planen-Widgets | `feat/plan-widgets` | „Tagesplan“ groß und rund, „Ungeplant“ klein, Ziel `plan/unplanned` | ja | **Closes #363** | 9 h |
| **D** Rat-Widget | `feat/advice-widget` | „Rat des Tages“ klein, mittel, rechteckig; Ergebnisse der Geräteprüfung | ja | **Closes #364** | 5 h |
| **Z** Geräteprüfung | — | Nutzer am iPhone, Checkliste unten | — | — | 1 h (Nutzer) |

Summe: 32 Stunden Umsetzung, dazu Review je Pull Request.

Dateien je Strang (neu = **fett**):

- **A:** **`TagwerkCore/AdviceCard.swift`**, **`TagwerkCore/AdviceDeck.swift`**, **`TagwerkCore/AdviceRotation.swift`**, **`TagwerkCore/UnplannedRule.swift`**, **`TagwerkCore/Resources/AdviceCards.de.json`**, `TagwerkCore/AppRoute.swift`, `TagwerkCore/WidgetSnapshot.swift`, `App/AppRouter.swift`, `App/RootView.swift` (nur zwei vorläufige Fälle), `Planning/PlanningModel.swift` (Regel benutzen); Tests **`AdviceDeckTests.swift`**, **`AdviceRotationTests.swift`**, **`UnplannedRuleTests.swift`**, `AppRouteTests.swift`, `WidgetSnapshotTests.swift`, `AppRouterTests.swift`.
- **E:** **`TagwerkCore/Resources/AdviceCards.en.json`**, `AdviceDeckTests.swift`.
- **B:** **`Advice/AdviceModel.swift`**, **`Advice/AdviceCardView.swift`**, **`Advice/AdviceSheet.swift`**, **`Advice/AdviceListPage.swift`**, **`Advice/AdviceRow.swift`**, `Persistence/AppSettings.swift`, `Backup/BackupDTOs.swift`, `Controls/Shared/ControlState.swift`, `App/AppEnvironment.swift`, `App/RootView.swift`, `App/UITestMode.swift`, `Routines/RoutinesModel.swift` (Fall `advice` im Blatt), `Routines/MorningSheet.swift`, `Routines/RoutineSettingsView.swift`, `Planning/DayView.swift`, Kataloge; Tests **`AdviceModelTests.swift`**, `BackupTests.swift`, `ControlStateTests.swift`, **`AdviceUITests.swift`**, **`AccessibilityAuditAdviceUITests.swift`**, `RoutineUITests.swift`, `ui-test-durations.txt`, `nightly-only.txt`.
- **C:** **`TagwerkWidget/DayPlanWidget.swift`**, **`TagwerkWidget/UnplannedWidget.swift`**, `TagwerkWidget/TagwerkWidgetBundle.swift`, `TagwerkWidget/SnapshotProvider.swift` (Beispielinhalt), `TagwerkWidget/WidgetViews.swift` (`WidgetContent`), `App/AppEnvironment.swift` (Schnappschuss), `Planning/PlanningModel.swift`, `Planning/UnplannedDrawer.swift`, `App/RootView.swift`, Katalog des Widgets; Tests `WidgetSnapshotTests.swift`, `WidgetSnapshotWriterTests.swift`, **`UnplannedDrawerRequestTests.swift`**, `PlanUITests.swift` (ein Test).
- **D:** **`TagwerkWidget/AdviceWidget.swift`**, **`TagwerkWidget/AdviceTimelineProvider.swift`**, `TagwerkWidget/TagwerkWidgetBundle.swift`, Katalog des Widgets, `TagwerkWidget/InfoPlist.xcstrings` nur falls dort Widget-Namen stehen (nachlesen); Tests `AdviceRotationTests.swift` (Zeitachse).

## Reihenfolge und Abhängigkeiten

```
Welle 1:  A (Xcode)            E (Text, startet nach Task A1)
Welle 2:  B (Xcode)   C (Xcode)        ← beide von main nach dem Merge von A
Welle 3:  D (Xcode)                    ← von main nach dem Merge von B, C und E
          Z (Nutzer am Gerät)          ← am Stand von D vor dessen Merge
```

- **Merge-Reihenfolge:** A → E → B → C → D. B und C dürfen in beliebiger Reihenfolge gemergt werden; wer als Zweiter kommt, führt `main` zusammen und lässt die Katalog-Skripte neu laufen.
- **Gleichzeitige Xcode-Umsetzer:** Welle 1 einer (A), Welle 2 zwei (B, C), Welle 3 einer (D). E baut nichts in Xcode und zählt nicht mit.
- **Warum A die Routen samt `AppRouter` und `RootView` anlegt:** Beide Routen brechen die `switch`-Anweisungen in `AppRouter.swift:52–58` und `RootView.swift:300–315`. A trägt sie mit vorläufigem Ziel ein (beide öffnen „Planen heute“); B ersetzt die Zeile von `adviceToday`, C die von `planUnplanned`. So berühren B und C in `RootView` verschiedene Zeilen.
- **Gemeinsame Dateien von B und C:** `AppEnvironment.swift` (B: Schalter in die App Group; C: `makeSnapshot`), `RootView.swift` (je ein Fall), `app/Tagwerk/Localizable.xcstrings`. Kein Task ändert dieselbe Funktion.
- **D nach B:** D braucht den Schalter in `ControlState` und das Ziel `advice/today`. D nach C: Beide ändern `TagwerkWidgetBundle.swift` und den Katalog des Widgets.
- **Issues:** `Closes #363` im Pull Request von C. `Closes #364` im Pull Request von D, erst wenn E gemergt ist und die Ergebnisse von Z im Pull Request stehen.
- **UI-Tests je Strang:** je Commit `FAST`, am Strangende und vor dem Merge `ALL`.

---

## Strang A: Kern

### Task A1: Karten und Stapel (deutsch)

**Dateien:** `AdviceCard.swift`, `AdviceDeck.swift`, `Resources/AdviceCards.de.json`, `AdviceDeckTests.swift`.

- [ ] `AdviceCards.de.json` aus dem JSON im Kommentar von #364 übernehmen, Wortlaut unverändert. Aufbau der Datei: `{ "parts": [{ "number": 1, "name": "…" }, …], "cards": [{ "number": 1, "part": 1, "title": "…", "question": "…", "motto": "…", "idea": "…", "reason": "…", "practice": "…" }, …] }`. Zuordnung der Felder: `nr → number`, `teil → part`, `titel → title`, `frage → question`, `merksatz → motto`, `kernidee → idea`, `warum → reason`, `praxis → practice` (das Feld heißt in der Vorlage `praxis`, nicht `praxistipp`). Teilnamen aus dem Kommentar: „Grundregeln im Umgang mit Menschen“, „Sechs Wege, sympathisch zu wirken“, „Andere für die eigene Sicht gewinnen“, „Führen, ohne zu verletzen“.
- [ ] `AdviceCard` (`Sendable, Hashable, Codable, Identifiable`, `id` = `number`) und `AdvicePart` (`number`, `name`).
- [ ] `AdviceLanguage` (`de`, `en`) mit `static var current` (aus `Bundle.main.preferredLocalizations`) und `init(preferredLocalizations: [String])` für Tests.
- [ ] `AdviceDeck`: `cards`, `parts`, `card(number:)`, `part(of:)`, `cards(in:)`; `static func load(_ language:, bundle: Bundle = .module) -> AdviceDeck?` und `static func shared(for:) -> AdviceDeck` (einmal je Sprache geladen, Rückfall auf Deutsch; ist auch Deutsch unlesbar, ein leerer Stapel, den die Aufrufer als „kein Rat“ behandeln). `AdviceDeck.count` ist die Zahl der Karten; kein Aufrufer schreibt 30 als Literal.

**Tests (`AdviceDeckTests`):** 30 Karten, Nummern 1–30 lückenlos; Teile 1–4 mit 3, 6, 12 und 9 Karten; kein leeres und kein nur aus Leerzeichen bestehendes Feld; Merksatz höchstens 32 Zeichen, Titel höchstens 60, Prüffrage höchstens 80, übrige Felder höchstens 130 (deutsche Höchstwerte heute: 30, 55, 71, 121); Karte 7 hat den Merksatz „Zuhören schlägt Reden“; unbekannte Nummer liefert `nil`; `AdviceLanguage(preferredLocalizations: ["en-GB", "de"])` ist `.en`, `["fr"]` ist `.de`; `shared(for: .en)` liefert ohne englische Datei den deutschen Stapel.

### Task A2: Wechselregel

**Dateien:** `AdviceRotation.swift`, `AdviceRotationTests.swift`.

- [ ] `AdviceRotation.anchor = PlanDay(year: 2026, month: 12, day: 7)`.
- [ ] `static func cardNumber(on day: PlanDay, count: Int) -> Int`: Tage zwischen Anker und `day` als reine Kalendertage (gregorianischer Kalender in UTC, damit weder Zeitzone noch Sommerzeit zählen), dann `((tage mod count) + count) mod count + 1`. `count < 1` liefert 1.
- [ ] `static func timelineDates(from date: Date, calendar: Calendar, days: Int = 7) -> [Date]`: `date` und die folgenden Mitternächte in der Zeitzone des Kalenders (für das Widget in Strang D).

**Tests:** 7.12.2026 → 1; 8.12.2026 → 2; 5.1.2027 → 30; 6.1.2027 → 1; 6.12.2026 → 30; 7.11.2026 → 1; ein Tag im März 2027 vor und nach der Zeitumstellung zählt je einen Schritt weiter; 29.2.2028 wird als eigener Tag gezählt; `timelineDates` liefert sieben aufsteigende Zeitpunkte, der zweite ist die nächste Mitternacht, auch am Tag der Zeitumstellung.

### Task A3: Routen und Schnappschuss

**Dateien:** `AppRoute.swift`, `AppRouter.swift`, `RootView.swift`, `WidgetSnapshot.swift`, `UnplannedRule.swift`, `PlanningModel.swift`, Tests.

- [ ] `AppRoute`: `case planUnplanned = "plan/unplanned"` und `case adviceToday = "advice/today"`, je mit einem Satz Kommentar.
- [ ] `AppRouter.open`: beide Fälle in die Zeile ohne Vorbelegung (`:57`). `RootView.openRouterTarget`: beide vorläufig `showDay(environment.planning.today)` mit dem Kommentar, welcher Strang die Zeile ersetzt.
- [ ] `UnplannedRule.isUnplanned(assignedDay: PlanDay?, today: PlanDay) -> Bool` (ohne Tag oder Tag vor heute); `PlanningModel.swift:385` ruft sie auf, Verhalten unverändert.
- [ ] `SnapshotUnplanned` (`Sendable, Hashable, Codable`): `count: Int`, `titles: [String]`; `static let maximumTitles = 2`; `static func make(open: [TaskItem], assignments: [TaskID: PlanDay], today: PlanDay, calendar: Calendar) -> SnapshotUnplanned` (filtert mit `UnplannedRule`, sortiert mit `sortedTasks`, nimmt die ersten zwei Titel). Den Schlüsseltyp der Zuordnungen aus `PlanStore.assignments(in:)` übernehmen.
- [ ] `WidgetSnapshot`: neues Feld `public var unplanned: SnapshotUnplanned?` am Ende, in `init` und `make` als Parameter mit Standardwert `nil`. `replacingToday` lässt das Feld stehen (es gehört zum Planteil).
- [ ] `WidgetSnapshot.Upcoming`: neues Feld `totalCount: Int` (alle noch ausstehenden Einträge des gezeigten Tages vor der Grenze `limit`), in `upcoming(at:calendar:limit:)` gefüllt.
- [ ] `WidgetSnapshot.unplanned(at:calendar:) -> SnapshotUnplanned?`: nur solange der Schnappschuss den Tag von `date` beschreibt (wie `intake(at:)`).
- [ ] `WidgetSnapshot.openCount(at:calendar:) -> Int?`: Einträge mit Uhrzeit von heute, die noch nicht zu Ende sind (dieselbe Bedingung wie `upcoming`, `:237`); `nil`, wenn der Schnappschuss veraltet ist.

**Tests:** `AppRouteTests` (beide Adressen hin und zurück, Großschreibung, Abfrageteil wird verworfen); `AppRouterTests` (beide Routen ohne Vorbelegung, zweite Anfrage zählt); `UnplannedRuleTests` (ohne Tag, gestern, heute, morgen); `WidgetSnapshotTests`: Datei ohne `unplanned` (als festes JSON im Test) wird gelesen und liefert `nil`; Datei mit `unplanned` hin und zurück; der Fingerabdruck ändert sich mit Zahl oder Titeln; `replacingToday` behält `unplanned`; `make` begrenzt auf zwei Titel in der Reihenfolge von `sortedTasks`; `totalCount` bei 9 ausstehenden Einträgen und `limit` 7 ist 9; `openCount` zählt laufende und kommende Einträge, keine ganztägigen, höchstens 12, und ist `nil` bei veralteter Datei; `unplanned(at:)` ist `nil` bei veralteter Datei.

`FAST`, dann Pull Request `feat/advice-core` (`Refs #363`, `Refs #364`).

---

## Strang E: Englische Karten

### Task E1: Übersetzung der 30 Karten und 4 Teilnamen

**Dateien:** `Resources/AdviceCards.en.json`, `AdviceDeckTests.swift`.

- [ ] `AdviceCards.en.json` mit demselben Aufbau wie die deutsche Datei anlegen: 30 Karten mit je sechs Textfeldern und 4 Teilnamen (184 Texte).
- [ ] Qualitätskriterien, jedes Feld einzeln geprüft:
  1. **Treue:** Jede englische Aussage steht in der deutschen Karte. Nichts hinzufügen, nichts weglassen, keine Beispiele austauschen. Die Vorlage ist die deutsche Zusammenfassung, nicht das Buch.
  2. **Eigene Worte:** Kernidee, „Warum es wirkt“, Praxistipp, Prüffrage und Merksatz sind Übersetzungen der deutschen Zusammenfassung und keine Zitate aus der englischen Buchausgabe. Die Titel der Karten benennen das Prinzip; dass sie der bekannten englischen Formulierung nahekommen, ist unvermeidlich und zulässig (Urheberrecht vom Nutzer geklärt).
  3. **Muttersprachliches Englisch:** Natürliche Satzstellung, keine deutsche Wortfolge, keine falschen Freunde; britische oder amerikanische Schreibung einheitlich so, wie sie `scripts/translations/en.json` sonst verwendet (vor Beginn nachlesen und im Pull Request nennen).
  4. **Einheitliche Begriffe:** Eine Liste der wiederkehrenden Begriffe vorab festlegen und überall gleich verwenden (z. B. Anerkennung → „appreciation“, Schmeichelei → „flattery“, Kritik → „criticism“, Gegenüber → „the other person“). Die Liste steht im Pull Request.
  5. **Anrede und Ton:** Direkte Anrede („you“), Imperativ im Praxistipp, kurze Sätze wie im Deutschen; Merksätze ohne Punkt am Ende, wie im Deutschen.
  6. **Längen:** Merksatz höchstens 32 Zeichen (er steht groß im kleinen Widget), Titel höchstens 60, Prüffrage höchstens 80, übrige Felder höchstens 130.
  7. **Zeichen:** Typografische Anführungszeichen des Englischen (“ ”), Apostroph ’, kein „ “ aus dem Deutschen; Gedankenstrich wie in `en.json` üblich.
- [ ] Teilnamen: Vorschlag „Ground rules for dealing with people“, „Six ways to be likeable“, „Winning others over to your view“, „Leading without hurting“; der Übersetzer darf bessere wählen, sie müssen kurz genug für eine Abschnittsüberschrift bleiben.
- [ ] Zweiter Durchgang als Gegenlesen: jede Karte englisch lesen, ohne die deutsche daneben, und holprige Sätze glätten; danach jede Karte noch einmal gegen die deutsche auf Treue prüfen.

**Tests (`AdviceDeckTests`, parametrisiert über beide Sprachen):** alle Prüfungen aus A1 gelten für Englisch; beide Dateien haben dieselben Nummern und dieselbe Zuordnung Karte → Teil; kein englisches Feld ist zeichengleich mit dem deutschen (Schutz vor vergessenen Feldern); kein englisches Feld enthält „ß“, „ä“, „ö“, „ü“ oder „„“; `shared(for: .en)` liefert jetzt den englischen Stapel.

`cd app/Packages/TagwerkCore && swift test --filter AdviceDeckTests`, am Ende einmal `FAST` (durch die Hauptsitzung oder im CI). Pull Request `feat/advice-cards-english` (`Refs #364`). Die Hauptsitzung liest mindestens zehn Karten gegen (je Teil mindestens zwei).

---

## Strang B: Rat in der App

### Task B1: Einstellungen, Sicherung, Schalter in der App Group

**Dateien:** `AppSettings.swift`, `BackupDTOs.swift`, `ControlState.swift`, `AppEnvironment.swift`, `UITestMode.swift`, Tests.

- [ ] `AppSettings` (am Blockende, mit Kommentar): `adviceEnabled: Bool = true`, `adviceShowsInMorning: Bool = true`, `adviceShowsInPlan: Bool = true`, `adviceRowDismissedDayKey: String? = nil`, `adviceSeenDayKey: String? = nil` (die beiden letzten nicht in der Sicherung).
- [ ] `BackupDTOs`: drei optionale Felder nach dem Muster von `morningWeightEnabled` (`:1463, 1601, 1717`).
- [ ] `ControlState`: Schlüssel `advice.isEnabled`; `writeAdviceEnabled(_:) -> Bool` (liefert, ob sich der Wert geändert hat) und `isAdviceEnabled` (fehlender Schlüssel = eingeschaltet, damit das Widget vor dem ersten Start der App nach dem Update die Karte zeigt).
- [ ] `AppEnvironment`: beim Start und bei jeder Änderung von `settings.adviceEnabled` den Wert schreiben; hat er sich geändert, `WidgetCenter.shared.reloadTimelines(ofKind: "tagwerk.advice")` über eine einspritzbare Funktion (wie `reload` in `WidgetSnapshotWriter`). Die Art steht als Konstante `AdviceWidgetKind.identifier` in `Controls/Shared`, damit App und Widget sie teilen.
- [ ] `UITestMode`: `adviceArgument = "-TagwerkUITestAdvice"`; im UI-Testmodus ohne das Argument gilt der Rat als abgeschaltet (A4).

**Tests:** `BackupTests`: Hin- und Rückweg der drei Schalter; eine Sicherung ohne die Felder lässt alle drei eingeschaltet. `ControlStateTests`: fehlender Schlüssel = an; Schreiben meldet nur echte Änderungen. Ein Test in `AdviceModelTests` (B2) für das Neuladen: einmal je Änderung, nie bei gleichem Wert.

### Task B2: Modell

**Dateien:** `Advice/AdviceModel.swift`, `AdviceModelTests.swift`, `AppEnvironment.swift` (Eigenschaft `advice`).

- [ ] `@MainActor @Observable final class AdviceModel` mit `settings`, `now: () -> Date`, `calendar`, `deck: AdviceDeck`.
- [ ] `isEnabled`; `todayCard: AdviceCard?` (`AdviceRotation.cardNumber(on: today, count: deck.count)`, `nil` bei leerem Stapel oder abgeschaltetem Rat); `showsMorningSection` (`isEnabled && adviceShowsInMorning`); `showsPlanRow` (`isEnabled && adviceShowsInPlan` und nicht heute ausgeblendet); `isSeenToday`; `dismissRowToday()`; `markSeen()` (setzt den Tagesschlüssel; nur von „Antwort zeigen“ der Tageskarte aufgerufen); `rowSubtitle` („Rat des Tages · Karte 7 von 30“ bzw. „Rat des Tages · angesehen“); `positionText(_ card:)` („7 / 30“) und `partText(_ card:)` („Teil 2 · Sechs Wege, sympathisch zu wirken“).

**Tests (`AdviceModelTests`, mit fester Uhr):** Tageskarte am 7.12.2026 ist Karte 1; nach dem Vorstellen der Uhr um einen Tag Karte 2; „ausgeblendet“ und „angesehen“ gelten nur am selben Tag; Hauptschalter aus schaltet beide Orte ab; die Ortsschalter wirken einzeln; Texte für „angesehen“ und Position.

### Task B3: Kartenansicht, Blatt und „Alle Karten“

**Dateien:** `Advice/AdviceCardView.swift`, `Advice/AdviceSheet.swift`, `Advice/AdviceListPage.swift`, `RoutinesModel.swift`, `RootView.swift`.

- [ ] `AdviceCardView(card:, deck:, isFlipped: Binding<Bool>)`: Vorderseite mit Teil, Position, Titel (`.title2`, fett), Prüffrage, Taste „Antwort zeigen“ (`advice.showAnswer`); Rückseite mit Merksatz (hervorgehoben), drei Abschnitten „Kernidee“, „Warum es wirkt“, „Heute ausprobieren“ und der Taste „Frage zeigen“ zum Zurückdrehen. Drehung als 3D-Übergang; mit `accessibilityReduceMotion` Überblenden. Nach dem Umdrehen liegt der VoiceOver-Fokus auf dem Merksatz (`AccessibilityFocusState`). In einer `ScrollView`, damit die Rückseite in großen Schriftstufen vollständig lesbar bleibt; keine `lineLimit`.
- [ ] `AdviceSheet`: `NavigationStack`, Titel „Rat des Tages“, „Fertig“ schließt; zeigt die Tageskarte; darunter `NavigationLink` „Alle 30 Karten“ (Zahl aus `deck.count`) zu `AdviceListPage`. „Antwort zeigen“ ruft `markSeen()`.
- [ ] `AdviceListPage`: `List` mit einem Abschnitt je Teil (Überschrift „Teil n · Name“), Zeilen „n · Titel“, die Tageskarte mit der Marke „Heute“ (als Text, nicht nur Farbe); eine Zeile öffnet die Karte als Seite (`AdviceCardView`, eigener `isFlipped`-Zustand, ohne `markSeen`).
- [ ] `RoutinesModel.Sheet`: Fall `advice` mit Kennung `"advice"`; `RootView` zeigt dafür `AdviceSheet`. `AdviceModel.open()` setzt `routines.sheet = .advice`.
- [ ] `RootView.openRouterTarget`, Fall `.adviceToday`: bei eingeschaltetem Rat `showDay(today)` und `presentRoutine(afterSheetClosed:) { open advice }`; bei abgeschaltetem Rat Tab „Einstellungen“ mit dem Pfad `[.routines]` (A6).

**Tests:** Die Ansichten haben keine eigene Logik; geprüft werden sie in B7 (UI-Test und Audit). `AppRouterTests` bleibt unverändert gültig.

### Task B4: Zeile in „Planen“

**Dateien:** `Advice/AdviceRow.swift`, `Planning/DayView.swift`.

- [ ] `AdviceRow(model:)` nach dem Muster von `WeekPlanningCard`: Symbol `lightbulb.fill`, Titel der Karte (`.footnote`, halbfett, bis zu drei Zeilen), darunter `rowSubtitle`, rechts Chevron und „×“ (44 × 44 Punkte, Etikett „Heute ausblenden“). Die Fläche links vom „×“ ist eine Taste (`advice.row`), die das Blatt öffnet; VoiceOver liest „Rat des Tages, Karte 7 von 30: Titel, Taste“.
- [ ] `DayView.summary` (`:120–122`): `if model.scope == .day, plan.day == model.today { AdviceRow(model: environment.advice) }` nach `WeekPlanningCard`; die Zeile rendert nichts, wenn `showsPlanRow` falsch ist.
- [ ] Die Vorschau der Nachbarseiten (`pageContent(..., isPreview: true)`) darf die Zeile zeigen, aber nicht bedienbar machen; dem Muster der vorhandenen Karten folgen.

### Task B5: Abschnitt im Tagesstart

**Dateien:** `Routines/MorningSheet.swift`, `RoutineUITests.swift`.

- [ ] Neuer Abschnitt „Rat des Tages“ unmittelbar vor `focusSection` (`:62`), nur bei `day == model.today` und `environment.advice.showsMorningSection`: `AdviceCardView` in der Zeile, mit Position; „Antwort zeigen“ dreht an Ort und Stelle und ruft `markSeen()`. Kein Blatt, kein Link zur Liste (die Liste ist über die Zeile in „Planen“ und die Einstellungen erreichbar).
- [ ] `RoutineUITests.testMorningSheetOrder` bleibt gültig (im UI-Testmodus ist der Rat aus). Die Reihenfolge mit Rat prüft B7.

### Task B6: Einstellungen

**Dateien:** `Routines/RoutineSettingsView.swift`.

- [ ] Neuer Abschnitt „Rat des Tages“ zwischen „Wochenplanung“ und „Planen“: Schalter „Rat des Tages“ (`adviceEnabled`); wenn an: „Im Tagesstart anzeigen“, „In Planen anzeigen“ (A2) und `NavigationLink` „Alle 30 Karten“ zu `AdviceListPage` (als Seite im Stapel der Einstellungen). Fußtext: „Jeden Tag eine Karte aus den Carnegie-Lernkarten, in fester Reihenfolge. Heute: Karte n von 30.“
- [ ] Der Fußtext des Abschnitts „Planen“ (`:108`) bleibt; er beschreibt nur die Routinen.

### Task B7: UI-Tests und Audits

**Dateien:** `AdviceUITests.swift`, `AccessibilityAuditAdviceUITests.swift`, `ui-test-durations.txt`, `nightly-only.txt`.

- [ ] `AdviceUITests` (Start mit `-TagwerkUITestAdvice`), zwei kurze Tests:
  1. `testRowOpensCardFlipsAndListsAllCards`: Zeile in „Planen“ → Blatt → „Antwort zeigen“ → Abschnitt „Kernidee“ sichtbar → „Alle 30 Karten“ → 4 Abschnittsüberschriften, Marke „Heute“ vorhanden → „Fertig“ → Zeile zeigt „angesehen“.
  2. `testDismissHidesRowAndSettingsSwitchHidesAdvice`: „×“ entfernt die Zeile; in Einstellungen › Routinen ist der Abschnitt da; Hauptschalter aus entfernt die Unterschalter. Dazu der Tagesstart: Abschnitt „Rat des Tages“ steht vor „Fokus“ (im selben Test vor dem Ausschalten, um einen Start zu sparen).
- [ ] `AccessibilityAuditAdviceUITests`: `testAuditAdviceCard` (Blatt, Vorder- und Rückseite, Standardgröße) und `testAuditAdviceList` (Liste, Standardgröße), je eigene Methode mit frischem Start. Klasse `AccessibilityAuditAdviceLargeTextUITests` mit denselben zwei Teilen in AX5/dunkel; sie kommt in `nightly-only.txt` (wie die AX5-Varianten der Rezepte), damit die Shards der Pull Requests nicht wachsen.
- [ ] Die Zeile in „Planen“ wird in `AdviceUITests` mit geprüft (Lage: vollständig über der Zeitleiste, nicht unter der Navigationsleiste; `SystemBarOverlap` benutzen), nicht in den bestehenden Audit-Klassen von „Planen“; deren Starts bleiben ohne Rat.
- [ ] `ui-test-durations.txt`: `AdviceUITests 90`, `AccessibilityAuditAdviceUITests 150`, `AccessibilityAuditAdviceLargeTextUITests 150` (Schätzwerte, im Pull Request als solche nennen und nach dem ersten CI-Lauf nachmessen).

`ALL`, dann Pull Request `feat/advice-in-app` (`Refs #364`).

---

## Strang C: Planen-Widgets

### Task C1: Schnappschuss schreibt „Ungeplant“

**Dateien:** `Planning/PlanningModel.swift`, `App/AppEnvironment.swift`, `WidgetSnapshotWriterTests.swift`.

- [ ] `PlanningModel.snapshotUnplanned(today:) -> SnapshotUnplanned`: offene Aufgaben wie in `snapshotInput` (`:530`), Zuordnungen aus `planStore.assignments(in:)` über den ganzen Bereich (wie `:352–353`), dann `SnapshotUnplanned.make`. Liest nur, ändert weder `unplanned` noch `days`.
- [ ] `AppEnvironment.makeSnapshot` (`:1278`) übergibt das Ergebnis an `WidgetSnapshot.make`. Der Zweig ohne geladene Quellen (`:1321–1326`) lässt das Feld der vorhandenen Datei stehen (`replacingToday`, Task A3).
- [ ] Prüfen, dass jede Änderung einer Zuordnung `scheduleSnapshot()` auslöst (Einplanen, Zurücklegen in die Ablage, Erledigen); fehlt ein Auslöser, ihn an der Stelle ergänzen, an der die Planung ihre Änderungen meldet (`AppEnvironment.swift:1104, 1198, 1352`).

**Tests (`WidgetSnapshotWriterTests`, bei `makeSnapshot_coversThreeDays_withIntake` anschließen):** drei offene Aufgaben, eine für morgen eingeplant, eine für gestern → Zahl 2, Titel in der Reihenfolge von `sortedTasks`; gleiche Zahl wie `planning.unplanned.count` nach `reload` (A7); ohne Aufgaben Zahl 0 und leere Titel.

### Task C2: Ziel `plan/unplanned`

**Dateien:** `Planning/PlanningModel.swift`, `Planning/UnplannedDrawer.swift`, `App/RootView.swift`, `UnplannedDrawerRequestTests.swift`.

- [ ] `PlanningModel`: `private(set) var unplannedDrawerRequests = 0` und `func requestUnplannedDrawer()`.
- [ ] `UnplannedDrawer`: `.onChange(of: model.unplannedDrawerRequests)` und beim ersten Erscheinen mit offener Anforderung: `height = .medium`, wenn die Ablage zu ist; eine bereits geöffnete Ablage bleibt, wie sie ist. Damit eine Anforderung vor dem Erscheinen nicht verloren geht, merkt sich die Ablage die zuletzt bediente Zahl (`@State`).
- [ ] `RootView.openRouterTarget`, Fall `.planUnplanned`: Tab „Planen“, `planning.scope = .week`, `planning.anchor = planning.today` (wie `openPlanWeek` in `AppEnvironment.swift:1252–1256`), dann `planning.requestUnplannedDrawer()`. Ohne ungeplante Aufgaben erscheint keine Ablage; die Wochenansicht bleibt das Ziel.

**Tests:** `UnplannedDrawerRequestTests` (Zähler steigt je Anforderung; `scope` und `anchor` nach dem Aufruf einer kleinen, aus `RootView` herausgezogenen Funktion `PlanningModel.showUnplanned()` sind Woche und heute). UI: ein Test in `PlanUITests`, `testUnplannedRequestOpensDrawerInWeek`, nur falls sich die Anforderung ohne Link auslösen lässt (Startargument `-TagwerkUITestRoute plan/unplanned`, das `UITestMode` nach dem Start an `router.open` gibt); das Argument ist allgemein und dient später auch anderen Routen. Dauer in `ui-test-durations.txt` um 25 s erhöhen (`PlanUITests 260`).

### Task C3: Widget „Tagesplan“ (groß, rund)

**Dateien:** `TagwerkWidget/DayPlanWidget.swift`, `TagwerkWidgetBundle.swift`, `WidgetViews.swift`, `SnapshotProvider.swift`, Katalog des Widgets.

- [ ] `DayPlanWidget`: `StaticConfiguration(kind: "tagwerk.dayPlan", provider: SnapshotProvider())`, `.widgetURL(AppRoute.planToday.url)`, Name „Tagesplan“, Beschreibung „Die nächsten Einträge des Tages auf einen Blick.“, Größen `.systemLarge` und `.accessoryCircular`.
- [ ] `WidgetContent`: `init(entry:limit:)` übernimmt zusätzlich `totalCount` und `openCount`.
- [ ] Groß: Kopf „TAGESPLAN · So. 6. Dez.“ (Datumsteil wie `TodayView.headerText`, `:240–246`; die Funktion dafür aus `TodayView` nach `WidgetContent` ziehen und von beiden benutzen); bis zu sieben Zeilen (Farbstrich, Uhrzeit, Titel mit `privacySensitive()`, eine Zeile je Eintrag); „+ n weitere“ bei `totalCount > 7`; Fußzeile mit Deadline-Zahl und Gewohnheitszähler (`deadlineFooter`, `habitCounter`). Zustände wie die bestehenden Widgets: veraltet, „Heute nichts mehr geplant“, „MORGEN“ mit den Einträgen von morgen.
- [ ] Rund: Zahl der heute noch offenen Einträge über dem Wort „offen“ (`AccessoryWidgetBackground`); bei 0 ein Häkchen; veraltet ein Kalendersymbol. `accessibilityLabel` „Tagesplan, n Einträge offen“. Keine Titel, deshalb kein `privacySensitive`.
- [ ] Dynamic Type: Im großen Widget begrenzt `@Environment(\.dynamicTypeSize)` die Zeilenzahl (ab `.accessibility1` fünf Zeilen, ab `.accessibility3` vier), statt Text abzuschneiden; „+ n weitere“ rechnet mit der tatsächlich gezeigten Zahl. Dunkel und hell über `containerBackground(.fill.tertiary, for: .widget)` wie bisher; `widgetRenderingMode` nicht eigens behandeln, aber Farbstriche müssen im getönten Modus als Form erkennbar bleiben (keine Information nur über Farbe).
- [ ] `WidgetSnapshot.sample` (`SnapshotProvider.swift:58–74`): vier weitere Beispielzeilen und `unplanned` (5, zwei Titel), damit die Galerie beide neuen Widgets gefüllt zeigt. Beispieltitel als `String(localized:)`.

**Tests:** Die Regeln (`totalCount`, `openCount`) sind in A3 getestet. Die Zeilengrenze je Schriftstufe als reine Funktion `DayPlanLayout.rows(for: DynamicTypeSize) -> Int` in `TagwerkCore` oder im Widget-Ziel mit Test im App-Testziel, je nachdem, wo sie ohne neues Testziel prüfbar ist (das Widget-Ziel hat keine Tests; bevorzugt `TagwerkCore` mit einem eigenen kleinen Stufen-Enum).

### Task C4: Widget „Ungeplant“ (klein)

**Dateien:** `TagwerkWidget/UnplannedWidget.swift`, `TagwerkWidgetBundle.swift`, Katalog des Widgets.

- [ ] `UnplannedWidget`: Art `tagwerk.unplanned`, `SnapshotProvider`, `.widgetURL(AppRoute.planUnplanned.url)`, Name „Ungeplant“, Beschreibung „Aufgaben ohne Tag und der schnellste Weg, sie einzuplanen.“, Größe `.systemSmall`.
- [ ] Inhalt: Kopf „UNGEPLANT“, Zahl groß (`.largeTitle`, `monospacedDigit`), bis zu zwei Titel (je eine Zeile, `privacySensitive()`), unten „Einplanen ›“. Zustände: veraltet oder Feld fehlt → „Tagwerk öffnen, um den Plan zu laden“; Zahl 0 → „Alles eingeplant“. In den Schriftstufen ab `.accessibility1` entfallen die Titel, die Zahl bleibt.
- [ ] `accessibilityElement(children: .combine)`; VoiceOver „Ungeplant, 5 Aufgaben“ (Mehrzahl über den Katalog).

**Tests:** in A3 (`unplanned(at:)`). Sichtprüfung in Z.

`ALL`, dann Pull Request `feat/plan-widgets` (**`Closes #363`**).

---

## Strang D: Rat-Widget

### Task D1: Zeitachse

**Dateien:** `TagwerkWidget/AdviceTimelineProvider.swift`.

- [ ] `AdviceTimelineEntry`: `date`, `card: AdviceCard?`, `count: Int`, `isEnabled: Bool`.
- [ ] `AdviceTimelineProvider: TimelineProvider`: liest `ControlState.live()?.isAdviceEnabled ?? true` und `AdviceDeck.shared(for: .current)`; Einträge für `AdviceRotation.timelineDates(from: .now, calendar: .widget)` (heute und sechs Mitternächte), jeder mit der Karte seines Tages; Ende `.atEnd`. Das Widget braucht damit die App nie und verbraucht kein Kontingent der App; nach dem Umschalten lädt die App die Art neu (B1). `placeholder` und Galerie zeigen Karte 7.
- [ ] Keine Datei, kein Schnappschuss, kein Netz.

**Tests:** `AdviceRotationTests` deckt Zeitpunkte und Kartennummern ab (A2); hier kommt ein Test dazu, dass die sieben Zeitpunkte sieben aufeinanderfolgende Kartennummern ergeben, auch über den Wechsel 30 → 1.

### Task D2: Widget „Rat des Tages“

**Dateien:** `TagwerkWidget/AdviceWidget.swift`, `TagwerkWidgetBundle.swift`, Katalog des Widgets.

- [ ] `AdviceWidget`: Art `AdviceWidgetKind.identifier` (`tagwerk.advice`), `.widgetURL(AppRoute.adviceToday.url)`, Name „Rat des Tages“, Beschreibung „Jeden Tag ein Rat aus den Carnegie-Lernkarten.“, Größen `.systemSmall`, `.systemMedium`, `.accessoryRectangular`.
- [ ] Klein: Kopf „RAT DES TAGES · 7“, Merksatz groß (`.title3`, fett, bis zu vier Zeilen, `minimumScaleFactor(0.8)`), darunter der Titel (`.caption`, zwei Zeilen). Ab `.accessibility1` entfällt der Titel, der Kopf wird zu „RAT · 7“ (Bild „Größte Schriftstufe“).
- [ ] Mittel: Kopf „RAT DES TAGES · KARTE 7 VON 30“, Merksatz, Titel, darunter „Heute: “ und der Praxistipp (bis zu drei Zeilen).
- [ ] Rechteckig: „Rat des Tages“, Merksatz (`.headline`, eine Zeile, `minimumScaleFactor(0.8)`), Titelanfang (eine Zeile). Kein `privacySensitive` (A10).
- [ ] Abgeschaltet: Symbol `lightbulb.slash` und „In Tagwerk einschalten“; der Tipp führt in die Einstellungen (A6). Leerer Stapel: dieselbe Ansicht.
- [ ] VoiceOver: „Rat des Tages, Karte 7: Merksatz. Titel.“ als ein Element.
- [ ] StandBy: keine eigene Darstellung; das kleine Widget besteht aus Text ohne Farbflächen und bleibt im einfarbigen Nachtmodus lesbar. Der Merksatz nutzt `.primary`, keine Akzentfarbe als einzigen Träger.

### Task D3: Abschluss

- [ ] `ALL`.
- [ ] Ergebnisse der Geräteprüfung (Z) in den Pull Request eintragen; gefundene Mängel in diesem Strang beheben.
- [ ] Pull Request `feat/advice-widget` (**`Closes #364`**), erst wenn E gemergt ist.

---

## Task Z: Geräteprüfung (Nutzer am iPhone)

Am Stand von Strang D, installiert mit `scripts/refresh-install.sh`. Ergebnis je Zeile: in Ordnung / Mangel mit Bildschirmfoto.

**Galerie und Home-Bildschirm**
- [ ] G1: Die Galerie zeigt unter Tagwerk fünf Widgets: „Als Nächstes“, „Heute“, „Tagesplan“, „Ungeplant“, „Rat des Tages“, jedes mit gefülltem Beispielinhalt und richtiger Beschreibung.
- [ ] G2: „Tagesplan“ groß zeigt die nächsten Einträge von heute, „+ n weitere“ stimmt mit „Planen“ überein, Deadline-Zahl und Gewohnheitszähler stimmen.
- [ ] G3: „Ungeplant“ zeigt dieselbe Zahl wie die Ablage in der Wochenansicht; nach dem Einplanen einer Aufgabe sinkt die Zahl innerhalb weniger Sekunden nach dem Verlassen der App.
- [ ] G4: „Rat des Tages“ klein und mittel zeigen dieselbe Karte wie die Zeile in „Planen“.
- [ ] G5: Hell und dunkel, dazu der getönte Home-Bildschirm: alles lesbar, keine abgeschnittenen Texte.
- [ ] G6: Größte Schriftstufe (Einstellungen › Bedienungshilfen): kleines Rat-Widget zeigt den Merksatz vollständig; „Tagesplan“ zeigt weniger Zeilen statt abgeschnittener.

**Sperrbildschirm und StandBy**
- [ ] G7: „Tagesplan“ rund zeigt die Zahl der offenen Einträge; „Rat des Tages“ rechteckig zeigt Merksatz und Titelanfang.
- [ ] G8: Gesperrtes Gerät: Titel in „Als Nächstes“ sind verborgen wie bisher, der Rat bleibt lesbar.
- [ ] G9: StandBy (Querformat am Ladegerät): „Rat des Tages“ und „Ungeplant“ klein nebeneinander, lesbar; im Nachtmodus (rot) weiterhin lesbar.

**Ziele**
- [ ] G10: Tipp auf „Tagesplan“ (groß und rund) öffnet „Planen“ heute.
- [ ] G11: Tipp auf „Ungeplant“ öffnet die Wochenansicht mit aufgezogener Ablage; bei geschlossener App und bei App im Hintergrund.
- [ ] G12: Tipp auf „Rat des Tages“ öffnet „Planen“ heute mit der Karte als Blatt; bei geöffnetem anderem Blatt (z. B. Tagesstart) schließt dieses zuerst.
- [ ] G13: Rat in den Einstellungen abschalten: Widget zeigt „In Tagwerk einschalten“, der Tipp führt zu Einstellungen › Routinen; wieder einschalten: Widget zeigt die Karte ohne Neustart.

**In der App**
- [ ] G14: Zeile in „Planen“: Tipp öffnet die Karte, „Antwort zeigen“ dreht sie, danach steht „angesehen“; „×“ blendet sie bis morgen aus. Mit „Bewegung reduzieren“ blendet die Karte über.
- [ ] G15: Tagesstart zeigt den Abschnitt vor „Fokus“; „Alle 30 Karten“ zeigt vier Teile, die heutige Karte ist markiert.
- [ ] G16: VoiceOver liest Zeile, Vorder- und Rückseite sinnvoll; nach dem Umdrehen steht der Fokus auf dem Merksatz.

**Tageswechsel**
- [ ] G17: Datum am Gerät einen Tag vorstellen (oder über Mitternacht warten): App und alle drei Größen des Rat-Widgets zeigen die nächste Karte, ohne dass die App geöffnet wurde; die Zeile in „Planen“ ist wieder da und nicht mehr „angesehen“.
- [ ] G18: Drei Tage ohne Öffnen der App (oder Datum vier Tage vorstellen): Plan-Widgets zeigen „Tagwerk öffnen, um den Plan zu laden“, das Rat-Widget zeigt weiter die richtige Karte.
- [ ] G19: Am 5. Januar 2027 (Datum stellen) Karte 30, am 6. Januar Karte 1.

**Englisch**
- [ ] G20: iPhone-Sprache der App auf Englisch (Einstellungen › Apps › Tagwerk › Sprache): Zeile, Karte, Liste, Einstellungen und alle neuen Widgets samt Galerie sind englisch, keine deutschen Reste; die Kartentexte lesen sich natürlich (fünf Karten ganz lesen).
- [ ] G21: Im englischen kleinen Rat-Widget passt der längste Merksatz ohne Abschneiden.

## Offene Fragen (mit Empfehlung)

1. **A1, Name auf Englisch:** „Daily advice“. Empfehlung: so übernehmen.
2. **A2, drei Schalter oder einer:** Empfehlung: drei, wie im Bild WR9a. Ein einziger Schalter wäre die wörtliche Lesart von „nur Schalter“ und spart rund eine halbe Stunde.
3. **A8, Ziel von „Ungeplant“ ist die Wochenansicht:** Empfehlung: so lassen; die Ablage in der Tagesansicht ist ein eigenes Vorhaben.

## Risiken

- **Neue Attribute in `AppSettings`:** fünf Felder mit Standardwert; die leichte Migration von SwiftData hat das in früheren Runden getragen. Ein Test öffnet einen Speicher ohne die Felder, falls `BackupTests` oder `RoutineStoreTests` das nicht schon abdecken (in B1 nachlesen).
- **Zeitachse des Rat-Widgets:** Ob iOS nach sieben Tagen ohne App die Zeitachse zuverlässig neu anfordert (`.atEnd`), ist nicht am Gerät belegt (G18). Rückfall: 14 Einträge statt 7.
- **Bestehende UI-Tests von „Planen“:** Die Zeile verschöbe den Kopf; deshalb ist der Rat im UI-Testmodus aus (A4). Wer das Argument vergisst, sieht rote Lagetests (`PlanHeaderLayoutUITests`, `NowMarkerUITests`, Audits der Tagesliste).
- **Shard-Dauer:** rund 240 s neue UI-Testzeit im Pull-Request-Satz (B7, C2). Bei 4 Shards zu je etwa 2430 s unkritisch, solange die Gewichte eingetragen sind.
- **Kataloge in parallelen Strängen (B, C):** Konflikte in `Localizable.xcstrings` nie von Hand lösen; Quelltext zusammenführen, Skripte neu laufen lassen.
- **Übersetzung:** Die Qualität lässt sich nur durch Lesen prüfen; die Tests fangen Form und Vollständigkeit, nicht den Ton. Deshalb das Gegenlesen in E1 und G20.
- **Karte „angesehen“ und Tageswechsel bei offener App:** `AdviceModel` muss am Tageswechsel neu rechnen (wie `RoutinesModel.today`); in B2 mit der festen Uhr getestet.
