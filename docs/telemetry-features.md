# Welche Funktionen werden gezählt?

Stand 31. Dezember 2026. Diese Inventur beschreibt den Code für Nutzung v2. Eine Aufnahme in den Katalog bedeutet weder Auslieferung noch Freigabe. Die [Entscheidung pro Zweck](telemetry.md), die [Betriebsabnahme](../services/telemetry/PILOT.md) und die [Migration](../services/telemetry/INSTALL.md) sind getrennt zu prüfen.

## Zählweise und Fundstellen

Der [Swift-Vertrag](../app/Packages/TagwerkTelemetry/Sources/TagwerkTelemetry/Contract.swift), die [Annahme](../services/telemetry/telemetry/contract.py) und der [Dashboard-Katalog](../services/telemetry/dashboard/src/catalog.ts) definieren 99 Nutzungsarten in 25 Gruppen. Die ersten sechs enthalten 20 bereits definierte Ergebnisse. Im bisherigen Pilot waren davon die vier Kalenderergebnisse gesperrt. V2 ergänzt 79 Arten und erlaubt Kalenderergebnisse nach neuer Zustimmung. Die Gruppe vor dem ersten Unterstrich ist zugleich die Einheit für die Unterdrückung. Der Katalog nennt jede einzelne Art und ihre Einheit.

* **Einstieg** zählt je Art höchstens einmal pro aktiver Nutzungssitzung. Bei Auswahlfeldern zählt die erste bewusste Änderung. Wiederholtes Anzeigen und weitere Änderungen derselben Art erhöhen den Zähler erst in einer neuen Sitzung.
* **Auftrag** zählt einen ausgelösten Vorgang, einschließlich später gescheiterter Versuche. Eine Sammelaktion zählt einmal. Es gibt keine Messung von Tastendrücken, Listenzeilen, Scrollen, laufenden Gesten oder automatischen Wiederholungen.
* **Ergebnis** zählt einen beobachteten Abschluss oder expliziten Abbruch. Ein fehlender Abschluss lässt keinen Schluss auf einen Abbruch zu. Ein Ablauf kann mehrere Funktionen nutzen.

Die verlinkten Dateien enthalten die Einstiege oder die abschließende Entscheidung. Alle zugelassenen Quelldateien stehen im [Grenztest](../app/TagwerkTests/TelemetryBoundaryTests.swift).

