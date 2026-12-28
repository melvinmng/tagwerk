# Designspezifikation – Modulares Onboarding für Tagwerk

**Empfehlung:** Tagwerk startet mit vier Tabs und einem vollständig nutzbaren Planungs- und Aufgabenbereich. Elf optionale Module lassen sich bei der Einrichtung auswählen und jederzeit unter „Einstellungen → Routinen und Module → Module verwalten“ ändern. Bestehende Installationen behalten ihre bisherige Funktionalität.

Die Modulauswahl steuert die Sichtbarkeit und Verfügbarkeit von Funktionen. Sie verändert weder vorhandene Nutzerdaten noch erteilte Berechtigungen oder gespeicherte Anmeldungen.

## 1. Informationsarchitektur und Modulkatalog

### Immer verfügbarer Kern

| Bereich | Enthaltene Funktionen |
|---|---|
| Planen / Plan | Tages-, Wochen- und Monatsplanung, Kalender, Zeitblöcke, Tagesplaner |
| Aufgaben / Tasks | Lokale Aufgaben, Erinnerungen, Wiederholungen, Wiedervorlagen, Projektfortschritt |
| Tagesroutinen / Daily routines | Tagesstart, Tagesabschluss, Checklisten, Dankbarkeit, Wochenplanung und Reflexion |
| Fokus / Focus | Fokus-Timer, Fokusaufgaben und zugehörige Einstellungen |
| Gewohnheiten / Habits | Gewohnheiten und tägliches Abhaken |
| App-Funktionen | Suche, Einstellungen, Datenschutz, Sicherung, iCloud, Sprache, Siri und die bestehende optionale Assistentenanmeldung |

Routinen, Fokus und Gewohnheiten ergänzen die zentrale Tagesplanung. Sie benötigen keine eigene Aktivierungsentscheidung. Die Anmeldung beim Assistenten bleibt freiwillig.

### Elf optionale Module

Die folgende Tabelle definiert den gemeinsamen Katalog für Onboarding, Einstellungen und Navigation. **Alle elf Module sind bei einer echten Neuinstallation zunächst ausgeschaltet.**

| Gruppe / ID | SF Symbol | Deutsch | English |
|---|---|---|---|
| **Organisation / Organization** | | | |
| `remote` | `rectangle.3.group` | **GitHub und Jira** – Aufgaben aus deinen Projekten einbinden. | **GitHub and Jira** – Bring in tasks from your projects. |
| `notes` | `note.text` | **Notizen** – Gedanken festhalten, diktieren und ordnen. | **Notes** – Capture, dictate and organize ideas. |
| `shopping` | `cart` | **Rezepte und Einkauf** – Rezepte sammeln und Einkaufslisten führen. | **Recipes and shopping** – Save recipes and manage shopping lists. |
| `finance` | `eurosign.circle` | **Finanzen** – Kontostände, Ausgaben und Sparziele überblicken. | **Finance** – Track balances, spending and savings goals. |
| **Alltag und Gesundheit / Daily life and health** | | | |
| `capture` | `plus.circle` | **Erfassen und Gesundheit** – Ernährung, Bewegung und Gewicht protokollieren. | **Log and health** – Track nutrition, activity and weight. |
| `alarm` | `alarm` | **Wecker** – Weckzeiten und Schlafgeräusche einrichten. | **Alarm** – Set alarms and sleep sounds. |
| `friends` | `person.2` | **Freunde** – Kontakte pflegen und an gemeinsame Zeit denken. | **Friends** – Keep in touch and make time for friends. |
| `experiments` | `flask` | **Persönliche Experimente** – Zwei Varianten im Alltag vergleichen. | **Personal experiments** – Compare two approaches in daily life. |
| **Reflexion und Glaube / Reflection and faith** | | | |
| `journal` | `book.closed` | **Journal** – Dein persönliches Tagebuch mit Gott führen. | **Journal** – Keep a personal journal with God. |
| `bibleStudy` | `book.pages` | **Bible Study** – Bibel lesen, Lesepläne und Studiennotizen verwalten. | **Bible Study** – Read the Bible and manage reading plans and study notes. |
| `advice` | `lightbulb` | **Rat des Tages** – Jeden Tag einen Denkanstoß erhalten. | **Daily advice** – Get a new thought to reflect on each day. |

### Abhängigkeiten

- **Notizen, Journal, Bible Study und Rezepte bleiben unabhängig aktivierbar.** Sie nutzen intern denselben `NoteStore`. Ein Nutzer kann ausschließlich Bible Study verwenden, ohne die allgemeine Notizenübersicht freischalten zu müssen.
- **Experimente funktionieren ohne Erfassen.** Das vorhandene `ExperimentReviewSection` wird zusätzlich über Plugins erreichbar. Experimentdaten bleiben wie bisher lokal.
- **Erfassen umfasst den gesundheitsbezogenen Wochenrückblick**, Trends und Zielplanung. Allgemeine Wochenreflexion und Gewohnheiten bleiben unabhängig verfügbar.
- **Remote bündelt GitHub und Jira.** Die jeweiligen Anmeldungen, Projekte und Benachrichtigungseinstellungen bleiben getrennt.
- **Projektfortschritt bleibt im Kern**, da er auch lokale Aufgaben und Erinnerungslisten unterstützt.

Technisch empfiehlt sich ein gemeinsames `AppModule: String, CaseIterable, Identifiable` mit stabilen IDs, lokalisierten Metadaten, Gruppenzuordnung und Symbol. Ein zentraler `ModuleController` im `AppEnvironment` liefert `isEnabled(_:)`, `setEnabled(_:for:)` und `dataPresence(for:)`.

### Bestehende Schalter

| Bestehender Zustand | Festlegung |
|---|---|
| `financeEnabled` | Bleibt die einzige Aktivierungsquelle. Das Einschalten verwendet `FinanceModel.requestEnable()` und gegebenenfalls `completeIntro()`. Ausschalten verwendet `disable()`. |
| `adviceEnabled` | Bleibt die einzige Aktivierungsquelle. `adviceShowsInMorning` und `adviceShowsInPlan` bleiben untergeordnete Anzeigeoptionen. |
| `bibleStudyOffer` | Bleibt die Einstellung für die Platzierung in den Routinen. Ein separater Modulstatus regelt die grundsätzliche Verfügbarkeit. `.never` bedeutet weiterhin keine Platzierung in den Routinen. |
| `bibleStudyReminderEnabled` | Bleibt eine eigenständige Erinnerungspräferenz. Effektiv gilt `bibleStudyModuleEnabled && bibleStudyReminderEnabled`. |
| `morningWeightEnabled`, `showsIntakeInPlan`, `widgetShowsNutrition` | Gespeicherte Präferenzen bleiben erhalten. Ihre Wirkung setzt ein aktives Erfassen-Modul voraus. |
| `friendMorningSuggestionEnabled` und weitere Freundesoptionen | Wirken ausschließlich bei aktivem Freunde-Modul. |

Die Unterscheidung bei Bible Study ist erforderlich. Der heutige Code erlaubt unabhängig voneinander die Routinenplatzierung, Erinnerungen und den Zugriff über Notizordner. Eine Migration allein über `bibleStudyOffer != .never` könnte Nutzern mit aktiven Leseplänen oder Erinnerungen den Zugang nehmen.

Die bisherigen Finanz- und Rat-Schalter verwenden dieselbe zentrale Bindung wie die Modulverwaltung. Damit bleiben ihre bestehenden UI-Testkennungen und Bedienwege erhalten, ohne zusätzliche persistierte Zustände einzuführen.

## 2. Neuinstallation und Migration

### Verbindliche Entscheidungsreihenfolge

| Zustand beim Start | Verhalten |
|---|---|
| Modulkonfiguration bereits vorhanden | Gespeicherte Auswahl unverändert anwenden. |
| `setupCompleted == true`, keine Modulkonfiguration | Bestandsmigration, kein erneutes Onboarding. |
| Einrichtung unvollständig, aber vorhandene Einstellungen oder Nutzerdaten | Bestandsmigration, bisherige Einrichtung fortsetzen. |
| Vorhandene Weckpläne, laufender Wecker oder nicht lesbarer Weckerspeicher | Konservativ als Bestandsinstallation behandeln. |
| Keine bisherigen Einstellungen und keine Nutzerdaten | Neue Modulauswahl anzeigen. |
| Wiederherstellung aus iCloud mit Modulkonfiguration | Empfangene Auswahl übernehmen und anzeigen. |
| Wiederherstellung aus älterer Sicherung oder älterem iCloud-Bestand | Bestandsmigration anwenden. |
| `-TagwerkUITest` oder bestehender Demomodus | Bisherige Demo-Konfiguration reproduzieren. |

Die Erkennung muss in [TagwerkApp.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/App/TagwerkApp.swift:27) **vor** `AppEnvironment.init` erfolgen. Dort wird bereits geprüft, ob ein `AppSettings`-Datensatz existiert. Anschließend erzeugt `AppEnvironment` automatisch Systemordner und weitere Standarddaten. Diese dürfen keine Neuinstallation als Bestandsinstallation erscheinen lassen.