| Gruppe | Einheit und Abdeckung | Einstieg im iPhone-Client |
| --- | --- | --- |
| `day` | Ergebnis der manuellen Tagesplanung | [DayPlanner](../app/Tagwerk/Planning/DayPlanner.swift) |
| `assisted` | Ergebnis der unterstützten Tagesplanung ohne interne Wiederholungen | [AIPlanner](../app/Tagwerk/AI/AIPlanner.swift) |
| `proposal` | Ergebnis je Annahme oder ausdrücklicher Verwerfung, auch bei mehreren Vorschlägen | [AIPlanner](../app/Tagwerk/AI/AIPlanner.swift), [DayPlanner](../app/Tagwerk/Planning/DayPlanner.swift) |
| `task` | Ergebnis der Neuerfassung aus der Aufgabenliste | [NewTaskSheet](../app/Tagwerk/Tasks/NewTaskSheet.swift) |
| `calendar` | Ergebnis im eigenen Editor und Rückmeldung des Systemeditors. Löschen im Systemeditor ist kein Abbruch | [EventEditSheet](../app/Tagwerk/Planning/EventEditSheet.swift) |
| `sync` | Ergebnis der manuellen Aktualisierung der Aufgabenliste über alle beteiligten Quellen zusammen | [TaskListModel](../app/Tagwerk/Tasks/TaskListModel.swift) |
| `tabs` | Einstieg durch Tabwechsel zu Plan, Aufgaben, Plugins oder Einstellungen. Kein automatischer Starttab | [RootView](../app/Tagwerk/App/RootView.swift) |
| `view` | Einstieg durch Auswahl Tag, Woche oder Monat. Datumssprung als Auftrag | [PlanHeader](../app/Tagwerk/Planning/PlanHeader.swift) |
| `planning` | Auftrag für Tageszuordnung, Arbeitszeit, Block, Fahrt, Terminprobe oder unterstützte Einzel- und Zeitraumplanung. Einschließlich Ablage im Raster, Wiedervorlage und ungeplanter Aufgaben | [DayGridScreen](../app/Tagwerk/Planning/DayGridScreen.swift), [DayView](../app/Tagwerk/Planning/DayView.swift), [WeekView](../app/Tagwerk/Planning/WeekView.swift), [MonthView](../app/Tagwerk/Planning/MonthView.swift), [UnplannedDrawer](../app/Tagwerk/Planning/UnplannedDrawer.swift), [FollowUpSection](../app/Tagwerk/Planning/FollowUpSection.swift), [AIPlanner](../app/Tagwerk/AI/AIPlanner.swift) |
| `tasks` | Erste bewusste Änderung des Quellen- oder Dienstfilters je Sitzung, ohne Auswahlwert. Auftrag zum Bearbeiten, Abschließen, Verschieben der Fälligkeit, Löschen, Sammeln oder Setzen des Wartestatus | [TaskListView](../app/Tagwerk/Tasks/TaskListView.swift), [PlanView](../app/Tagwerk/Planning/PlanView.swift), [TaskEditorView](../app/Tagwerk/Editor/TaskEditorView.swift), [WaitingSheet](../app/Tagwerk/Waiting/WaitingSheet.swift) |
| `search` | Einstieg in Suche. Auftrag zum Öffnen von Aufgabe oder Termin, zur GitHub-Suche oder zur Auswahl eines Einstellungstreffers ohne Ziel oder Suchbegriff | [SearchSheet](../app/Tagwerk/Search/SearchSheet.swift), [SettingsView](../app/Tagwerk/Settings/SettingsView.swift) |
| `sources` | Einstieg durch manuelle Quellenauswahl für Kalender, Erinnerungen, GitHub und Jira. Keine Bestands-, Rechte- oder Kontoprüfung | [SourceSelectionView](../app/Tagwerk/Settings/SourceSelectionView.swift), [JiraSettingsSection](../app/Tagwerk/Jira/JiraSettingsSection.swift), [GitHubSettingsSection](../app/Tagwerk/Settings/GitHubSettingsSection.swift) |
| `projects` | Einstieg in Übersicht, Detail und Board. Kartenverschiebung als Auftrag | [PluginHome](../app/Tagwerk/App/PluginHome.swift), [ProjectBoardView](../app/Tagwerk/Projects/ProjectBoardView.swift) |
| `inbox` | Einstieg in GitHub-Projekte, persönlichen GitHub-Eingang oder Jira-Eingang | [PluginHome](../app/Tagwerk/App/PluginHome.swift) |
| `remote` | Auftrag zur Zuordnung, persönlichen Planung oder Anlage aus Projekt oder Suche. Keine Ticket- oder Projektkennung | [GitHubInboxView](../app/Tagwerk/Tasks/GitHubInboxView.swift), [GitHubPersonalInboxView](../app/Tagwerk/Tasks/GitHubPersonalInboxView.swift), [JiraInboxView](../app/Tagwerk/Jira/JiraInboxView.swift), [NewTaskSheet](../app/Tagwerk/Tasks/NewTaskSheet.swift) |
| `events` | Auftrag für Terminerinnerungen, Fristmarkierung, Zeitänderung einschließlich Drag-and-drop, Löschen, Kalenderanlage und Import | [EntrySheet](../app/Tagwerk/Planning/EntrySheet.swift), [DayGridScreen](../app/Tagwerk/Planning/DayGridScreen.swift), [SourceSelectionView](../app/Tagwerk/Settings/SourceSelectionView.swift), [CalendarExchange](../app/Tagwerk/Planning/CalendarExchange.swift) |
| `reminders` | Einstieg durch Änderung eines Erinnerungsabstands ohne Zeitwert oder Bezug. Keine Erfassung im gemeinsamen Aufgabenformular aus Notizen, Routinen, E-Mail oder Teilen | [ReminderSelection](../app/Tagwerk/Reminders/ReminderSelection.swift) |
| `labels` | GitHub-Labelauswahl öffnen, zuordnen und entfernen je einmal pro Nutzungssitzung. Auswahl im Entwurf und direkte Zuordnung zählen gleich. Für Repository-Labels je Auftrag zum Anlegen, Bearbeiten der Farbe oder bestätigten Löschen. Kein automatisches Laden, keine Namen, Farben, Kennungen oder Beschreibung | [GitHubLabelPicker](../app/Tagwerk/Editor/GitHubLabelPicker.swift), [TaskEditorView](../app/Tagwerk/Editor/TaskEditorView.swift), [NewTaskSheet](../app/Tagwerk/Tasks/NewTaskSheet.swift) |
| `focus` | Auftrag für Start, Pause, Fortsetzung oder Ende. Erste bewusste Änderung allgemeiner Timer-Einstellungen je Sitzung. Keine Werte, Sperrauswahl, Berechtigungen oder Bildschirmzeit | [FocusSettingsView](../app/Tagwerk/Settings/FocusSettingsView.swift), [FocusStartSheet](../app/Tagwerk/Focus/FocusStartSheet.swift), [FocusPlanButton](../app/Tagwerk/Focus/FocusPlanButton.swift), [FocusAccessoryBar](../app/Tagwerk/Focus/FocusAccessoryBar.swift), [FocusTimerView](../app/Tagwerk/Focus/FocusTimerView.swift) |
| `alarm` | Auftrag für Speichern, Umschalten und Löschen. Keine Weckzeit, Auslösung, Mission oder Schlafmessung | [WakeViews](../app/Tagwerk/Alarm/WakeViews.swift) |
| `shopping` | Einstieg in Liste. Auftrag für Hinzufügen, Abhaken, Sortieren und Übersetzen ohne Artikel und Kategorien | [ShoppingInputBar](../app/Tagwerk/Shopping/ShoppingInputBar.swift), [ShoppingListView](../app/Tagwerk/Shopping/ShoppingListView.swift) |
| `settings` | Einstieg in Module, Sprache, Arbeitszeiten, Erinnerungsvorgaben, Ruhezeiten, Tagesplaner, Kurzbefehle und Sicherung. Keine gewählten Werte oder aktivierten Module | [SettingsView](../app/Tagwerk/Settings/SettingsView.swift) |
| `backup` | Auftrag für Exportvorbereitung oder bestätigte Wiederherstellung. Keine Dateidaten, Schlüssel, verschlüsselten Inhalte oder Statuswerte | [BackupSettingsView](../app/Tagwerk/Backup/BackupSettingsView.swift) |
| `setup` | Ergebnis beim Abschluss der Einrichtung ohne Auswahlen oder Berechtigungen | [SetupView](../app/Tagwerk/Setup/SetupView.swift) |
| `assistant` | Einstieg über die allgemeine Schaltfläche in Planung, Aufgaben und Einstellungen. Keine Nachrichten oder Werkzeuge | [AssistantButton](../app/Tagwerk/AI/AssistantButton.swift) |

## Was bewusst unsichtbar bleibt

Die [Modulliste](../app/Tagwerk/Settings/AppModule.swift) führt elf optionale Module. Für remote, shopping und alarm gelten die obigen Grenzen. Für capture einschließlich Erfassen/Log und Gesundheit, friends, experiments, notes, finance, journal, bibleStudy und advice gibt es keine Ereignisse. Schlaf, persönliche Routinen, Diktat und Sprachdiagnose bleiben ebenfalls ausgeschlossen. Es gibt keine Ereignisse für das Aktivieren einzelner Module, die Reihenfolge der Plugins, das Suchziel in den Einstellungen oder einen Restposten „sonstige Plugins“. Aus einem allgemeinen Plugin-Einstieg darf kein Interesse an einem konkreten Modul abgeleitet werden.

Die gemeinsame Aufgabenbearbeitung ist für Speichern, Erinnerungen und Labels standardmäßig von der Messung ausgenommen. Die Aufgabenliste, die Suche, Projektübersicht mit Detail und Board sowie die GitHub-Eingänge geben die normale Bearbeitung gezielt frei. Allgemeine Routen und Vorschlagsdialoge ohne eindeutig abgegrenzten Einstieg bleiben ausgenommen. Bei der Neuanlage erlauben nur Liste, Projekt und Suche eine Messung. Die Fokus-Sperrauswahl und die Aktivierung der Aufwandshistorie bleiben ungemessen.