Zusätzlich sind tatsächliche Nutzerdaten in SwiftData sowie `WakeStore` zu prüfen. Leere Standardordner und automatisch angelegte Einkaufskategorien gelten nicht als Nutzung.

### Defaultwerte für Bestandsnutzer

- Remote, Notizen, Rezepte und Einkauf, Erfassen, Wecker, Freunde, Experimente und Journal bleiben aktiviert.
- Finanzen und Rat des Tages übernehmen exakt ihre bisherigen Werte.
- Bible Study behält die bisherige Platzierung. Bestehende Sitzungen, Lesepläne, Studiennotizen oder aktivierte Erinnerungen sichern den Zugang auch bei `.never`.
- Bei `.never` ohne erkennbare Nutzung bleibt die bisher ausgeblendete Bible-Study-Kachel ausgeblendet.
- Eine explizit gespeicherte Deaktivierung hat bei späteren Starts Vorrang vor automatisch erkannten Daten.

Die Migration erfolgt einmalig und atomar. Ein Neustart während der Einrichtung darf keine zweite Bestandsmigration auslösen.

**Wichtig:** `restartSetup()` setzt derzeit `setupCompleted = false`. Dieser Vorgang darf die Modulkonfiguration weder zurücksetzen noch eine Neuinstallation simulieren.

### UI-Test- und Demomodus

Die bestehende Konfiguration aus [DemoData.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/App/DemoData.swift:40) bleibt maßgeblich.

- Alle bisher standardmäßig sichtbaren Bereiche bleiben sichtbar.
- Rat des Tages bleibt in UI-Tests standardmäßig aus und folgt `-TagwerkUITestAdvice`.
- Finanzen folgen weiterhin `-TagwerkUITestFinance` und `-TagwerkUITestFinanceOff`.
- Bestehende GitHub-, Jira-, Freunde-, Leseplan- und Wecker-Testdaten bleiben funktionsfähig.

Neue, ausschließlich im Debug-Simulator verfügbare Argumente:

- `-TagwerkUITestFreshModules` für die echte Erstauswahl.
- `-TagwerkUITestModules none` für den vollständigen Kern ohne optionale Module.
- `-TagwerkUITestModules notes,journal,remote` für gezielte Kombinationen.

Die neuen Argumente verändern die bestehenden Testläufe ausschließlich bei expliziter Verwendung.

## 3. Onboarding

### Empfohlener Ablauf

Die Modulauswahl wird als **Vorschritt vor der bisherigen nummerierten Einrichtung** eingeführt.

Das ist relevant, weil [SetupModelTests.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/TagwerkTests/SetupModelTests.swift:156) derzeit sechs konkrete Schritte erwartet. Auch `SetupLayoutUITests` prüft die nummerierten Accessibility-IDs beim erneuten Einrichten.

In `SetupModel` ergänzen:

- `SetupPhase` mit `.modules`, `.permissions`, `.finished`.
- `draftModules: Set<AppModule>`.
- `visibleSteps: [SetupStep]`.
- `confirmModules()` zum Validieren und Speichern der Auswahl.
- `showsModuleSelection` aus dem initial ermittelten Installationszustand.

`SetupStep` behält seine bestehenden sechs Fälle. `advance()`, Fortschrittsanzeige und „Alle Schritte“ verwenden ausschließlich `visibleSteps`.

### Erste Ansicht

> **Welche Bereiche möchtest du nutzen?**  
> Planen, Aufgaben und deine Tagesroutinen sind bereits dabei. Weitere Bereiche kannst du jederzeit in den Einstellungen aktivieren.
>
> **Organisation**  
> ☐ GitHub und Jira  
> ☐ Notizen  
> ☐ Rezepte und Einkauf  
> ☐ Finanzen
>
> **Alltag und Gesundheit**  
> ☐ Erfassen und Gesundheit  
> ☐ Wecker  
> ☐ Freunde  
> ☐ Persönliche Experimente
>
> **Reflexion und Glaube**  
> ☐ Journal  
> ☐ Bible Study  
> ☐ Rat des Tages
>
> **Mit den Grundlagen starten**

Englischer Titel: **Which areas would you like to use?**

Der primäre Button passt sich der Auswahl an.

| Auswahl | Deutsch | English |
|---|---|---|
| Keine | Mit den Grundlagen starten | Start with the basics |
| Mindestens eine | Mit Auswahl fortfahren | Continue with selection |

Keine Auswahlpflicht, keine vorausgewählten Zusatzmodule und keine zusätzlichen Profilentscheidungen. Die Gruppierung reduziert die Anzahl gleichzeitig zu interpretierender Themen.

Beim Auswählen eines Moduls werden keine Systemberechtigungen angefordert und keine externen Konten verbunden. Für Finanzen wird vor der endgültigen Aktivierung der vorhandene Einführungsdialog verwendet.