Schon eine Öffnung oder eine seltene Kombination mit einer anderen Aktion kann ein sensibles Interesse offenlegen. Ein lokaler Ja/Nein-Zähler mit späterer Übertragung, eine verschlüsselte Kategorie oder eine Zusammenfassung aller sensiblen Module bliebe aussagekräftig. Die Alternative ist eine statische Bestandsliste mit synthetischen Funktionstests. Sie belegt Bedienbarkeit und liefert keine Nutzungszahlen. Jede spätere Messung erfordert eine eigene Prüfung von Zweck, Verhältnismäßigkeit, Einwilligung, Verknüpfungsrisiko und Löschung sowie eine ausdrückliche Abnahme.

Das [App-Projekt](../app/project.yml) bindet das Paket an die Haupt-App. Teilen, Widgets und Fokusmonitor sowie [Watch und Watch-Widget](../app/project-watch.yml) senden keine Ereignisse. Keine gemeinsame Warteschlange über App-Gruppen, keine nachträgliche Auswertung von Hintergrundjobs, Kurzbefehlen, importierten Daten, lokalen Protokollen oder iCloud-Aktivität. Eine folgende eigenständige Aktion im Vordergrund kann zählen. Ihr Ursprung wird nicht gespeichert. Die Inventur belegt die genannten Bedienwege. Sie erfasst weder jede Bedienvariante noch alle systemseitigen Aktionen oder Rücknahmen.

## Aussagekraft im Dashboard

Gezählt werden freigegebene Zellen nach UTC-Eingangstag, Version und Build. Ein Ergebnis unter zehn verschiedenen Sitzungen sperrt die ganze Nutzungsgruppe dieser Zelle. Auch Sitzungen sind keine Menschen. Eine sichtbare **0** bedeutet nur, dass in freigegebenen Zellen der Gruppe kein solches Ergebnis vorlag. Ohne diese Vergleichsbasis zeigt die Ansicht **—**. Fehlende und unterdrückte Daten bleiben gemeinsam verborgen, damit kein Rückschluss auf Kleinmengen entsteht. **Outside scope** bedeutet, dass die sichtbaren Nutzungsschemata diese Funktion nicht abdecken. Völlig unsichtbare Builds werden nicht aufgelistet.

Gleiche Aktion und gleiches Fenster von 7, 28 oder 84 abgeschlossenen Tagen vergleichen. Gesamtsummen über v1 und v2 haben unterschiedliche Abdeckung. Mehrere Arten pro Vorgang, ausgelassene Einwilligungen, spätere Zustellung, begrenzte Warteschlangen, fehlende Netzverbindung und die unveränderte Grenze von 20.000 Ereignissen pro Tag können das Bild verzerren. Keine Hochrechnung auf eindeutige Nutzer oder Nichtnutzung. Aufträge haben keine Erfolgs-, Abbruch- oder Laufzeitquote. Die [bisherigen Kennzahlen](telemetry.md) behalten ihre eigenen Nenner. Technische Probleme stammen aus der getrennten Diagnosefreigabe. Deren Sitzungen werden nicht mit Nutzung verknüpft.

## Reproduzierbare Prüfung