### Dynamische Einrichtung

| Schritt | Voraussetzung |
|---|---|
| Erinnerungen | Immer verfügbar und überspringbar |
| Kalender | Immer verfügbar und überspringbar |
| Plan-Kalender | Bestehende Berechtigungs- und Wiederholungslogik beibehalten |
| Remote | Ausschließlich bei aktiviertem `remote` |
| ChatGPT | Bestehende freiwillige Anmeldung |
| Benachrichtigungen | Bestehende freiwillige Freigabe |

Ohne Remote ergeben sich fünf nummerierte Schritte. Bereits vorhandene Anmeldungen und Freigaben überspringt das Modell weiterhin automatisch.

Die Beschreibung der Benachrichtigungen erwähnt GitHub und Jira ausschließlich bei aktivem Remote-Modul.

Die bestehende iCloud-Option und die freiwillige Telemetrie bleiben erreichbar. Insbesondere muss der bisherige Einstieg auf der Erinnerungen-Seite beim erneuten Einrichten erhalten bleiben.

### Darstellung und Barrierefreiheit

- Native `List` mit drei `Section`-Gruppen und wiederverwendbaren `ModuleSelectionRow`-Zeilen.
- Standardgröße mit Symbol, Titel, zweizeiligem oder höherem Untertitel und Auswahlmarkierung.
- Ab `.xxLarge` einspaltig mit vollständigem Textumbruch. Bei AX5 dekorative Symbole ausblenden und flexible Zeilenhöhe verwenden.
- Mindestens 44 pt Bedienfläche. Keine feste maximale Texthöhe.
- Primäraktion am unteren Rand über `safeAreaInset`. Bei großen Schriftgrößen als letzte vollständig scrollbare Zeile, damit genügend Inhalt sichtbar bleibt.
- VoiceOver liest Titel, Beschreibung und Auswahlzustand als zusammengehöriges Bedienelement.
- `.primary` und `.secondaryText` für Texte. Auswahl über Häkchen und Zustandsansage zusätzlich zur Farbe.
- Stabile IDs wie `setup.modules`, `setup.module.notes`, `setup.module.remote` und `setup.modules.continue`.

Die bestehende Nummerierung `setup.title.1…6` und `setup.overview.1…6` bleibt für den bisherigen Sechsschritt-Ablauf unverändert.

## 4. Einstellungen und Navigation

### Modulverwaltung

**Einstellungen → Routinen und Module → Module verwalten**

Die neue Seite wird als erstes Element des bereits vorhandenen Einstellungsbereichs `.modules` eingefügt.

- `SettingsDestination.modules` mit Titel „Module verwalten“ / “Manage modules”.
- `SettingsSearchIndex` erhält `page.modules` und pro Modul einen stabilen Eintrag `module.<id>`.
- Suchbegriffe umfassen unter anderem Module, Plugins, Bereiche, aktivieren, deaktivieren, GitHub, Jira, Bibel, Carnegie, Finanzen und Gesundheit sowie ihre englischen Übersetzungen.
- Jede Modulzeile zeigt Titel, Beschreibung und aktuellen Zustand.
- Bei vorhandenen Daten erscheint der neutrale Hinweis „Daten vorhanden“ / “Data available”.
- Aktivierte Module erhalten einen separaten Link zu ihren Detailoptionen, sofern solche existieren.

Für Finanzen bleibt der bisherige Einstieg in die Finanz-Einstellungen auch bei deaktiviertem Modul verfügbar. Dort befinden sich unter anderem Sperre, Sicherung und explizite Löschfunktionen.

Bei deaktivierten Bereichen führt ein Suchtreffer für deren spezifische Einstellung zur jeweiligen Zeile in der Modulverwaltung. Dafür `SettingsTarget` um `module: AppModule?` erweitern und innerhalb der neuen Seite gezielt scrollen.

Bestehende Such-IDs, insbesondere `routines.advice`, bleiben erhalten.

### Tab-Leiste

| Tab | Bestehender Wert | Sichtbarkeit |
|---|---:|---|
| Planen | 0 | Immer |
| Aufgaben | 1 | Immer |
| Erfassen | 3 | Wenn `capture` aktiv ist |
| Plugins | 4 | Immer |
| Einstellungen | 2 | Immer |

**Plugins bleibt sichtbar.** Dort stehen Tagesstart, Tagesabschluss und der Einstieg in die Modulverwaltung bereit. Zusätzlich werden Gewohnheiten und die allgemeine Wochenreflexion unabhängig vom Erfassen-Tab erreichbar gemacht.

Beim Deaktivieren von Erfassen wechselt `RootView` vor Entfernen des Tabs gegebenenfalls auf Planen. Auch `requestedTab` muss gegen die aktuell sichtbaren Tabs validiert werden.

### Auswirkungen auf die einzelnen Oberflächen

| Oberfläche | Erforderliche Änderung |
|---|---|
| `PluginHome` | Weckerkarte nur bei aktivem Wecker. „Module verwalten“ immer sichtbar. Einkauf nur bei aktivem Modul laden. |
| `TasksEntrySection(plugins: true)` | Kacheln einzeln filtern und leere Gruppen entfernen. Bestehende Reihenfolge und Accessibility-IDs erhalten. Experimente als eigenen Einstieg ergänzen. |
| `TasksEntrySection(plugins: false)` | Projektfortschritt beibehalten. GitHub-Posteingang und Remote-spezifische Aktionen an `remote` koppeln. |
| `MorningSheet` | Dream Log und Brain Dump an Notizen koppeln. Freunde, Gewicht, Rat und Bible Study jeweils separat prüfen. Dankbarkeit und Fokus bleiben erhalten. |
| `EveningSheet` | Notizfeld, Freunde, Wecker, Experimente, Journal und Bible Study einzeln prüfen. „Zeit mit Gott“ nur zeigen, wenn mindestens eine zugehörige Aktion verfügbar ist. |
| `CaptureView` | Gesamter Tab folgt `capture`. Gewohnheiten bleiben zusätzlich außerhalb des Tabs erreichbar. |
| `WeekReviewView` | Gesundheitsbezogene Abschnitte an `capture` koppeln. Persönliche Experimente in `WeekReflectionSections` separat prüfen. |
| `PlanView` | Ernährungsanzeige, Rat, Experimentkarte und Experiment-Zeitpuffer entsprechend aktivieren. |
| `SettingsView` | Deaktivierte Detailbereiche aus der Hauptübersicht entfernen, soweit sie keine weiterhin benötigten Schutz- oder Kontoverwaltungsfunktionen haben. |
| Notizen | Sichtbare Systemordner, Zähler, letzte Notiz, Vorlagen und Importoptionen nach den zugehörigen Modulen filtern. |
| Widgets und Watch | Sichtbare Werte und Aktionen aus dem effektiven Modulstatus ableiten. Aktualisierung unmittelbar nach Änderungen auslösen. |

### Besonderheiten aus der vorhandenen Architektur

**Notizen:** Die Methoden `openBibleStudyStart()`, `showNotes(_:)` und verwandte Navigationsfunktionen bauen teilweise einen Pfad über `.notes` auf. Ist nur das Journal oder Bible Study aktiviert, muss der Pfad direkt zur entsprechenden `.notesFolder`-Seite führen. Die Zurück-Navigation endet dann bei Plugins.

**Remote:** Die bestehenden Funktionen `deactivateGitHub()` und `deactivateJira()` dürfen beim Ausblenden nicht verwendet werden. Sie löschen unter anderem Kontoverbindungen, Cache- oder Auswahlzustände. Eine eigene Funktion `suspendRemoteSources()` pausiert Provider, Aktualisierungen und Benachrichtigungen. Gespeicherte Anmeldungen und Projektauswahlen bleiben erhalten.

**Einkauf:** Die konfigurierte `shoppingListID` bleibt gespeichert. Die Einkaufsliste bleibt auch bei ausgeblendetem Modul von den allgemeinen Aufgaben ausgeschlossen, damit beim Ausschalten keine Einkaufsartikel als Aufgaben erscheinen.

**Experimente:** Die vorhandenen Planungseingriffe verteilen sich auf `ExperimentPlanning`, `DayView`, `TimelineCanvas` und `DayPlanner`. Alle verwenden künftig dieselbe effektive Pufferabfrage. Ein deaktiviertes Experiment darf keine unsichtbaren Zeitreservierungen erzeugen. Das gespeicherte Experiment bleibt erhalten, sein kalendarischer Zeitraum läuft weiter.

## 5. Suche, Deep Links und Siri

### Suche

Die Filterung muss bereits beim Aufbau der `SearchSources` in [AppEnvironment.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/App/AppEnvironment.swift:1248) erfolgen.

- Ausgeschaltete Module liefern keine Inhaltstreffer.
- Das betrifft auch Notiztitel, Ordnernamen, OCR-Texte, Einkaufsartikel, Personen und abgeschlossene Remote-Aufgaben.
- Die Modulauswahl gehört in den Cache-Schlüssel der Notizsuche.
- Laufende Suchanfragen bei einer Änderung abbrechen oder deren Ergebnisse verwerfen.
- Einstellungstreffer zum erneuten Aktivieren bleiben auffindbar.
- Finanzdaten bleiben grundsätzlich von der globalen Inhaltssuche ausgeschlossen.