Die [Diensttests](../services/telemetry/README.md) verwenden eine eigene Datenbank. [Vertragstests](../services/telemetry/tests/test_usage_v2.py) vergleichen Katalog, Migration und App, prüfen ungültige Kombinationen, unterdrückte Nachbarn und Vorversionsdaten. [Starttests](../services/telemetry/tests/test_system_start.py) simulieren das Startgatter. [Browserprüfungen](../services/telemetry/tests/test_browser.py) prüfen Filter und Buildvergleich. Im Swift-Paket prüfen [PilotTests](../app/Packages/TagwerkTelemetry/Tests/TagwerkTelemetryTests/PilotTests.swift) den erneuten Entscheid und [TelemetryTests](../app/Packages/TagwerkTelemetry/Tests/TagwerkTelemetryTests/TelemetryTests.swift) unter anderem die Sitzungsgrenzen.

Für die gezielte UI-Prüfung am gepushten Commit aus dem Repository ausführen. Die ersten Klassen verwenden einen lokalen Testtransport. Die übrigen prüfen die Bedienwege, ohne eine Zustellung zu belegen.

```sh
scripts/ci-remote-test.py --where github --fast no TelemetryUITests TelemetryLaunchUITests \
  SearchUITests/testStartFocusFromSearchHit SearchUITests/testPlanFromSearchHit \
  WakeUITests/testWeekdayPresetsReplaceDraftDaysAndOnlyPersistOnSave \
  ShoppingUITests/testAddSortAndCheckOffItem ProjectBoardGitHubUITests/testClaimFromInboxKeepsTheTaskWithoutItsBadge \
  JiraRemoteUITests/testJiraOnlyOpensAnIssueAndSavesTheTitle \
  SourceSettingsLayoutUITests/testCalendars SourceSettingsLayoutUITests/testReminderLists
scripts/ci-remote-test.py --where github --fast no \
  TelemetryUITests/testIndependentConsentSearchAndWithdrawal \
  TelemetryUITests/testSetupOffersBothChoicesWithoutBlockingSkip \
  DayGridDragUITests/testTaskDraggedToTheEndOfTheDayLandsAfterWorkAndTheGridStays \
  DayGridDragUITests/testEventDraggedToTomorrowKeepsTheDestinationSlotInView \
  SourceSettingsLayoutUITests/testCalendars \
  SourceSettingsLayoutUITests/testReminderLists
scripts/ci-remote-test.py --where github --fast no \
  TaskFlowUITests/testNewTaskOffersRemindersOnceDueIsSet \
  EventReminderUITests/testEventRowOpensThePageAndStoresAChoice \
  ReminderDefaultsUITests/testTimeBlocksRowOpensTheSelectionDirectly \
  ProjectProgressUITests/testProjectPageOfAReminderListCreatesAReminder \
  GitHubSearchUITests/testContextMenuOfARepositoryHitCreatesAnIssueForIt \
  BibleStudyTasksUITests/testCancelLeavesLineUnmarked
scripts/ci-remote-test.py --where github --fast no \
  LabelUsageUITests/testLabelSelectionAndRemovalCountOnceAfterConsent \
  JiraRemoteUITests/testMixedSourcesCanBeFilteredSeparately \
  SearchUITests/testSearchOpensSettingsPage \
  TelemetryLaunchUITests/testEnglishNoticeAndIndependentChoicesAtLargestTextSize \
  TelemetryLaunchUITests/testEarlierPermissionRequiresANewDecisionForExpandedUse \
  TelemetryUITests/testConfirmedTaskReceiptShowsOnlyAllowedFieldsAndClearsOnWithdrawal \
  ProjectBoardGitHubUITests/testTappingACompletedGitHubCardOpensTheEditorWithALinkToTheIssue \
  JiraRemoteUITests/testJiraOnlyOpensAnIssueAndSavesTheTitle
```

Der simulierte Labeldialog verwendet einen lokalen Katalog und denselben Auswahlpfad wie der Editor. Der Test prüft die Warteschlange nach wiederholtem Zuordnen und Entfernen. Er schreibt keine Repository-Labels bei GitHub. Die Vertragsprüfung deckt auch die drei Verwaltungsaufträge und die Unterdrückung einer seltenen Labelaktion ab.