### Navigation und externe Aktionen

`AppRouter` erhält eine zentrale Zuordnung von `AppRoute` zu `AppModule?`.

| Route | Erforderliches Modul |
|---|---|
| `.capture`, `.captureMeal`, `.captureWorkout`, `.review` | `capture` |
| `.shopping` | `shopping` |
| `.notesDictate` | `notes` |
| `.bibleStudyStart` | `bibleStudy` |
| `.friends` | `friends` |
| `.adviceToday` | `advice` |
| Planungs- und Routinenrouten | Kern |

Bei einem deaktivierten Ziel öffnet ein Navigationslink die Modulverwaltung mit fokussierter Modulzeile.

> **Notizen ist deaktiviert.**  
> Du kannst den Bereich hier wieder aktivieren.

Entsprechende englische Übersetzung im String-Katalog hinterlegen.

Die Prüfung erfolgt vor dem Setzen von `capturePrefill`, `dictationRequested` und `bibleStudyStartRequested`. Abgelehnte Anfragen werden vollständig verworfen. Ein späteres Einschalten startet weder eine Aufnahme noch einen zuvor angeforderten Schreibvorgang.

Schreibende Siri-Kurzbefehle müssen zusätzlich in `IntentServices` geprüft werden. Dasselbe gilt für Watch-Aktionen, Controls, Teilen-Erweiterung und Assistentenwerkzeuge. Ein deaktiviertes Modul nimmt keine neuen Aktionen entgegen. Das Aktivieren eines Moduls erteilt keine zusätzlichen Datenfreigaben.

## 6. Persistenz, Backup und iCloud

### SwiftData

In [AppSettings.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/Persistence/AppSettings.swift) folgende additive Felder vorsehen.

| Property | Typ und Schema-Default |
|---|---|
| `moduleSetupVersion` | `Int = 0` |
| `remoteModuleEnabled` | `Bool? = nil` |
| `notesModuleEnabled` | `Bool? = nil` |
| `shoppingModuleEnabled` | `Bool? = nil` |
| `captureModuleEnabled` | `Bool? = nil` |
| `alarmModuleEnabled` | `Bool? = nil` |
| `friendsModuleEnabled` | `Bool? = nil` |
| `experimentsModuleEnabled` | `Bool? = nil` |
| `journalModuleEnabled` | `Bool? = nil` |
| `bibleStudyModuleEnabled` | `Bool? = nil` |

`financeEnabled` und `adviceEnabled` bleiben unverändert bestehen.

Die nullable Felder unterscheiden fehlende alte Werte von bewusst ausgeschalteten Modulen. Einzelne Felder ermöglichen unabhängige iCloud-Konfliktauflösung und vermeiden Probleme bei späteren Erweiterungen eines gemeinsamen Bitfelds.

`moduleSetupVersion` ist ausschließlich lokal.

- `0` bedeutet noch nicht klassifiziert.
- `1` bedeutet neue Einrichtung begonnen, Modulauswahl ausstehend.
- `2` bedeutet Auswahl bestätigt oder Bestandsmigration abgeschlossen.

Bei einer neuen Installation muss Zustand `1` vor der automatischen Erzeugung von Standarddaten dauerhaft gespeichert werden. Abschluss der Auswahl schreibt sämtliche Modulwerte und Zustand `2` gemeinsam.

**Schema-Hinweis:** Im Arbeitsverzeichnis wird parallel eine `TagwerkSchemaV1` eingeführt. Vor Umsetzung muss die Schema-Versionierung mit dieser Änderung abgestimmt werden. Eine bereits veröffentlichte V1 benötigt ein tatsächlich eingefrorenes altes Modell und eine V2 mit Lightweight-Migration. Ein V1-Schema, das dynamisch auf dieselben veränderlichen Modelltypen verweist, ist keine belastbare historische Schemadefinition.

### Backup

In [BackupDTOs.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/Backup/BackupDTOs.swift:1905) die neun optionalen Modulfelder mit identischen Namen und Typen in `AppSettingsBackup` aufnehmen.

- Im Export alle expliziten Werte übernehmen.
- Beim Import vorhandene Werte übernehmen.
- Bei fehlenden Feldern die Bestandsregeln für die wiederhergestellten Bereiche anwenden.
- Den abgeschlossenen lokalen Migrationszustand nach erfolgreicher Wiederherstellung setzen.
- Rollback bei fehlgeschlagenem Restore muss auch die Modulwerte zurücksetzen.
- `financeEnabled` verbleibt ausschließlich in `FinanceSettingsBackup` und damit im bisherigen verschlüsselten Finanzteil.
- `adviceEnabled` bleibt im bisherigen `AppSettingsBackup`.

Die Modulauswahl verändert den bestehenden Sicherungsumfang nicht. Insbesondere bleiben deaktivierte Finanzdaten weiterhin gemäß den bisherigen Verschlüsselungsregeln sicherbar. Experimentinhalte und gerätespezifische Wecker werden durch diese Änderung nicht automatisch Bestandteil der Sicherung.

### iCloud

Die neun neuen Modulpräferenzen werden in [CloudPreferences.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/Cloud/CloudPreferences.swift) als separate Schlüssel unter `settings/<propertyName>` aufgenommen.

Zusätzlich ist eine Kompatibilitätsänderung notwendig. Der aktuelle Code in [CloudSync.swift](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/Cloud/CloudSync.swift:133) verlangt sämtliche erwarteten Standardfelder. `CloudPreferences.apply()` weist ebenfalls fehlende Felder zurück.

**Umsetzung:**

1. Pflichtfelder und nachträglich ergänzte optionale Präferenzen im Feldregister unterscheiden.
2. Neue Modulschlüssel nur bei explizit vorhandenen Werten schreiben. `nil` bedeutet unbekannt.
3. Fehlende Modulschlüssel älterer Snapshots vor dem Merge als unbekannte Werte behandeln. Sie dürfen keine lokale Deaktivierung oder Löschung auslösen.
4. Bei einer frischen Installation mit vorhandener Cloud-Auswahl diese vor dem Vorschlagen lokaler Defaults übernehmen.
5. Solange die Erstauswahl aussteht, dürfen deren provisorische Werte keine bestehende Cloud-Konfiguration überschreiben.
6. Bei verspätetem Cloud-Eingang explizite lokale Änderungen über den bestehenden Konfliktmechanismus behandeln. Ohne lokale Entscheidung hat die vorhandene Cloud-Auswahl Vorrang.
7. Nach einem Import die effektiven Module, Navigation, Benachrichtigungen, Suchquellen und Widgets neu auswerten.

`setupCompleted` und `moduleSetupVersion` werden nicht synchronisiert. Die bloßen Sichtbarkeitseinstellungen für Wecker, Gesundheit und Experimente dürfen synchronisiert werden. Weckpläne, Gesundheitseinträge, persönliche Experimentinhalte, Schlüsselbunddaten und gerätespezifische Berechtigungen bleiben ihren bestehenden Speicherregeln unterworfen.

## 7. Deaktivierung und Sonderfälle

| Situation | Verhalten |
|---|---|
| Modul mit gespeicherten Daten | Hinweis „Daten vorhanden“. Beim Ausschalten erklären, dass die Daten erhalten bleiben. |
| Leeres Modul | Sofort ausschalten, ohne zusätzlichen Dialog. |
| Laufender Wecker oder geplante aktive Weckserie | Ausschalten blockieren und „Wecker verwalten“ anbieten. Keine Weckzeiten stillschweigend löschen oder deaktivieren. |
| Cloud deaktiviert Wecker bei lokal aktiven Alarmen | Lokalen Sicherheitszugang einschließlich `WakePresentation` erhalten und Konflikthinweis anzeigen. |
| Offene Bible-Study-Sitzung | Sitzung erhalten. Fortsetzung nach Reaktivierung ermöglichen. Bereits gestartete Aktionen sicher abschließen. |
| Laufendes Experiment | Vorher auf den weiterlaufenden Zeitraum und entfallende Planungsreservierungen hinweisen. |
| Geöffneter Editor | Änderungen speichern beziehungsweise den bestehenden Abbruchdialog verwenden, bevor die Navigation entfernt wird. |
| Deaktivierte Remote-Verbindung | Keine Hintergrundabrufe, keine neuen Remote-Benachrichtigungen und kein automatisches Abmelden. |
| Erneute Aktivierung | Gespeicherte Daten, Einstellungen und zulässige Verbindungen wiederherstellen. |
| Fehlgeschlagene Datenprüfung | Zustand „Datenstatus unbekannt“ anzeigen und konservativ behandeln. |

Die Datenindikatoren dürfen keine sensiblen Details zeigen. Für Finanzen genügt `financeStore.hasData`. Für Notizmodule werden echte Datensätze anhand der Ordnerrolle beziehungsweise des Notiztyps geprüft. Leere automatisch erzeugte Ordner zählen nicht.

## 8. Verifikationsplan

### Unit- und Integrationstests

| Testbereich | Wesentliche Fälle |
|---|---|
| `ModuleMigrationTests` | Neue Installation, vollständige Bestandsinstallation, abgebrochene Einrichtung, vorhandene SwiftData-Daten, ausschließlich Weckerdaten, idempotenter Neustart |
| `ModuleControllerTests` | Alle elf Module, unabhängige Notizbereiche, Erhalt untergeordneter Präferenzen, Finanzintro und Weckerschutz |
| `SetupModelTests` | Fünf Schritte ohne Remote, sechs mit Remote, bestehende Anmeldung, automatische Übersprünge, erneute Einrichtung |
| `SettingsDestinationTests` / `SettingsSearchIndexTests` | Neue Seite, eindeutige IDs, Treffer für deaktivierte Module, bisherige Suchbegriffe |
| `AppRouterTests` | Jede Modulroute aktiv und inaktiv, Cold Start, kein zurückbleibender Prefill oder Diktierauftrag |
| `BackupTests` / `FinanceBackupTests` | Alte und neue Dateien, explizites `false`, fehlende Felder, verschlüsselte Finanzen, fehlgeschlagener Restore |
| `CloudSyncTests` | Alter Snapshot ohne Modulfelder, neues Gerät, verspätete Daten, unabhängige Änderungen, widersprüchliche Änderungen, gemischte App-Versionen |
| Persistenzmigration | Tatsächlichen On-Disk-Store der vorherigen Schemaversion öffnen und vorhandene Daten sowie Modulstatus prüfen |

### UI-Tests

Neue Klasse `ModuleSelectionUITests` mit mindestens folgenden Szenarien:

1. Neuinstallation ohne Zusatzmodule endet mit vier Tabs.
2. Remote aus überspringt GitHub und Jira vollständig.
3. Remote an zeigt den vorhandenen gemeinsamen Anmeldeschritt.
4. Aktivieren und Deaktivieren von Erfassen verändert die Tab-Leiste korrekt.
5. Journal, Bible Study und Rezepte funktionieren jeweils ohne allgemeine Notizen.
6. Ein deaktiviertes Modul verschwindet aus Plugins, Suche und Routinen, behält aber seine Daten.
7. Deep Links zu deaktivierten Modulen öffnen die richtige Einstellungszeile.
8. Finanzen verlangen weiterhin Einführung und gegebenenfalls Verschlüsselungshinweis.
9. Ein geplanter Wecker bleibt erreichbar.
10. Onboarding und Einstellungen bestehen die Layout- und Kontrastprüfung in Deutsch und Englisch, jeweils bei Standardgröße sowie AX5 mit dunkler Darstellung.

Bestehende Tests wie `SetupLayoutUITests`, `TelemetryUITests`, `PluginLayoutUITests`, `RoutineUITests`, `AdviceUITests`, `FinanceUITests` und `SettingsNavigationUITests` bleiben Regressionstests. Neue UI-Testklassen müssen außerdem mit gemessener Laufzeit in die bestehende Shard-Konfiguration aufgenommen werden.

Sämtliche neuen Texte gehören in [Localizable.xcstrings](/Users/melvin/.t3/worktrees/tagwerk/t3-03f411ce-e13ea5e827f2536b/app/Tagwerk/Localizable.xcstrings). `scripts/check-colors.py` und `scripts/check-strings.py` gehören zur Abnahme. Builds und UI-Tests erfolgen über den vorgeschriebenen Remote-CI-Ablauf.

## 9. Empfohlene Implementierungsreihenfolge

1. **Datenmodell und Migration** einschließlich Backup- und Cloud-Kompatibilität.
2. **Modulkatalog und zentrale Zustandsverwaltung** einschließlich bestehender Finanz- und Rat-Schalter.
3. **Modulverwaltung und Onboarding** mit dynamischer Schrittfolge.
4. **Navigation, Plugins, Routinen und Suche** einschließlich unabhängiger Notizbereiche.
5. **Hintergrundprozesse, Siri, Widgets und Watch** einschließlich Wecker-Sicherheitsregeln.
6. **Migrationstests, UI-Regression und Barrierefreiheit.**

**Abnahmekriterium:** Eine neue Installation ist ohne Zusatzmodule als Tagesplaner vollständig nutzbar. Eine bestehende Installation behält nach dem Update ihre gewohnten Zugänge. Jedes optionale Modul lässt sich deaktivieren und anschließend mit seinen vorhandenen Daten wieder nutzen.

Die Spezifikation basiert auf dem untersuchten Repository-Stand `3a02f96a` und den während der Untersuchung sichtbaren parallelen Änderungen. Es wurden keine Dateien bearbeitet und keine Tests ausgeführt. Die vorgeschlagenen Defaults und die Gruppierung sind Designentscheidungen für die Umsetzung.
