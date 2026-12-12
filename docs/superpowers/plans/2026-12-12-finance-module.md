# Modul „Finanzen“ – Implementation Plan

> **For agentic workers:** Strang für Strang, Task für Task, jeweils mit TDD (erst der Test, dann der Code). Schritte als Checkbox (`- [ ]`). Umsetzer: Sonnet; Review durch die Hauptsitzung. Höchstens zwei Umsetzungsagenten gleichzeitig (die Stränge der Freunde-Runde zählen mit).

> **Status:** Stand 12.12.2026. Die Entscheidungen des Besitzers liegen vor (Abschnitt „Entscheidungen“), nichts ist gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `a4f120c5` (`feat/financial-planning-module`, `main` nach dem Merge von Freunde S1). Alle Pfade und Zeilenangaben wurden für diesen Plan im Quelltext nachgelesen; Freunde S2 (`feat/friends-list`) ist in Review und verschiebt einige davon.

**Goal:** Tagwerk bekommt einen abschaltbaren Bereich „Finanzen“: Konten mit von Hand gepflegten Ständen, wiederkehrende und geplante Posten, eine Prognose über zwölf Monate mit Schätzband, Sparziele und fünf Rechner mit offenen Formeln. Ausgeschaltet ist der Bereich nirgends sichtbar; eingeschaltet liegt er hinter einer Zeile am Kopf von „Aufgaben“ und einer eigenen Sperre.

**Architecture:** Die Rechenlogik liegt als reine Wertetypen im neuen Package `TagwerkFinance` (nur Foundation, Tests auf macOS, vom App-Ziel allein gebunden). Die App speichert sechs neue SwiftData-Modelle ohne Beziehungen im bestehenden Container und greift nur über `FinanceStore` darauf zu; `FinanceModel` (`@Observable`, in `AppEnvironment`) liefert den Ansichten die gerechneten Werte. `FinanceLock` hält eine eigene Sperrsitzung über die vorhandene Besitzerprüfung (`DeviceOwnerAuthenticating`). Alle Seiten hängen an einem einzigen Fall `TasksDestination.finance(FinancePage)`, dessen Hülle die Sperre prüft. Finanzdaten stehen nur in einer verschlüsselten Sicherung.

**Tech Stack:** Swift 6, SwiftUI (iOS 27), SwiftData, Swift Charts, LocalAuthentication, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Spec:** `docs/superpowers/specs/2026-12-12-finance-module-design.md` (Abschnitt „Entscheidungen des Besitzers“ ist verbindlich; Formeln und Referenzwerte in Abschnitt 8). Mockups: `docs/superpowers/mockups/2026-12-12-finanzen-modul-mockups.html`. Formvorlage: `2026-12-12-contact-visit-reminders.md`.

**Nicht in diesem Plan:** Stufe 2 (Einzelbuchungen, Kategorien-Auswertung, Budgets, Dateiimport; im Entwurf S6), Bankanbindung, Seite „Module“ oder einklappbarer Kopf von „Aufgaben“ (FM2b, spätere eigene Runde), Entnahmeplan, Leasing gegen Kauf, Fortschreibung des Depots, Fremdwährungen, Widget, Mitteilungen, Apple Watch, Siri, Finanzdaten in Suche, KI-Planung oder Assistent.

## Entscheidungen (vom Besitzer, 12.12.2026, nicht neu verhandeln)

| Kürzel | Entscheidung | Wo im Plan |
|---|---|---|
| FM1b | Konten, Posten, Prognose, Sparziele, Rechner; kein Haushaltsbuch. „Finanzübersicht“ heißt Vermögen und Konten. | S2b, S4 |
| FM2a | Schalter in den Einstellungen (Standard aus), Zeile am Kopf von „Aufgaben“ | S2b |
| FM3c | „Frei bis Monatsende“ oben, darunter Vermögen und Ausblick | S2b (Vermögen), S4 (frei, Ausblick) |
| FM4a | Erfassung von Hand | S2b |
| FM5b | Posten mit Rhythmus, Ende, „kündbar bis“, jährlicher Anpassung | S1, S4 |
| FM6b | Linie mit Schätzband über 12 Monate; Band als Schätzung beschriftet | S1, S4 |
| FM7b | genau fünf Rechner | S1, S3 |
| FM8b | vereinfachter Steuerabzug, Standard aus; Startwerte Einzelveranlagung (1.000 €), ohne Kirchensteuer, änderbar | S1 (Formel, Prüfung am Gesetz), S2a (Felder), S3 (Oberfläche) |
| FM9b | eigene Sperre mit Face ID, beim Einschalten an | S2a (Sitzung), S2b (Oberfläche) |
| FM10b | nur in der verschlüsselten Sicherung | S2a |
| FM11b | zwei Arten lokaler Aufgaben auf Wunsch | S5 |
| FM12b | Package `TagwerkFinance`, Oberfläche und Modelle in `app/Tagwerk/Finance/` | S1, S2a |

Dazu: Mindestpuffer als feste Größe; Depot nur von Hand; nur eine Person; Name „Finanzen“; Rechenkern zuerst. **Zusatz 1:** Beim ersten Einschalten fragt die App einmal, ob die Verschlüsselung der Sicherung eingeschaltet werden soll (S2a Feld, S2b Oberfläche). **Zusatz 2:** Steuerwerte werden vor der Umsetzung am Gesetzeswortlaut geprüft (S1 Task 1.7). **Zusatz 3:** Das Band von ±15 % ist eine Setzung und wird als Schätzung beschriftet (S4).

## Annahmen (gesetzt, gekennzeichnet)

| Nr. | Annahme | Begründung |
|---|---|---|
| A1 | „Heute“ ist der Kalendertag. Ein Posten, der heute fällig ist, gilt als gebucht: Prognose und „Frei bis Monatsende“ zählen nur Fälligkeiten nach heute. | Entwurf 8.3 („ab morgen“); sonst zählte ein Posten doppelt, sobald der Stand ihn enthält. |
| A2 | Das Blatt „Stände eintragen“ schreibt für jedes nicht archivierte Konto einen Stand zum gewählten Tag; ein leeres Feld übernimmt den letzten Stand. Gibt es für Konto und Tag schon einen Stand, wird er ersetzt. | Nur so ist „Stände vom …“ ein Datum und die Summe der liquiden Konten je Tag eindeutig (Vorschlag für die variablen Ausgaben, Entwurf 8.3). |
| A3 | „Vermögen“ ist die Summe der letzten Stände aller nicht archivierten Konten, Schulden negativ. „Stände vom“ ist der älteste dieser letzten Stände. | Entwurf 8.3, Tabelle „Was ist was“. |
| A4 | Der Untertitel der Zeile in „Aufgaben“ zeigt nie einen Betrag, auch ohne Sperre. | Die Zeile steht außerhalb der Sperre und im App-Umschalter. |
| A5 | Beträge liegen im Modell als `Int` (64 Bit), im Rechenkern als `Int64` in `Money`. | Vorhandene Modelle nutzen `Int`; damit entfällt die offene Frage des Entwurfs zu `Int64` in SwiftData. |
| A6 | Der Verweis auf eine angelegte Aufgabe liegt bei den Finanzen (`FinanceRecurringRecord.cancelTaskKey`, `AppSettings.financeBalanceTaskKey`, jeweils `TaskID.key`), nicht in `LocalTask`. | Wie bei den Freunden (dort A6): `LocalTask`, `LocalTaskProvider` und `LocalTaskBackup` bleiben unverändert. |
| A7 | Titel der Aufgaben: „\(Titel des Postens) kündigen“, fällig am Tag „kündbar bis“, und „Kontostände eintragen“, fällig am 1. des Folgemonats, monatlich. Notiz jeweils „Aus Finanzen“. Nie ein Betrag. | Mockup FM11b. |
| A8 | Wiederherstellen: Enthält die Datei keine Finanzdaten, bleiben die des Geräts unberührt; enthält sie welche, ersetzen sie die des Geräts. Sicherheitskopien enthalten Finanzdaten nur, wenn sie verschlüsselt geschrieben werden. | Muster der privaten Notizen (`replacePrivate`); eine Klartext-Sicherheitskopie im Sicherungsordner wäre dasselbe Leck wie eine Klartext-Sicherung. |
| A9 | Alle Einstellungen des Moduls (auch Schalter) reisen im Finanzteil der Sicherung, nicht in `AppSettingsBackup`. | Schätzwert, Puffer und Steuerwerte sind Finanzdaten; ein eingeschaltetes, aber leeres Modul nach einer Klartext-Wiederherstellung wäre verwirrend. |
| A10 | In UI-Tests gibt es Finanzdaten nur mit dem Startargument `-TagwerkUITestFinance`; es schaltet das Modul ein und die Sperre aus. Die Sperre wird nur mit `-TagwerkUITestLockAuthentication` geprüft. | Der Simulator hat keine Face-ID-Abfrage; bestehende Tests sehen keine neue Zeile. |
| A11 | Getippte Beträge: Dezimaltrennzeichen nach Sprache. In einer Sprache mit Komma gilt ein einzelner Punkt mit genau drei Ziffern dahinter als Tausenderpunkt („1.000“ = 1000,00), sonst als Dezimalpunkt („1.5“ = 1,50). Mehr als zwei Nachkommastellen werden abgelehnt. | Wer „1.5“ tippt, meint nie 15 €. |
| A12 | Sätze werden in Prozent mit bis zu drei Nachkommastellen eingegeben und als `Decimal` gerechnet. | 26,375 % braucht drei Stellen. |

## Abweichungen vom Entwurf und Korrekturen

Im Entwurf am 12.12. berichtigt: Status und Entscheidungen; Strang S2 ist in S2a (Daten) und S2b (Oberfläche) geteilt; `LocalTask.swift` bleibt unverändert (A6); `NoteLock` wird nicht umgebaut, nur die Besitzerprüfung zieht in eine eigene Datei; das Band der Prognose wächst mit den tatsächlich abgezogenen variablen Ausgaben (Entwurf 8.3, Präzisierung für den angebrochenen ersten Monat); `FinanceRecurringRecord` hat zusätzlich `goalID` und `cancelTaskKey`; der Vorschlag für die variablen Ausgaben aus zwei Ständen ist Teil von S4. `TagwerkFinance` braucht keinen String-Katalog.

## Global Constraints

- **Texte:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`. Alle Texte des Moduls stehen in `app/Tagwerk/Localizable.xcstrings`; das Package enthält keine Texte der Oberfläche (keine `String(localized:)`, kein `Resources`-Ordner). Kataloge nie von Hand zusammenführen (`scripts/merge-xcstrings.py` ist der Merge-Treiber).
- **Mehrzahl:** zwei Texte und `count == 1 ? … : …` (`Tasks/TaskRow.swift`), keine Pluralvarianten im Katalog.
- **Geld:** `Double` ist für Geldbeträge verboten, auch in Ansichten und Tests. Gerundet wird nur an den Stellen aus Entwurf 8.1. Beträge werden über einen einzigen Helfer formatiert (`FinanceText.amount`), mit `Decimal.FormatStyle.Currency` und Code `EUR`.
- **Gespeicherte Werte:** Neue Modelle haben überall Standardwerte, nichts Eindeutiges, keine Beziehungen. Neue Felder in `AppSettings` haben Standardwerte. In der Sicherung nur neue Felder mit `decodeIfPresent`; `BackupRules.schemaVersion` bleibt 2. Sicherungen von vor diesem Plan lesen sich wie vorher.
- **Schreiben nur über den Speicher:** Keine Ansicht ändert ein Finanzmodell direkt; alles läuft über `FinanceStore`.
- **Modulgrenze:** Außerhalb von `app/Tagwerk/Finance/` und `app/Packages/TagwerkFinance/` ändert das Modul nur die je Strang genannten Dateien. `TagwerkCore` bleibt unverändert (auch `AppRoute` und `BackupRules`). Nur das Ziel `Tagwerk` bindet `TagwerkFinance`.
- **Datenschutz:** Finanzdaten gehen nicht an ChatGPT, nicht in die App Group, nicht in den Widget-Schnappschuss, nicht in `AppTools`, nicht in die globale Suche und nicht ins Systemprotokoll (keine Beträge oder Titel in `Logger`- und `print`-Aufrufen). Ein Test prüft die Quelltexte von `Tagwerk/AI/`, `Tagwerk/Search/`, `Tagwerk/Intents/` und der Widget-, Share- und Watch-Ziele auf das Wort `Finance` (Muster: `TagwerkTests/ConsentFollowUpTextTests.swift:21–48` liest Quelltext über `#filePath`).
- **Nie nur Farbe:** Zustände (Warnmonat, Lücke, im Plan, geschätzt) tragen immer Text oder Zeichen. Farben nur `.greenText`, `.orangeText`, `.redText`, `.secondaryText` (`Common/TextTones.swift`). Geschätzte Werte tragen „≈“ und das Wort „geschätzt“ oder „etwa“.
- **Keine Beratung:** Jeder Rechner trägt den Satz „Rechenbeispiel zu deinen Annahmen, keine Anlage-, Steuer- oder Rechtsberatung.“ Kein Text empfiehlt ein Produkt oder eine Entscheidung.
- **UI-Tests und CI:** Jede neue UI-Testklasse bekommt eine Zeile in `app/TagwerkUITests/ui-test-durations.txt` (Schätzwert, im letzten Task des Strangs nachmessen). Jeder Audit ist eine eigene Testmethode mit frischem Start und festem Takt (`AuditAllowlist.fixedClockArguments`). UI-Tests prüfen Kennungen und Textanfänge; Beträge nur dort, wo sie nicht vom Tag abhängen (Kontostände, Monatssummen, Ergebnisse der Rechner). Formatierte Beträge enthalten ein geschütztes Leerzeichen vor „€“: mit `BEGINSWITH` auf die Ziffern prüfen, nie auf die ganze Zeichenkette.
- **Tests nur über `scripts/ci-remote-test.py`** (`AGENTS.md`): kein lokales `xcodebuild`, kein Aufruf von `app/test-all.sh`, kein eigener Simulator, keine fremden Prozesse beenden. Getestet wird der gepushte Commit.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Commits im Stil `feat: …`/`fix: …`/`test: …`, ohne Hinweis auf KI, ohne Co-Authored-By. Branches ohne Präfix `claude/`.
- Auffällige Fehler werden behoben, auch wenn sie schon vorher bestanden; ein Wackeltest wird mit `--repeat` gemessen und an der Ursache behoben.

## Review Focus

Eingaben und Zustände, die der Entwurf nicht ausbuchstabiert und die am ehesten Schaden anrichten; jede hat ihren Test im genannten Task.

1. **Rundung an der falschen Stelle** (Zwischenergebnis gerundet, Summe der Tilgungen ≠ Darlehen, letzte Rate negativ bei sehr kleinem Rest): Eigenschaftstests in S1 Task 1.5.
2. **Getippter Betrag wird um den Faktor 10, 100 oder 1000 falsch gelesen** („1.5“, „1.000“, „1,234.56“, Minuszeichen, Leerzeichen, „€“): S1 Task 1.1 (A11).
3. **Posten am 29., 30. oder 31.**, Anker in der Zukunft, Ende mitten im Monat, Anpassung über den Jahreswechsel: S1 Task 1.2.
4. **Finanzdaten in einer Klartextdatei**: unverschlüsselte Sicherung, unverschlüsselte Sicherheitskopie, automatische Sicherung, Einstellungen des Moduls in `AppSettingsBackup`. Der Test durchsucht das erzeugte JSON nach jedem Betrag und Titel der Testdaten: S2a Task 2a.4.
5. **Wiederherstellen ersetzt Finanzdaten ohne Sicherheitsnetz** (Datei mit Finanzdaten, Verschlüsselung auf dem Gerät aus): Die Vergleichsansicht nennt es vor dem Ersetzen: S2a Task 2a.4.
6. **Sperre umgehbar**: tiefer Pfad im Navigationsstapel nach dem Sperren, Rückkehr aus dem Hintergrund, App-Umschalter, Blatt „Stände eintragen“ offen beim Sperren, Aufgabe „Kontostände eintragen“ öffnet das Blatt ohne Prüfung: S2a Task 2a.3, S2b Task 2b.2, S5 Task 5.2.
7. **Modul ausgeschaltet, Daten vorhanden**: keine Zeile, kein Suchtreffer außer der Einstellungsseite, Aufgaben aus Finanzen bleiben normale Aufgaben, die Sicherung enthält die Daten weiterhin (verschlüsselt): S2b Task 2b.1.

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/`, Stand `a4f120c5`.

| Stelle | Ist |
|---|---|
| `project.yml:19–31, 39–45` | Sechs lokale Packages unter `packages:`; das Ziel `Tagwerk` bindet alle sechs. Widget (`:98`) und Share (`:122`) binden nur `TagwerkCore`. |
| `project.yml:63`, `Tagwerk/Info.plist:46`, `Tagwerk/InfoPlist.xcstrings` | `NSFaceIDUsageDescription`: „Tagwerk entsperrt damit gesperrte Notizen und private Ordner.“ `scripts/check-strings.py` verlangt, dass der deutsche Text im Katalog dem in `project.yml` gleicht. |
| `test-all.sh:119–126, 791–808` | `PACKAGE_TEST_PLATFORM`; die Paket-Stufe läuft über `Packages/*`. Ein Package ohne Eintrag läuft im Simulator; für `macos` muss `Package.swift` `.macOS(` nennen. |
| `Packages/GitHubKit/Package.swift` | Muster: `swift-tools-version: 6.0`, `platforms: [.iOS("27.0"), .macOS("27.0")]`. |
| `scripts/sync-strings.sh:147–155` | Schleife über `Packages/*`; ein Package ohne `Sources/<Name>/Resources/Localizable.xcstrings` wird übersprungen. |
| `.github/workflows/tests.yml:417, 575` | Cache-Schlüssel über `app/project.yml` und `app/Packages/*/Package.swift`: S1 löst einmal einen kalten Build aus. |
| `Tagwerk/Persistence/ModelContainerFactory.swift:5–18` | Schema als Liste der Modelle, nicht versioniert; zuletzt kamen `FriendRecord`, `FriendContactRecord`, `FriendSuggestionDismissal` dazu. |
| `Tagwerk/Persistence/AppSettings.swift:174–194, 283–310` | `noteLockEnabled`, `noteLockExplained`, `backupIncludesPrivateNotes`, `backupEncryptionEnabled` (Standard `false`); Muster für Schalter mit Standardwert (`adviceEnabled`, `friendCloseDays` …). |
| `Tagwerk/Notes/NoteLock.swift:6–66` | `DeviceOwnerAuthenticating`, `DeviceBiometry`, `SystemDeviceOwnerAuthenticator`, `FixedDeviceOwnerAuthenticator` (nur `DEBUG` und Simulator). `:68–250` `NoteLock` ist an `NoteStore`, `NoteRecord` und den Assistenten gebunden und wird nicht wiederverwendet. |
| `Tagwerk/App/AppEnvironment.swift:195–197, 244` | Wahl des Prüfers (`UITestMode.lockAuthentication`), Aufbau von `NoteLock`. |
| `Tagwerk/App/TagwerkApp.swift:104–131` | `scenePhase`: `:107` `noteLock.refresh()` bei aktiv, `:131` `noteLock.appDidEnterBackground()`. |
| `Tagwerk/Notes/LockedContentView.swift:47`, `Notes/NotesListView.swift:78` | `LockCoverView` und das Muster `.overlay { if isProtected, scenePhase != .active { LockCoverView() } }` für den App-Umschalter. |
| `Tagwerk/Tasks/TasksEntrySection.swift:58–62, 125–127` | Vier Zeilen am Kopf von „Aufgaben“; `bibleStudyRow` ist das Muster einer Zeile, die an einem Schalter hängt. Freunde S2 fügt `friendsRow` hinzu. |
| `Tagwerk/Tasks/TasksDestination.swift:5–22`, `Tasks/TaskListView.swift:114–129` | Ziele des Stapels und ihre Seiten. |
| `Tagwerk/Settings/SettingsDestination.swift:5–29`, `SettingsView.swift:87–103`, `SettingsSearchIndex.swift` | Jede Seite der Einstellungen hat einen Fall (`CaseIterable`), eine Zeile und Einträge im Suchindex; `SettingsDestinationTests`, `SettingsSearchIndexTests` und `SettingsNavigationUITests` laufen über alle Fälle. |
| `Tagwerk/Backup/BackupService.swift:14–31, 173–198, 267–269, 300–306` | `Header`/`Envelope` mit `includesPrivateNotes`; `writingKey()` liefert den Schlüssel nur bei eingeschalteter Verschlüsselung; `makeBackupFile` verschlüsselt, `makeBackupData` baut das JSON; `restore` reicht `replacePrivate` durch; `makeSafetyCopyData` schreibt den ganzen Stand, verschlüsselt nur mit Schlüssel. |
| `Tagwerk/Backup/BackupDTOs.swift:1966, 2077, 2085, 2152, 2185–2295` | `BackupEntities` (flache Listen), `modelNames`, Sammeln (`includePrivate`), Wiederherstellen (`replacePrivate`), Löschen und Einfügen; `bibleStudySessions` (`:2124, 2230, 2294`) ist das Muster eines Teils, der nur unter einer Bedingung gesammelt und ersetzt wird. |
| `Tagwerk/Backup/BackupCoverage.swift:7–17`, `TagwerkTests/BackupTests.swift:283–311, 450–452` | Ausnahmen mit Grund; die Tests gehen per `Mirror` über alle Listen von `BackupEntities` und vergleichen `modelNames` mit dem Schema. |
| `Tagwerk/Backup/BackupCoverageView.swift:41–49`, `BackupSettingsView.swift:130–139`, `BackupEncryptionView.swift:7–62`, `RestoreComparisonSheet.swift:21` | Liste „Was wird gesichert?“, Zeile „Verschlüsselung“ (`NavigationLink` ohne eigenen Fall in `SettingsDestination`), Seite mit Passwort-Blatt, Vergleich vor dem Wiederherstellen. |
| `Tagwerk/Tasks/TaskListModel.swift:114, 392, 678`, `App/AppEnvironment.swift:529` | `onCompletedItem` (zentraler Haken nach jedem Abhaken), `createReturning(_:in:)`. |
| `Tagwerk/Tasks/UndoCenter.swift`, `App/AppEnvironment.swift` (`environment.undo.show`) | Rückgängig-Kapsel. |
| `Tagwerk/Projects/ProjectProgressChart.swift:13–42` | Swift Charts mit `.accessibilityElement(children: .ignore)`, Label, Wert und Kennung: Muster für das Diagramm der Prognose. |
| `Packages/TagwerkCore/Sources/TagwerkCore/NumberEntry.swift`, `Tagwerk/Common/ValueEntryModel.swift` | Lesen `Double`, keine negativen Werte: für Geld nicht benutzen. |
| `Tagwerk/App/UITestMode.swift:22–63, 90`, `App/DemoData.swift:22–61` | Startargumente (`-TagwerkUITestLockAuthentication` liefert feste Antworten der Prüfung) und Demo-Daten. |
| `TagwerkUITests/UITestCase.swift:41, 75`, `BibleReadingPlanUITests.swift:10, 254–259`, `NoteLockUITests.swift:10`, `AuditAllowlist.swift:12, 658` | `extraLaunchArguments`, `auditLaunchArguments`, Muster der AX5/dunkel-Klasse, Antworten der Sperre, fester Takt, `AuditAllowlist.audit`. |
| `TagwerkUITests/ui-test-durations.txt`, `nightly-only.txt`, `scripts/ci-dispatch-plan.py:50`, Kopf von `.github/workflows/tests.yml` | Gewichte der Shards, Klassen nur für die Nacht, Lauf-Budget (Formel im Kopf des Workflows). |

## Rechenkern (`app/Packages/TagwerkFinance`)

`Package.swift`: `swift-tools-version: 6.0`, `platforms: [.iOS("27.0"), .macOS("27.0")]`, ein Ziel `TagwerkFinance` ohne Abhängigkeiten und ohne Ressourcen, Testziel `TagwerkFinanceTests`. Alle Typen `public`, `Sendable`, `Hashable`; Eingaben der Rechner zusätzlich `Codable` (gespeicherte Rechnungen). Fehler der Eingabe sind Werte, keine Abstürze.

```swift
// Money.swift
public struct Money: Sendable, Hashable, Comparable, Codable {
    public var cents: Int64
    public init(cents: Int64)
    /// Rounds half away from zero to two digits (`NSDecimalNumber.RoundingMode.plain`).
    public init(rounding amount: Decimal)
    public var amount: Decimal
    public static func rounded(_ amount: Decimal, scale: Int = 2) -> Decimal
    /// Rounds a positive amount up to the next cent (monthly rate of a savings goal).
    public static func roundedUp(_ amount: Decimal) -> Decimal
}
public enum FinanceLimits {                      // spec 8.1
    public static let amount: ClosedRange<Decimal>      // 0.01 ... 100_000_000
    public static let months = 1...600
    public static let yearlyRate: ClosedRange<Decimal>  // -0.10 ... 0.30
}
public enum FinanceInputError: Error, Sendable, Hashable { case amountOutOfRange, termOutOfRange, rateOutOfRange, emptySeries }

// MoneyEntry.swift
public enum MoneyEntry {
    /// Reads a typed amount; nil when it is empty, not a number or has more than two fraction digits (assumption A11).
    public static func cents(from text: String, locale: Locale, allowsNegative: Bool) -> Int64?
    /// Reads a typed percentage ("6", "3,6", "26,375") as a fraction (0.06); at most three fraction digits.
    public static func fraction(fromPercent text: String, locale: Locale) -> Decimal?
}

// FinanceDay.swift (Gregorian arithmetic without Calendar)
public struct FinanceMonth: Sendable, Hashable, Comparable { public var year: Int; public var month: Int
    public func adding(months: Int) -> FinanceMonth; public func months(to other: FinanceMonth) -> Int; public var numberOfDays: Int }
public struct FinanceDay: Sendable, Hashable, Comparable { public var year: Int; public var month: Int; public var day: Int
    public init?(key: String); public var key: String            // "YYYY-MM-DD"
    public var monthValue: FinanceMonth
    public func days(to other: FinanceDay) -> Int; public func fullMonths(to other: FinanceDay) -> Int; public func fullYears(to other: FinanceDay) -> Int }

// FinanceRecurrence.swift (spec 8.2)
public enum FinanceDirection: String, Sendable, Codable { case income, expense, saving }
public struct RecurringItem: Sendable, Hashable, Identifiable { public var id: UUID; public var direction: FinanceDirection; public var amount: Money
    public var intervalMonths: Int; public var anchor: FinanceDay; public var end: FinanceDay?; public var adjustBasisPointsPerYear: Int?; public var isPaused: Bool }
public struct FinanceOccurrence: Sendable, Hashable { public var itemID: UUID; public var direction: FinanceDirection; public var day: FinanceDay; public var amount: Money }
public enum FinanceRecurrence {
    public static func occurrence(of item: RecurringItem, in month: FinanceMonth) -> FinanceOccurrence?
    /// Occurrences with `after < day <= through`, sorted by day; paused items have none.
    public static func occurrences(of items: [RecurringItem], after: FinanceDay, through: FinanceDay) -> [FinanceOccurrence]
    public static func next(of item: RecurringItem, after: FinanceDay) -> FinanceOccurrence?
    /// Current amount divided by the interval, unrounded ("je Monat", longer rhythms pro rata).
    public static func monthlyEquivalent(of item: RecurringItem, on day: FinanceDay) -> Decimal
}

// CashflowForecast.swift (spec 8.3)
public struct PlannedItem: Sendable, Hashable, Identifiable { public var id: UUID; public var direction: FinanceDirection; public var amount: Money; public var day: FinanceDay; public var isIncluded: Bool }
public struct ForecastInput: Sendable, Hashable { public var today: FinanceDay; public var liquidStart: Money; public var recurring: [RecurringItem]; public var planned: [PlannedItem]
    public var variablePerMonth: Money; public var marginPercent: Int; public var buffer: Money; public var months: Int /* 12 */ }
public struct ForecastMonth: Sendable, Hashable { public var month: FinanceMonth; public var income, expenses, savings, plannedNet, variable: Money
    public var middle, lower, upper: Money; public var isBelowBuffer: Bool; public var plannedItemIDs: [UUID] }
public struct Forecast: Sendable, Hashable { public var months: [ForecastMonth]; public var warningMonth: FinanceMonth? }
public struct FreeUntilMonthEnd: Sendable, Hashable { public var free: Money; public var due: Money; public var buffer: Money; public var expectedIncome: [FinanceOccurrence] }
public enum CashflowForecast {
    public static func forecast(_ input: ForecastInput) -> Forecast
    public static func freeUntilMonthEnd(_ input: ForecastInput) -> FreeUntilMonthEnd
}

// VariableSpendingEstimate.swift (spec 8.3, suggestion from two balance days)
public enum VariableSpendingEstimate {
    public static let minimumDays = 21
    /// Whole euros per month, never negative; nil when the days are less than `minimumDays` apart.
    public static func perMonth(liquidAt first: Money, on firstDay: FinanceDay, liquidAt second: Money, on secondDay: FinanceDay,
                                recurring: [RecurringItem], planned: [PlannedItem]) -> Money?
}

// SavingsGoal.swift (spec 8.4)
public struct SavingsGoalStatus: Sendable, Hashable { public var remainingMonths: Int; public var requiredPerMonth: Money; public var assignedPerMonth: Money
    public var gapPerMonth: Money; public var isDue: Bool; public var isReached: Bool; public var isOnTrack: Bool }
public enum SavingsGoal { public static func status(target: Money, saved: Money, today: FinanceDay, targetDay: FinanceDay, assignedPerMonth: Decimal) -> SavingsGoalStatus }

// SavingsPlan.swift (spec 8.5, 8.6)
public enum PaymentTiming: String, Sendable, Codable { case endOfMonth, startOfMonth }
public struct SavingsPlanInput: Sendable, Hashable, Codable { public var start: Decimal; public var monthlyRate: Decimal; public var yearlyReturn: Decimal; public var years: Int
    public var timing: PaymentTiming; public var yearlyIncrease: Decimal; public var yearlyCosts: Decimal; public var inflation: Decimal }
public struct SavingsPlanResult: Sendable, Hashable { public var futureValue, deposits, gain, realFutureValue: Money; public var netReturn, realReturn: Decimal
    public var yearly: [SavingsPlanYear] /* year, deposits so far, value */ }
public enum SavingsPlan {
    public static func result(_ input: SavingsPlanInput) throws(FinanceInputError) -> SavingsPlanResult
    public static func requiredRate(target: Decimal, start: Decimal, months: Int, yearlyReturn: Decimal, yearlyCosts: Decimal) throws(FinanceInputError) -> RequiredRate   // .rate(Money) | .reachedWithoutRates
    public static func requiredMonths(target: Decimal, start: Decimal, monthlyRate: Decimal, yearlyReturn: Decimal, yearlyCosts: Decimal) throws(FinanceInputError) -> Int?   // nil: never within 600 months
}

// Loan.swift (spec 8.7)
public enum LoanTerm: Sendable, Hashable, Codable { case months(Int); case initialRepayment(Decimal) }
public struct LoanInput: Sendable, Hashable, Codable { public var principal: Decimal; public var yearlyRate: Decimal; public var term: LoanTerm
    public var horizonMonths: Int? /* Zinsbindung */; public var extraRepayment: Decimal?; public var extraRepaymentMonth: Int? /* 1...12 */ }
public struct LoanRow: Sendable, Hashable { public var month: Int; public var payment, interest, principal, extra, balance: Money }
public struct LoanResult: Sendable, Hashable { public var monthlyPayment: Money; public var rows: [LoanRow] /* until paid off, at most 600 */
    public var totalInterest: Money; public var monthsToPayOff: Int?; public var balanceAtHorizon: Money?; public var interestUntilHorizon: Money?; public var neverPaidOff: Bool }
public enum Loan { public static func result(_ input: LoanInput) throws(FinanceInputError) -> LoanResult
    public static func closedFormBalance(principal: Decimal, yearlyRate: Decimal, payment: Decimal, months: Int) -> Decimal }

// InvestmentAppraisal.swift (spec 8.8)
public struct InvestmentInput: Sendable, Hashable, Codable { public var cashFlows: [Decimal] /* year 0 first */; public var discountRate: Decimal
    public static func series(purchase: Decimal, yearlySurplus: Decimal, years: Int, residualValue: Decimal) -> [Decimal] }
public struct InvestmentResult: Sendable, Hashable { public var netPresentValue: Money; public var internalRate: Decimal? /* nil unless exactly one sign change */
    public var paybackYears: Decimal?; public var discountedPaybackYears: Decimal? }
public enum InvestmentAppraisal { public static func result(_ input: InvestmentInput) throws(FinanceInputError) -> InvestmentResult
    public static func netPresentValue(_ cashFlows: [Decimal], rate: Decimal) -> Decimal }

// PurchasingPower.swift (spec 8.9), CapitalGainsTax.swift (spec 8.10)
public enum PurchasingPower { public static func valueToday(of amount: Decimal, inflation: Decimal, years: Int) -> Money
    public static func amountNeeded(for amount: Decimal, inflation: Decimal, years: Int) -> Money }
public struct CapitalGainsTaxSettings: Sendable, Hashable, Codable { public var rate: Decimal; public var allowance: Decimal; public var partialExemption: Decimal
    public static let germany2026: CapitalGainsTaxSettings          // 0.26375, 1000, 0.30 (after the check in task 1.7)
    public static let partialExemptionSteps: [Decimal] }            // 0, 0.15, 0.30
public enum CapitalGainsTax { public static func tax(gain: Decimal, settings: CapitalGainsTaxSettings) -> Money }
```

Nicht ganzzahlige Potenzen (Monatsfaktor aus der Jahresrendite, `ln` bei der Dauer, Intervallhalbierung des internen Zinsfußes) rechnen genau diesen Faktor in `Double` und gehen danach als `Decimal` weiter (Entwurf 8.1); ganzzahlige Potenzen bleiben in `Decimal` (`pow(_: Decimal, _: Int)`).

## Datenmodell (App)

Neu: `Tagwerk/Finance/FinanceRecords.swift`. Felder nach Entwurf Abschnitt 7; Beträge `Int` in Cent, Tage als „JJJJ-MM-TT“.

| Modell | Felder (Standardwert) |
|---|---|
| `FinanceAccountRecord` | `id`, `name` (""), `kindRaw` ("checking"; `checking`, `savings`, `cash`, `securities`, `liability`, `other`), `countsAsLiquid` (true), `sortIndex` (0), `isArchived` (false), `note` (""), `createdAt` |
| `FinanceBalanceRecord` | `id`, `accountID`, `dayKey` (""), `amountCents` (0), `createdAt` |
| `FinanceRecurringRecord` | `id`, `title` (""), `directionRaw` ("expense"), `amountCents` (0), `intervalMonths` (1), `anchorDayKey` (""), `endDayKey` (nil), `adjustBasisPointsPerYear` (nil), `categoryRaw` ("other"), `cancelByDayKey` (nil), `cancelTaskKey` (nil), `goalID` (nil), `isPaused` (false), `note` (""), `createdAt` |
| `FinancePlannedItemRecord` | `id`, `title` (""), `directionRaw` ("expense"), `amountCents` (0), `dayKey` (""), `isIncluded` (true), `note` (""), `createdAt` |
| `FinanceGoalRecord` | `id`, `title` (""), `targetCents` (0), `targetDayKey` (""), `savedCents` (0), `accountID` (nil), `createdAt` |
| `FinanceCalculationRecord` | `id`, `kindRaw` ("savingsPlan"; `savingsPlan`, `savingsGoal`, `loan`, `investment`, `purchasingPower`), `title` (""), `parametersVersion` (1), `parameters` (`Data`, JSON der `Codable`-Eingabe aus dem Package), `createdAt` |

Eintrag aller sechs Modelle in `ModelContainerFactory.schema` nach `FriendSuggestionDismissal.self`. Das Schema ist nicht versioniert: neue Entitäten und neue Felder mit Standardwert übernimmt SwiftData ohne Migrationsplan, wie zuletzt bei den Freunden.

**`AppSettings`** (neu, nach den Feldern der Freunde): die vierzehn Felder aus Entwurf Abschnitt 7 (`financeEnabled` … `financeTaxValuesDayKey`), dazu berechnet `var financeTaxSettings: CapitalGainsTaxSettings` (ab S2b, weil erst dann das Package gebunden gelesen wird; in S2a bleiben es die rohen Felder).

**Neu: `Tagwerk/Finance/FinanceStore.swift`** (`@MainActor`, auf `modelContainer.mainContext`, eigene Uhr `now` für Tests, beobachtbare `revision`):

| Funktion | Verhalten |
|---|---|
| `accounts(includingArchived:)`, `account(_:)` | nach `sortIndex`, dann `createdAt` |
| `addAccount(name:kind:)`, `update(_:…)`, `archive(_:)`, `deleteAccount(_:)` | Name wird gekürzt; leer ist `nil`. `countsAsLiquid` startet nach der Art (an für `checking`, `savings`, `cash`). Löschen entfernt auch die Stände und löst `accountID` an Sparzielen. |
| `balances(of:)`, `latestBalance(of:)`, `setBalance(accountID:day:cents:)`, `deleteBalance(_:)` | höchstens ein Stand je Konto und Tag (ersetzen); ein Tag nach heute wird abgelehnt |
| `recordBalances(day:values: [UUID: Int?])` | schreibt für jedes nicht archivierte Konto einen Stand (A2) |
| `recurring()`, `addRecurring(_:)`, `update(_:)`, `deleteRecurring(_:)`, `setPaused(_:_:)` | Betrag immer positiv, `intervalMonths` auf 1…24 begrenzt |
| `plannedItems()`, `add…`, `update…`, `delete…`, `setIncluded(_:_:)` | |
| `goals()`, `add…`, `update…`, `delete…` | Löschen löst `goalID` an Posten |
| `calculations()`, `saveCalculation(kind:title:parameters:)`, `renameCalculation`, `deleteCalculation` | |
| `setCancelTaskKey(_:for:)`, `recurring(forCancelTaskKey:)` | Verweise auf Aufgaben (S5) |
| `deleteAll()` | entfernt alle sechs Modelle und setzt die Schätzwerte, den Puffer, die Steuerwerte und `financeBalanceTaskKey` zurück; Schalter bleiben |
| `hasData` | irgendein Datensatz vorhanden |

**Neu: `Tagwerk/Finance/FinanceLock.swift`** (`@MainActor @Observable`): `isUnlocked`, `canAuthenticate`, `biometry`, `isActive` (Schalter an und Gerätecode gesetzt), `isConcealed` (`isActive && !isUnlocked`), `unlock(reason:) async -> Bool` (eine Abfrage zugleich, Generationenzähler wie `NoteLock.unlock`), `lockNow()`, `appDidEnterBackground()`, `refresh()`, `setEnabled(_:) async -> Bool` (Ein- und Ausschalten verlangt die Prüfung; ohne Gerätecode lässt sich die Sperre nicht einschalten, aber immer ausschalten). Eigener Text der Abfrage: „Tagwerk entsperrt damit den Bereich Finanzen.“ Eine Entsperrung der Notizen öffnet die Finanzen nicht und umgekehrt.

### Sicherung

- `FinanceAccountBackup`, `FinanceBalanceBackup`, `FinanceRecurringBackup`, `FinancePlannedItemBackup`, `FinanceGoalBackup`, `FinanceCalculationBackup` (`BackupEntity`, `modelName` = Name des Modells) nach `FriendContactBackup`; in `BackupEntities` als flache Listen `financeAccounts` … `financeCalculations` (`decodeIfPresent(…) ?? []`), in `modelNames` ergänzt. Dazu `financeSettings: FinanceSettingsBackup?` mit allen vierzehn Feldern der Einstellungen (A9); `AppSettingsBackup` bekommt kein Finanzfeld.
- `BackupService.Header` und `Envelope`: neues Feld `includesFinance: Bool?` (fehlt in alten Dateien, gelesen als `false`).
- Sammeln: `BackupEntities.init(collecting:settings:includePrivate:includeFinance:attachments:)`; ohne `includeFinance` bleiben die sechs Listen leer und `financeSettings` `nil`. `makeBackupFile` setzt `includeFinance = (Schlüssel vorhanden) && settings.financeInBackup && (settings.financeEnabled || store.hasData)`; `makeBackupData` allein (Klartext) nimmt nie Finanzdaten auf. `makeSafetyCopyData` nimmt sie nur mit Schlüssel auf (A8).
- Wiederherstellen: `restore(into:settings:replacePrivate:replaceFinance:attachments:)` mit `replaceFinance = header.includesFinance == true`. Nur dann werden die sechs Modelle gelöscht und eingefügt und `financeSettings` angewendet; sonst bleibt alles Finanzielle auf dem Gerät, wie es ist.
- `RestoreComparisonSheet`: eine Zeile „Finanzen“ (Zahl der Konten und Posten auf dem Gerät und in der Datei, ohne Beträge) und, wenn `replaceFinance` gilt und die Verschlüsselung auf dem Gerät aus ist, der Satz „Die Finanzdaten auf diesem iPhone werden ersetzt. Die Sicherheitskopie enthält sie nicht, weil die Verschlüsselung der Sicherung aus ist.“
- `BackupCoverageView`: Zeile je nach Zustand: „Finanzen (verschlüsselt)“ unter „Wird gesichert“ oder „Finanzen: nur in einer verschlüsselten Sicherung“ unter „Wird nicht gesichert“; nur bei eingeschaltetem Modul oder vorhandenen Daten.
- `BackupCoverage.excluded` bleibt unverändert: Alle sechs Modelle haben einen `BackupEntity`-Wert. `BackupRules.schemaVersion` bleibt 2.

## Oberfläche

Bilder: Mockup-Abschnitt „Kernansichten nach den Empfehlungen“ sowie FM2a, FM3c, FM5b, FM6b, FM7b, FM8b, FM9b, FM10b, FM11b.

**Dateien in `Tagwerk/Finance/`** (ab S2b): `FinanceModel.swift`, `FinanceText.swift` (alle Texte, die rechnen oder formatieren), `FinancePage.swift` (Ziele und die Hülle mit der Sperre), `FinanceLockedView.swift`, `FinanceIntroSheet.swift`, `FinanceSettingsView.swift`, `FinanceOverviewPage.swift`, `FinanceAccountRow.swift`, `FinanceAccountSheet.swift`, `FinanceAccountPage.swift` (Verlauf), `FinanceBalancesSheet.swift`, `MoneyField.swift`, `PercentField.swift`; ab S3 `Calculators/` (`FinanceCalculatorsPage.swift`, je Rechner eine Seite, `FinanceFormulaSection.swift`, `LoanScheduleView.swift`, `CashFlowSeriesEditor.swift`); ab S4 `FinanceRecurringPage.swift`, `FinanceRecurringSheet.swift`, `FinancePlannedSheet.swift`, `FinanceForecastPage.swift`, `FinanceForecastChart.swift`, `FinanceForecastTable.swift`, `FinanceGoalsPage.swift`, `FinanceGoalSheet.swift`; ab S5 `FinanceTasks.swift`.

**Ziele:** `TasksDestination.finance(FinancePage)` mit `enum FinancePage: Hashable { case overview, account(UUID), recurring, forecast, goals, calculators, calculator(FinanceCalculatorKind, saved: UUID?) }`. `TaskListView` bekommt eine Zeile: `case .finance(let page): FinancePageView(page: page)`. `FinancePageView` zeigt `FinanceLockedView`, solange `financeLock.isConcealed`, sonst die Seite; darüber `.overlay { if financeLock.isActive, scenePhase != .active { LockCoverView() } }`. Ist das Modul ausgeschaltet, zeigt die Hülle „Finanzen sind ausgeschaltet“ mit einem Verweis auf die Einstellungen (ein alter Pfad im Stapel).

**Einstellungen** (`SettingsDestination.finance`, Titel „Finanzen“, Zeile in `SettingsView` im Abschnitt mit „Routinen“ und „Notizen“, Symbol `eurosign.circle`):

| Abschnitt | Inhalt |
|---|---|
| – | Schalter „Finanzen verwenden“ (`financeSettings.enabled`); Fußtext „Finanzen bleiben auf diesem iPhone. Die KI-Funktionen, Widgets und die Suche sehen sie nicht.“ |
| Schutz | „Finanzen mit Face ID schützen“ (Wortlaut nach `biometry`, wie bei den Notizen); ohne Gerätecode ausgegraut mit „Ohne Gerätecode lässt sich nichts sperren.“ |
| Sicherung | Schalter „In die Sicherung aufnehmen“; Zeile „Verschlüsselung der Sicherung: Ein/Aus“ (öffnet `BackupEncryptionView`); bei „Aus“ der Fußtext „Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert. Solange die Verschlüsselung aus ist, fehlen sie in der Datei.“ |
| Prognose | „Variable Ausgaben je Monat“ (`MoneyField`, „≈ geschätzt“), „Spanne der Schätzung“ (Schrittzähler 5–50 %), „Mindestpuffer“ (ab S4 wirksam; die Felder stehen ab S2b) |
| Steuer (ab S3) | Satz, Sparer-Pauschbetrag, Teilfreistellung (0, 15, 30 %), „Stand: Startwerte, Rechtsstand 2026“ oder „Geändert am …“, „Auf Startwerte zurücksetzen“ |
| Aufgaben (ab S5) | „Kündigungsfristen als Aufgabe anbieten“, „Kontostände eintragen als Aufgabe anbieten“ |
| – | „Alle Finanzdaten löschen“ mit Rückfrage (verlangt die Prüfung, wenn die Sperre aktiv ist) |

**Erstes Einschalten:** `FinanceIntroSheet` mit drei Aussagen (bleibt auf dem iPhone, für die KI unsichtbar, mit Face ID geschützt) und „Verstanden“ (`finance.intro.done`); setzt `financeIntroShown` und, wenn ein Gerätecode gesetzt ist, `financeLockEnabled`. Danach, falls `backupEncryptionEnabled == false` und `financeEncryptionPromptShown == false`: Abfrage „Sicherung verschlüsseln?“ mit dem Text „Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert. Die Verschlüsselung ist gerade aus.“ und den Tasten „Verschlüsselung einrichten“ (schiebt `BackupEncryptionView` auf den Stapel der Einstellungen) und „Nicht jetzt“. Beide setzen `financeEncryptionPromptShown`. Abbrechen des Blatts lässt den Schalter aus.

**Zeile in „Aufgaben“** (`financeRow` als letzte Zeile des Abschnitts, nur bei `financeEnabled`, Kennung `tasks.finance`, Symbol `eurosign.circle`): Untertitel „Gesperrt“ (verdeckt), „Konten anlegen“ (keine Konten), sonst „Stände vom 10. Dez.“ (A3, A4).

**Sperrseite** (`FinanceLockedView`): Schloss, „Finanzen sind gesperrt“, „Entsperre mit Face ID oder dem Gerätecode.“, Taste „Entsperren“ (`finance.unlock`), Fußtext „Bleibt offen, bis du Tagwerk verlässt.“ Die Abfrage startet beim Erscheinen einmal von selbst (wie `NotesListView.swift:82`).

**Übersicht** (`FinancePage.overview`, Titel „Finanzen“, Schloss in der Leiste bei aktiver Sperre: sperrt sofort; „+“ als Menü):

| Teil | Ab | Inhalt |
|---|---|---|
| Kopf | S2b | „Vermögen 21.850 €“ mit „Stände vom 10. Dez.“; ab 35 Tagen Alter der Hinweis „Die Stände sind über einen Monat alt.“ mit der Taste „Stände eintragen“ (Text und Zeichen, `.orangeText`). Ab S4 steht darüber „Frei bis Monatsende 1.999 €“ mit „nach fälligen Posten (340,89 €) und Puffer (8.500 €)“ und der Zeile „Noch erwartet: Gehalt 2.450,00 € am 30. Dez.“, darunter „In 12 Monaten etwa 14.000 € ≈ geschätzt“ mit der kleinen Linie. |
| Konten | S2b | Abschnitt „Konten“ mit „Stände eintragen“ (`finance.balances`); je Konto Name, Zusatz („nicht liquide · Stand vom 1. Dez.“), Betrag (Schulden mit Minus und dem Wort „Schulden“ für VoiceOver); Tippen öffnet den Verlauf; „Konto hinzufügen“. Leerer Zustand: „Noch keine Konten“ mit der Taste. |
| Einstiege | S3, S4 | Zeilen „Wiederkehrend“ („10 Posten · 1.024 € Fixkosten je Monat“), „Prognose“ („Puffer hält in allen 12 Monaten“ oder „Puffer unterschritten ab März“), „Sparziele“ („Urlaub: 171,43 € je Monat nötig“), „Rechner“ („5 Rechner · 2 gespeicherte Rechnungen“). Eine Zeile erscheint mit dem Strang, der ihre Seite baut. |

**Konto anlegen und ändern** (`FinanceAccountSheet`): Name, Art (sechs Arten als Menü), „Zählt als liquide“, Notiz, erster Stand (optional). **Verlauf** (`FinancePage.account`): Stände neueste zuerst, Wischen löscht mit Rückgängig-Kapsel, „Archivieren“, „Konto löschen“ mit Rückfrage. Es gibt kein Feld für IBAN oder Bank.

**Blatt „Stände eintragen“** (`FinanceBalancesSheet`, Kennungen `financeBalances.field.<Name>`, `financeBalances.save`): Datum (bis heute), je Konto ein `MoneyField` mit „zuletzt 2.340,18 € am 10. Dez.“ und dem Platzhalter „unverändert“; Fußtext „Leere Felder bleiben beim letzten Stand. Schulden werden als negativer Betrag geführt.“ „Sichern“ ist gesperrt, solange ein Feld nicht lesbar ist; das Feld nennt den Grund.

**`MoneyField`:** Textfeld mit Dezimaltastatur und „€“, liest über `MoneyEntry.cents`, zeigt bei unlesbarer Eingabe „Kein gültiger Betrag“ unter dem Feld (Text, nicht nur Rot), formatiert beim Verlassen. Negative Beträge nur, wo erlaubt (Stände); die Dezimaltastatur hat kein Minus, deshalb eine Taste „±“ in der Leiste über der Tastatur. `PercentField` entsprechend mit „%“.

**Rechner (S3):** Seite „Rechner“ (`FinancePage.calculators`): fünf Zeilen (Sparplan, Sparziel, Darlehen, Investition, Kaufkraft) und der Abschnitt „Gespeichert“ (Titel, Art, Datum; Wischen löscht). Jede Rechnerseite: Abschnitt „Annahmen“ (Felder), Abschnitt „Ergebnis“ (rechnet bei jeder gültigen Eingabe neu; bei ungültiger Eingabe steht der Grund statt eines Ergebnisses, etwa „Die Laufzeit liegt zwischen 1 und 600 Monaten.“), aufklappbar „So wird gerechnet“ (`FinanceFormulaSection`: Formel in lesbarer Schreibweise mit den eingesetzten Werten und den Grenzen aus Entwurf 8.5–8.10), der Satz „keine Beratung“, „Sichern“ (fragt nach einem Titel). Besonderheiten:

| Rechner | Felder | Ergebnis |
|---|---|---|
| Sparplan | Startkapital, Monatsrate, Laufzeit in Jahren, Rendite, Rate am Monatsende oder Monatsanfang, Erhöhung der Rate, laufende Kosten, Inflation; Schalter „Steuer beim Verkauf am Ende abziehen“ (aus) | Endwert, Einzahlungen, Ertrag, Kaufkraft von heute, reale Rendite; mit Steuer zusätzlich „Steuer (vereinfacht)“ und „Endwert nach Steuer“ mit dem Text aus Entwurf 8.10 und den verwendeten Werten samt Stand |
| Sparziel | Zielbetrag, Startkapital, Rendite, Kosten; Umschalter „Rate gesucht“ (Monate gegeben) oder „Dauer gesucht“ (Rate gegeben) | nötige Monatsrate oder Dauer in Jahren und Monaten; „Ziel ohne weitere Raten erreicht“ |
| Darlehen | Darlehensbetrag, Sollzins, Umschalter Laufzeit oder anfängliche Tilgung, Zinsbindung (optional), Sondertilgung je Jahr mit Monat (optional) | Monatsrate, Restschuld nach der Zinsbindung, Zinsen bis dahin, getilgt bis dahin, „Schuldenfrei bei gleichem Zins nach 28 J. 8 Mon.“ oder „Die Rate deckt die Zinsen nicht; das Darlehen wird nie getilgt.“; „Tilgungsplan“ (erste zwölf Monate, „alle Monate“ öffnet `LoanScheduleView` als Liste mit Jahressummen) |
| Investition | einfache Eingabe (Anschaffung, Jahresüberschuss, Dauer, Restwert) oder „Je Jahr eintragen“ (`CashFlowSeriesEditor`, bis 40 Jahre), Kalkulationszins | Kapitalwert mit dem Satz „besser/schlechter als die Alternative mit 4 %“, interner Zinsfuß oder „nicht eindeutig (mehrere Vorzeichenwechsel)“, Amortisation statisch und dynamisch oder „amortisiert sich in der Laufzeit nicht“ |
| Kaufkraft | Betrag, Inflation, Jahre | Kaufkraft in n Jahren, nötiger Betrag für die Kaufkraft von heute |

**Wiederkehrende Posten (S4):** Seite „Wiederkehrend“ mit den Gruppen „Einnahmen“, „Fixkosten“, „Sparen“, je mit der Summe je Monat (längere Rhythmen anteilig, pausierte nicht); Zeile: Titel, „monatlich am 1. · +2 % je Jahr“ / „alle 3 Monate · nächste: 15. Feb.“ / „kündbar bis 31. Jan.“ / „pausiert“, Betrag. Blatt (`FinanceRecurringSheet`): Titel, Art, Betrag, Rhythmus (monatlich, alle 3, 6, 12 Monate, „anderer“ 1–24), „Fällig am“ (Ankertag), „Endet am“ (optional), „Kündbar bis“ (optional), „Anpassung je Jahr“ (optional, Prozent), Kategorie (sieben feste), bei „Sparen“ „Für Sparziel“ (Menü), „Pausieren“, Notiz. Fußtext der Seite: „Die Summe je Monat zählt Posten mit längerem Rhythmus anteilig. Die Prognose rechnet sie im Monat der Fälligkeit.“

**Prognose (S4):** Seite „Prognose“: Diagramm (`FinanceForecastChart`: Linie „gerechnet aus Posten“, Fläche „Spanne der Schätzung (±15 %)“, Marken der Einmalposten, waagrechte Linie „Puffer“; y-Achse in Tausend ohne Nachkommastellen), Legende mit denselben drei Wörtern, Zustand als Text („Puffer hält in allen 12 Monaten.“ oder „Im März 2027 kann der Puffer unterschritten werden (≈ geschätzt).“), Abschnitt „Geplante Einmalposten“ (Titel, Monat, Betrag, Schalter „mitrechnen“; „+“ öffnet `FinancePlannedSheet`), Abschnitt „Annahmen“ (variable Ausgaben, Spanne, Puffer; darunter, falls vorhanden, „≈ Aus deinen Ständen: etwa 629 € je Monat“ mit „Übernehmen“), Umschalter „Als Tabelle zeigen“ (`FinanceForecastTable`: je Monat Einnahmen, Ausgaben, Sparen, Einmalposten, variable Ausgaben, Mitte, von–bis). Fußtext: „Die Linie folgt aus deinen Posten. Die Spanne ist eine Schätzung und kein statistisches Maß; sie wächst mit jedem Monat, weil sich eine falsche Schätzung aufsummiert.“ Für VoiceOver ist das Diagramm ein Element mit Zusammenfassung (Start, Ende, tiefster Monat, Warnmonat); die Tabelle ist die vollständige Alternative.

**Sparziele (S4):** Seite „Sparziele“: je Ziel Titel, „1.200 € bis 31. Juli 2027“, Balken mit Prozent als Text, „171,43 € je Monat nötig“, Stand „Im Plan“ (Haken) oder „Lücke von 21,43 € je Monat“ (Dreieck), „Fällig“ oder „Erreicht“. Blatt: Titel, Zielbetrag, Zieltag, „Bisher gespart“ (Betrag) oder „Stand eines Kontos zählt“ (Menü).

**Aufgaben (S5):** Am Posten mit „kündbar bis“: Taste „Als Aufgabe anlegen“ (`financeRecurring.cancelTask`), danach „Aufgabe „Fitnessstudio kündigen“ angelegt.“ In der Übersicht beim Hinweis auf alte Stände und in den Einstellungen: „Monatlich an die Stände erinnern“ legt „Kontostände eintragen“ an. Fußtext an beiden Stellen: „Die Aufgabe trägt den Namen, nie einen Betrag. Ist die KI-Planung an, wird sie wie jede Aufgabe mitgeplant.“ Abhaken von „Kontostände eintragen“ öffnet, sobald kein anderes Blatt offen ist, den Tab „Aufgaben“ mit `[.finance(.overview)]` und nach bestandener Prüfung das Blatt „Stände eintragen“.

## Barrierefreiheit

- Jeder Betrag hat für VoiceOver seine Bezeichnung im selben Element („Girokonto, 2.340,18 Euro, Stand vom 10. Dezember“); Schulden werden als „minus“ und „Schulden“ gelesen, nicht nur als Vorzeichen.
- Große Schrift (`dynamicTypeSize.isAccessibilitySize`): Der Betrag bricht unter die Bezeichnung um, Zahlen werden nie abgeschnitten und nie verkleinert (`minimumScaleFactor` ist für Beträge verboten); Tasten stehen untereinander; der Tilgungsplan zeigt je Monat einen Block statt Spalten.
- Diagramm: ein Element mit Label und Wert (Muster `ProjectProgressChart.swift:39–42`); die Tabelle ist immer erreichbar. Linien und Flächen unterscheiden sich in Form (Linie, Fläche, Punkt), nicht nur in Farbe.
- Trefferflächen mindestens 44 pt (`Common/MinimumTapTarget.swift`), auch die Taste „±“ und die Schalter „mitrechnen“.
- Jeder neue Bildschirm läuft durch den Audit in Standardgröße (alle Prüfungen) und in AX5/dunkel (`.textClipped`, `.contrast`), je Bildschirm eine eigene Testmethode mit frischem Start. Ein Eintrag in `AuditAllowlist.swift` nur für einen Befund, der nach einer Messung mit `--repeat 4 --collect-all` nachweislich nicht behebbar ist. Vor dem Audit eines gerollten Teils nur dann `scrollPageClearOfBarEdges` nutzen, wenn ein Lauf einen Befund an einer Leistenkante gezeigt hat. Eine Kennung auf einem `Section` überschreibt die Kennungen seiner Zeilen: Kennungen an die Zeilen.

## Demo-Daten für UI-Tests

Neu in `App/UITestMode.swift`: `financeArgument = "-TagwerkUITestFinance"`, `isFinanceRequested`. `App/DemoData.swift` bekommt `seedFinance(_:)` (nur mit dem Argument): `financeEnabled = true`, `financeIntroShown = true`, `financeEncryptionPromptShown = true`, `financeLockEnabled = UITestMode.lockAuthentication != nil`, variable Ausgaben 650 €, Spanne 15 %, Puffer 8.500 €. Alle Tage relativ zu `UITestMode.now()`.

| Art | Daten | Erwartung (unabhängig vom Tag) |
|---|---|---|
| Konten | Girokonto 2.340,18 € und Tagesgeld 8.500,00 € (liquide, Stand vor 2 Tagen); Depot 14.210,00 € (nicht liquide, Stand vor 11 Tagen); Studienkredit −3.200,00 € (Schulden, Stand vor 2 Tagen) | Vermögen 21.850,18 €; liquide 10.840,18 €; „Stände vom“ nennt den Tag vor 11 Tagen |
| Einnahmen | Gehalt 2.450,00 € monatlich am 30. | 2.450,00 € je Monat |
| Fixkosten | Miete 780,00 € am 1., +2 % je Jahr; Strom 62,00 € am 5.; Deutschlandticket 63,00 € am 1.; Fitnessstudio 29,90 € am 20., kündbar bis Ende des übernächsten Monats; Rundfunkbeitrag 55,08 € alle 3 Monate; Internet 39,99 € am 3.; Handy 19,99 € am 10.; Streaming 10,99 € am 28. | 1.024,23 € je Monat (Rundfunkbeitrag anteilig 18,36 €) |
| Sparen | ETF-Sparplan 300,00 € am 15., dem Ziel „Urlaub“ nicht zugeordnet; „Urlaubskasse“ 150,00 € am 15., dem Ziel „Urlaub“ zugeordnet | 450,00 € je Monat |
| Einmalposten | Laptop −1.400,00 € in 3 Monaten (mitrechnen an); Urlaub −1.200,00 € in 7 Monaten (an) | zwei Marken im Diagramm |
| Sparziel | Urlaub 1.200,00 € in 7 Monaten (gleicher Tag des Monats), bisher 0 € | 171,43 € je Monat nötig; Lücke 21,43 € |
| Rechnungen | „ETF 200 €“ (Sparplan: 0 €, 200 €, 20 Jahre, 6 %, Monatsende, Inflation 2 %); „Wohnung“ (Darlehen: 300.000 €, 3,6 %, Tilgung 2 %, Zinsbindung 120 Monate) | 90.687,73 €; 1.400,00 € und 227.907,12 € |

Die Demo-Daten jedes Strangs kommen mit dem Strang, der sie anzeigt (S2b: Konten; S3: Rechnungen; S4: Posten, Einmalposten, Sparziel). Gemeinsame Basis der UI-Tests (`TagwerkUITests/FinanceUITests.swift`): `class FinanceUITestCase: UITestCase` mit `extraLaunchArguments = ["-TagwerkUITestFinance"] + auditLaunchArguments`, `openFinance()` (Tab „Aufgaben“ › `tasks.finance`), `amountLabel(startingWith:)` (prüft mit `BEGINSWITH`).

## Tests und CI

Getestet wird der gepushte Commit. `--where auto` ist Standard; `--repeat` nur zum Messen.

| Kürzel | Befehl | Wann |
|---|---|---|
| `FAST` | `scripts/ci-remote-test.py BackupUITests --fast yes` | S1 und S2a nach jedem Task: Paket- und App-Unit-Tests, Katalogprüfung, dazu `BackupUITests` (125 s) als kurze UI-Auswahl. |
| `S2A-BESTAND` | `scripts/ci-remote-test.py BackupUITests NoteLockUITests SettingsNavigationUITests` | S2a am Ende (Besitzerprüfung umgezogen, Sicherung erweitert). |
| `S2B-NEU` | `scripts/ci-remote-test.py FinanceUITests FinanceAccountsUITests --fast yes` | S2b nach jedem Task mit Oberfläche. |
| `S2B-BESTAND` | `scripts/ci-remote-test.py TaskFlowUITests SettingsNavigationUITests AccessibilityAuditUITests AccessibilityAuditLargeTextUITests NoteLockUITests BackupUITests` | S2b nach Task 2b.1 (neue Zeile in den Einstellungen, neuer Text der Berechtigung) und am Ende. |
| `S3-NEU` | `scripts/ci-remote-test.py FinanceCalculatorUITests --fast yes` | S3 nach jedem Task. |
| `S4-NEU` | `scripts/ci-remote-test.py FinanceForecastUITests --fast yes` | S4 nach jedem Task. |
| `S5-NEU` | `scripts/ci-remote-test.py FinanceTasksUITests --fast yes` | S5 nach jedem Task. |
| `FIN-BESTAND` | `scripts/ci-remote-test.py FinanceUITests FinanceAccountsUITests` (ab S4 dazu `FinanceCalculatorUITests` oder `FinanceForecastUITests`, je nachdem, was schon gemergt ist; in S5 dazu `TaskFlowUITests UndoCapsuleUITests`) | S3, S4, S5 am Ende. |
| `AX5` | `scripts/ci-remote-test.py <Klasse>LargeTextUITests` | Je Strang im letzten Task; die Klassen stehen in `nightly-only.txt`. |
| `MESSEN` | `scripts/ci-remote-test.py <Klasse> --repeat 4 --collect-all` | Vor jedem Eintrag in `AuditAllowlist.swift` und bei einem Wackeltest. |

Exit-Codes: 0 grün, 1 rot, 3 abgelehnt (Branch nicht gepusht), 4 Wartezeit abgelaufen (`--attach RUN_ID`). Pull Requests testet die CI vollständig; ein eigener voller Lauf davor ist nicht nötig.

**Gewichte und Budget:** Schätzwerte für `ui-test-durations.txt` beim Anlegen: `FinanceUITests` 200, `FinanceAccountsUITests` 300, `FinanceLargeTextUITests` 250, `FinanceCalculatorUITests` 450, `FinanceCalculatorLargeTextUITests` 300, `FinanceForecastUITests` 400, `FinanceForecastLargeTextUITests` 250, `FinanceTasksUITests` 150. Nach dem letzten Task jedes Strangs aus dem Lauf nachtragen. Wächst der schwerste Shard (`scripts/ui-test-shards.py plan 4 --set pr` und `--set full`) über das Budget, werden die Budgets nach der Formel im Kopf von `.github/workflows/tests.yml` neu gerechnet (`RUN_BUDGET_SECONDS` in `scripts/ci-dispatch-plan.py:50` und die Zahlen in `scripts/tests/test_ci_dispatch_plan.py` folgen).

## Stränge

Jeder Strang ist ein eigener Branch von `main` und ein eigener Pull Request gegen `main`. Voraussetzung: Der Dokumenten-Branch `feat/financial-planning-module` (Entwurf, Mockups, dieser Plan) ist vorher gemergt.

| Strang | Branch | Hängt ab von | Parallel erlaubt mit |
|---|---|---|---|
| S1 Rechenkern | `feat/finance-core` | – | S2a, jedem Strang der Freunde |
| S2a Daten, Sperre, Sicherung | `feat/finance-data` | – | S1; nicht mit einem Strang, der `BackupDTOs.swift` oder `AppSettings.swift` ändert |
| S2b Gerüst und Konten | `feat/finance-accounts` | S1 und S2a gemergt; Freunde S2 gemergt (gemeinsame Dateien am Kopf von „Aufgaben“) | niemandem aus dieser Runde |
| S3 Rechner | `feat/finance-calculators` | S2b gemergt | S4 |
| S4 Posten und Prognose | `feat/finance-forecast` | S2b gemergt | S3 |
| S5 Aufgaben | `feat/finance-tasks` | S4 gemergt | S3 |

Nie mehr als zwei Umsetzungsagenten zugleich, über beide Runden gezählt. S2a legt alle Modelle, Einstellungsfelder und die Sicherung an; S2b bis S5 ändern deshalb weder Schema noch Sicherung. Gemeinsam berührte Dateien von S3 und S4: `Localizable.xcstrings`, `scripts/translations/en.json` (Merge-Treiber), `FinanceOverviewPage.swift` (je eine Zeile), `FinancePage.swift`, `FinanceSettingsView.swift`, `DemoData.swift`, `ui-test-durations.txt`, `nightly-only.txt`. Wer als Zweiter merged, holt `main` vorher in seinen Branch.

Vor dem Pull Request jedes Strangs: `TODO.md` gegen die Änderungen prüfen, `t3gh ctx` und bei verknüpftem Projekt `t3gh sync --json`; nur mit aktuellem `TODO.md` synchronisieren.

---

### S1 Rechenkern (`feat/finance-core`)

**Dateien.** Neu: `app/Packages/TagwerkFinance/Package.swift`, `Sources/TagwerkFinance/` (`Money.swift`, `MoneyEntry.swift`, `FinanceDay.swift`, `FinanceRecurrence.swift`, `CashflowForecast.swift`, `VariableSpendingEstimate.swift`, `SavingsGoal.swift`, `SavingsPlan.swift`, `Loan.swift`, `InvestmentAppraisal.swift`, `PurchasingPower.swift`, `CapitalGainsTax.swift`), `Tests/TagwerkFinanceTests/` (je Quelldatei eine Testdatei). Geändert: `app/project.yml` (`:19–31` Package, `:39–45` Bindung nur an `Tagwerk`), `app/test-all.sh` (`:120–126` `TagwerkFinance macos`). Prüfen, ob `scripts/tests/` die Paketliste aufzählt (`test-all-build-only.zsh`, `test_ci_changes.py`), und dort ergänzen.

#### Task 1.1: Package, `Money`, `MoneyEntry`, `FinanceDay`

- [ ] `Package.swift`, Einträge in `project.yml` und `test-all.sh`; Tests schreiben, rot sehen.
- [ ] Typen nach „Rechenkern“ umsetzen.
- [ ] `FAST`; im Lauf prüfen, dass `TagwerkFinance` in der Paket-Stufe auf macOS lief. Commit `feat: add the TagwerkFinance package with money and day types`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `rounding_halfAwayFromZero` | 0,005; 0,004; 2,675; −0,005; −2,675 | 0,01; 0,00; 2,68; −0,01; −2,68 |
| `roundedUp_nextCent` | 333,3333…; 171,428571…; 100,00 | 333,34; 171,43; 100,00 |
| `money_centsRoundTrip` | 2.340,18; −3.200,00; 100.000.000,00 | 234018; −320000; 10000000000 Cent und zurück |
| `entry_germanComma` | „2.340,18“, „2340,18“, „0,5“, „12“ (de) | 234018; 234018; 50; 1200 |
| `entry_germanSinglePoint` (A11) | „1.000“, „1.5“, „1.50“, „12.345,67“ (de) | 100000; 150; 150; 1234567 |
| `entry_english` | „1,234.56“, „1234.56“ (en) | 123456; 123456 |
| `entry_sign` | „−3200“, „-3200“ mit und ohne `allowsNegative` | −320000; `nil` ohne Erlaubnis |
| `entry_rejects` | „“, „abc“, „1,234“ (de, drei Nachkommastellen), „1,2,3“, „12 €“ → nur mit Zeichen „€“ und Leerzeichen wird gelesen | `nil`, `nil`, `nil`, `nil`, 1200 |
| `percent_reads` | „6“, „3,6“, „26,375“, „−2“ (de) | 0,06; 0,036; 0,26375; −0,02 |
| `day_keyRoundTrip_andInvalid` | „2026-12-12“, „2027-02-30“, „x“ | Tag; `nil`; `nil` |
| `month_arithmetic` | Dez 2026 + 1; Jan 2027 − 2; Monate von Nov 2026 bis Feb 2027; Tage im Feb 2027, Feb 2028 | Jan 2027; Nov 2026; 3; 28; 29 |
| `fullMonths_andYears` | 12.12.2026 → 31.07.2027; → 01.07.2027; 01.12.2026 → 01.12.2027; → 30.11.2027 | 7; 6; 1 Jahr; 0 Jahre |

#### Task 1.2: Fälligkeiten (`FinanceRecurrence`)

- [ ] Tests, rot sehen, umsetzen (Entwurf 8.2).
- [ ] `FAST`; Commit `feat: compute due dates of recurring finance items`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `monthly_dueEveryMonth` | Anker 30.12.2026, k = 1 | Jan 2027: 30.; Feb 2027: 28.; Feb 2028: 29. |
| `anchor31_fallsBackToLastDay` | Anker 31.01.2027, k = 1 | Feb 2027: 28.; März: 31.; April: 30. |
| `quarterly_alsoBeforeTheAnchor` | Anker 15.02.2027, k = 3 | fällig Nov 2026, Feb, Mai, Aug 2027; nicht Dez 2026, Jan 2027 |
| `halfYearly_andYearly` | k = 6, k = 12 | nur in den passenden Monaten |
| `end_insideTheMonth` | Anker am 15., Ende 20.06.2027 und Ende 10.06.2027 | Juni fällig; Juni nicht fällig; Juli nie |
| `adjustment_perFullYear` | 780,00 €, Anker 01.12.2026, +2 % | Nov 2027: 780,00; Dez 2027: 795,60; Dez 2028: 811,51 |
| `adjustment_neverNegativeYears` | Fälligkeit vor dem Anker | Betrag des Ankers |
| `paused_hasNoOccurrences` | `isPaused` | leer |
| `occurrences_afterExclusive_throughInclusive` | nach 12.12., bis 31.12.2026; Posten am 12., 15., 31. | 15. und 31. |
| `next_findsTheFollowingOccurrence` | Anker 15.02.2027, k = 3, nach 12.12.2026 | 15.02.2027 |
| `monthlyEquivalent_proRata` | 55,08 € alle 3 Monate | 18,36 |
| `interval_isClamped` | k = 0, k = 30 | gerechnet mit 1 und 24 |

#### Task 1.3: Prognose, „Frei bis Monatsende“, Vorschlag (`CashflowForecast`, `VariableSpendingEstimate`)

Fester Fall für die Tests: heute 12.12.2026; liquide 10.840,18 €; Gehalt 2.450,00 € am 30.; Miete 780,00 € am 1. (Anker 01.12.2026, +2 %); Fitnessstudio 29,90 € am 20.; Streaming 10,99 € am 28.; ETF-Sparplan 300,00 € am 15. (Sparen); V = 620,00 €; Spanne 15 %; Puffer 8.500,00 €.

- [ ] Tests, rot sehen, umsetzen (Entwurf 8.3, A1).
- [ ] `FAST`; Commit `feat: forecast the liquid balance over twelve months`.

| Test | Erwartung |
|---|---|
| `firstMonth_isTheRestOfTheMonth` | Dez 2026: Einnahmen 2.450,00; Ausgaben 40,89; Sparen 300,00; variabel 380,00 (620 · 19 ÷ 31); Mitte 12.569,29; unten 12.512,29; oben 12.626,29 |
| `secondMonth_isAFullMonth` | Jan 2027: Ausgaben 820,89; variabel 620,00; Mitte 13.278,40; unten 13.128,40; oben 13.428,40 |
| `twelveMonths_inOrder` | 12 Einträge, Dez 2026 bis Nov 2027 |
| `band_growsWithDeductedSpending` | oben − unten wächst von Monat zu Monat; bei V = 0 ist unten = Mitte = oben |
| `warningMonth_none` | Puffer 8.500,00 → `nil` |
| `warningMonth_first` | Puffer 13.000,00 → Dez 2026 |
| `plannedItem_countsInItsMonth_andCanBeSwitchedOff` | Ausgabe 1.400,00 im März 2027: Mitte März um 1.400,00 tiefer als ohne; mit `isIncluded == false` unverändert; die Kennung steht in `plannedItemIDs` |
| `empty_isAFlatLine` | keine Posten, V = 0 → 12 Monate mit dem Startwert |
| `onlyPlannedItems` | nur ein Einmalposten → Stufe in seinem Monat |
| `free_matchesTheMockup` | frei 1.999,29 (10.840,18 − 340,89 − 8.500,00); fällig 340,89; erwartet: Gehalt 2.450,00 am 30.12. |
| `free_ignoresIncome_andCountsIncludedPlannedExpenses` | Einmalausgabe 200,00 am 20.12. → 1.799,29; ausgeschaltet → 1.999,29; Einmaleinnahme zählt nicht |
| `free_itemDueTodayIsBooked` | Posten am 12.12. zählt nicht (A1) |
| `free_canBeNegative` | Puffer 12.000,00 → −1.500,71 |
| `estimate_fromTwoBalanceDays` | 12.11.2026: 10.000,00; 12.12.2026: 10.700,00; Posten wie oben → 629 € je Monat |
| `estimate_needsThreeWeeks_andIsNeverNegative` | 20 Tage Abstand → `nil`; Stand gestiegen über die Posten hinaus → 0 |

#### Task 1.4: Sparziel und Rechner „Sparplan“, „Sparziel“ (`SavingsGoal`, `SavingsPlan`)

- [ ] Tests mit den Referenzwerten aus Entwurf 8.4–8.6, rot sehen, umsetzen.
- [ ] `FAST`; Commit `feat: add the savings plan and savings goal calculations`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `lumpSum` | K₀ = 10.000, R = 0, r = 5 %, n = 10 | 16.288,95 |
| `monthlyRate_endOfMonth` | K₀ = 0, R = 200, r = 6 %, n = 20 | 90.687,73; Einzahlungen 48.000,00; Ertrag 42.687,73 |
| `monthlyRate_startOfMonth` | derselbe Fall, Monatsanfang | 91.129,15 |
| `yearlyIncrease` | derselbe Fall (Monatsende), g = 2 % | 106.081,37; Einzahlungen 58.313,69 |
| `inflation` | derselbe Fall ohne Dynamik, π = 2 % | Kaufkraft 61.030,24; reale Rendite 3,9216 % |
| `zeroReturn` | K₀ = 1.000, R = 100, r = 0, n = 2 | 3.400,00 |
| `costsReduceTheReturn` | r = 6 %, k = 0,5 % | Rendite nach Kosten 5,47 % |
| `negativeReturn_isAllowed` | r = −2 % | Endwert < Einzahlungen, kein Fehler |
| `limits` | n = 0, n = 51, r = 31 %, K₀ = 100.000.001 | je der passende `FinanceInputError` |
| Eigenschaften | – | Endwert steigt streng mit r; Monatsanfang ≥ Monatsende bei r ≥ 0; `yearly.last.value == futureValue`; Einzahlungen = K₀ + Summe der Raten |
| `requiredRate` | Z = 15.000, K₀ = 3.000, 36 Monate, r = 2 % und r = 0 | 318,84; 333,33 |
| `requiredRate_reachedWithoutRates` | K₀ · qᴺ ≥ Z | `.reachedWithoutRates` |
| `requiredMonths` | derselbe Fall, R = 320,00, r = 2 % | 36 |
| `requiredMonths_never` | R = 0, K₀ = 0 | `nil` |
| `goal_requiredPerMonth_roundsUp` | Z = 15.000, G = 3.000, n = 36 | 333,34 |
| `goal_mockup` | Z = 1.200, G = 0, heute 12.12.2026, Zieltag 31.07.2027 | 7 Monate; 171,43 |
| `goal_onTrack_andGap` | zugeordnet 171,43 und 150,00 | im Plan; Lücke 21,43 |
| `goal_due_andReached` | Zieltag heute; G ≥ Z | `isDue`; `isReached`, Rate 0 |

#### Task 1.5: Rechner „Darlehen“ (`Loan`)

- [ ] Tests mit den Referenzwerten aus Entwurf 8.7, rot sehen, umsetzen.
- [ ] `FAST`; Commit `feat: add the loan calculation with its repayment schedule`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `annuity_fiveYears` | S = 20.000, p = 5 %, N = 60 | A = 377,42; Monat 1: Zins 83,33, Tilgung 294,09, Rest 19.705,91; letzte Rate 377,74; Zinsen gesamt 2.645,52; 60 Zeilen |
| `initialRepayment_tenYears` | S = 300.000, p = 3,6 %, t₀ = 2 %, Zinsbindung 120 | A = 1.400,00; Monat 1: Zins 900,00, Tilgung 500,00, Rest 299.500,00; Monat 2: Zins 898,50, Tilgung 501,50; Rest nach 120 Monaten 227.907,12; Zinsen bis dahin 95.907,12; getilgt 72.092,88; volle Tilgung nach 344 Monaten |
| `closedForm_isTheCrossCheck` | derselbe Fall | 227.907,14 (Abweichung zum Plan höchstens 0,05 €) |
| `zeroInterest` | S = 12.000, p = 0, N = 24 | A = 500,00; Zinsen 0,00 |
| `oneMonth` | S = 1.000, p = 6 %, N = 1 | Rate 1.005,00; eine Zeile |
| `paymentDoesNotCoverInterest` | S = 100.000, p = 6 %, t₀ = 0 % | `neverPaidOff`, `monthsToPayOff == nil` |
| `extraRepayment_shortensTheTerm` | Fall 2 mit 5.000 € je Jahr im Monat 12 | Rest nach 120 Monaten < 227.907,12; Tilgung nach weniger als 344 Monaten; Summe aller Tilgungen und Sondertilgungen = 300.000,00 |
| Eigenschaften (für je zehn feste Fälle aus S, p, N) | – | Summe aller Tilgungen = S auf den Cent; Rest fällt monoton und endet bei 0,00; keine Zeile hat eine negative Tilgung oder Rate; `totalInterest` = Summe der Zinsen; letzte Rate ≤ A + 1,00 € |
| `limits` | S = 0; N = 601; p = 31 % | `FinanceInputError` |

#### Task 1.6: Rechner „Investition“ und „Kaufkraft“ (`InvestmentAppraisal`, `PurchasingPower`)

- [ ] Tests mit den Referenzwerten aus Entwurf 8.8 und 8.9, rot sehen, umsetzen.
- [ ] `FAST`; Commit `feat: add net present value, internal rate of return and payback`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `reference` | −10.000, +3.000 × 4; i = 4 % | Kapitalwert 889,69; interner Zinsfuß 7,7138 %; Amortisation statisch 3,33 Jahre, dynamisch 3,65 Jahre |
| `irr_makesNetPresentValueZero` | Reihe oben und zwei weitere | Betrag des Kapitalwerts beim Zinsfuß < 0,01 € |
| `irr_needsExactlyOneSignChange` | −1.000, +3.000, −2.500; nur positive Zahlungen | `internalRate == nil`, Kapitalwert vorhanden |
| `payback_notWithinTheSeries` | −10.000, +1.000 × 4 | beide `nil` |
| `series_fromSimpleInput` | Anschaffung 10.000, Überschuss 3.000, 4 Jahre, Restwert 500 | −10.000, 3.000, 3.000, 3.000, 3.500 |
| `zeroDiscountRate` | i = 0 | Kapitalwert = Summe der Reihe; dynamische = statische Amortisation |
| `emptyOrSingleElementSeries` | – | `FinanceInputError.emptySeries` |
| `purchasingPower` | 1.000 €, π = 2 %, 20 Jahre | 672,97; nötig 1.485,95 |
| `purchasingPower_zeroAndDeflation` | π = 0; π = −1 % | unverändert; Kaufkraft steigt |

#### Task 1.7: Steuer, vereinfacht (`CapitalGainsTax`), mit Prüfung am Gesetz

- [ ] **Prüfpflicht (Zusatz 2), vor dem Code:** Am Wortlaut auf gesetze-im-internet.de nachlesen und im Pull Request mit Fundstelle und Abrufdatum festhalten: § 32d Abs. 1 EStG (Satz 25 %), § 20 Abs. 9 EStG (Sparer-Pauschbetrag 1.000 € und 2.000 €), § 20 InvStG (Teilfreistellung: Stufen für Aktienfonds und Mischfonds bei Privatanlegern), SolZG (Zuschlag 5,5 % auf die Kapitalertragsteuer; prüfen, dass die Freigrenze dort nicht greift). Weicht ein Wert von Entwurf 8.10 ab: Startwerte, Referenzwert und Entwurf berichtigen und die Hauptsitzung informieren, bevor weitergebaut wird. Nicht erreichbar oder unklar: Strang an dieser Stelle anhalten und melden; keine Werte aus dem Gedächtnis.
- [ ] Tests, rot sehen, umsetzen; `germany2026` mit den geprüften Werten.
- [ ] `FAST`; Commit `feat: add the simplified capital gains tax deduction`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `reference` | G = 20.000, TF = 30 %, F = 1.000, s = 26,375 % | 3.428,75 |
| `gainBelowAllowance_isTaxFree` | G = 1.000, TF = 30 % | 0,00 |
| `loss_isTaxFree` | G = −500 | 0,00 |
| `noExemption` | G = 2.000, TF = 0, F = 1.000 | 263,75 |
| `defaults_areGermany2026` | – | 0,26375; 1.000; 0,30; Stufen 0, 0,15, 0,30 |

**Abnahme S1:** `FAST` grün, `TagwerkFinance` lief auf macOS; jeder Referenzwert aus Entwurf Abschnitt 8 steht als Test da; die Eigenschaftstests laufen; die Steuerwerte sind am Gesetz geprüft und die Fundstellen stehen im Pull Request; die App zeigt nichts Neues; Widget, Share und Watch binden das Package nicht (`grep -n TagwerkFinance app/project.yml app/project-watch.yml` zeigt nur das Ziel `Tagwerk`).

---

### S2a Daten, Sperre, Sicherung (`feat/finance-data`)

**Dateien.** Neu: `Tagwerk/Finance/FinanceRecords.swift`, `Finance/FinanceStore.swift`, `Finance/FinanceLock.swift`, `Tagwerk/Common/DeviceOwnerAuthentication.swift`, `TagwerkTests/FinanceStoreTests.swift`, `FinanceLockTests.swift`, `FinanceBackupTests.swift`, `FinanceBoundaryTests.swift`. Geändert: `Tagwerk/Notes/NoteLock.swift` (Protokoll und Prüfer ziehen aus, sonst unverändert), `Persistence/ModelContainerFactory.swift`, `Persistence/AppSettings.swift`, `App/AppEnvironment.swift` (Store und Sperre anlegen), `App/TagwerkApp.swift` (`:107`, `:131`), `Backup/BackupDTOs.swift`, `Backup/BackupService.swift`, `Backup/BackupCoverageView.swift`, `Backup/RestoreComparisonSheet.swift`, `TagwerkTests/BackupTests.swift`, `ReloadAfterRestoreTests.swift`, Kataloge, `en.json`. Dieser Strang bindet `TagwerkFinance` nicht und hängt deshalb nicht an S1.

#### Task 2a.1: Modelle, Schema, Einstellungen

- [ ] Tests in `FinanceStoreTests` (Container im Speicher; Aufbau wie `FriendsStoreTests`), rot sehen.
- [ ] `FinanceRecords.swift`, Schema-Eintrag, vierzehn Felder in `AppSettings`.
- [ ] `FAST`; Commit `feat: add the finance models and settings`.

Tests: `schema_containsTheSixFinanceModels`; `everyModel_roundTripsAllFields` (jedes Modell schreiben, Kontext neu lesen, alle Felder gleich, auch `nil`-Werte und negative Cent); `settings_defaults` (Modul aus, Sperre an, Sicherung an, Spanne 15, Puffer 0, Steuer 26375 / 100000 / 30, beide Aufgaben-Schalter an); `storeOpenedWithTheOldSchema_reopensWithTheNewOne` (Datei im temporären Ordner mit dem Schema ohne die sechs Modelle anlegen, eine `LocalTask` schreiben, mit `ModelContainerFactory.schema` wieder öffnen: Aufgabe da, Finanzmodelle leer).

#### Task 2a.2: `FinanceStore`

- [ ] Tests, rot sehen, Speicher nach „Datenmodell“ umsetzen, in `AppEnvironment` anlegen.
- [ ] `FAST`; Commit `feat: store accounts, balances, items, goals and calculations`.

Tests: `addAccount_trimsAndRejectsEmptyNames`; `addAccount_setsLiquidByKind`; `setBalance_replacesTheSameDay`; `setBalance_inTheFuture_isRefused`; `recordBalances_writesEveryActiveAccount_emptyKeepsTheLastValue` (A2); `latestBalance_isTheNewestDay`; `deleteAccount_removesBalances_andDetachesGoals`; `archive_keepsHistory_andLeavesTheLists`; `recurring_amountIsPositive_intervalIsClamped`; `deleteGoal_detachesItems`; `calculation_storesParametersAndVersion`; `cancelTaskKey_roundTripsAndFindsTheItem`; `deleteAll_leavesNothing_andResetsAmounts_butKeepsSwitches`; `hasData`; `revision_increasesOnEveryChange`.

#### Task 2a.3: `FinanceLock`

- [ ] `DeviceOwnerAuthenticating`, `DeviceBiometry`, `SystemDeviceOwnerAuthenticator`, `FixedDeviceOwnerAuthenticator` unverändert nach `Common/DeviceOwnerAuthentication.swift` verschieben (eigener Commit `refactor: move the device owner check into its own file`; `NoteLockTests` und `NoteLockSearchTests` bleiben unverändert grün).
- [ ] Tests in `FinanceLockTests` (Prüfer mit festen Antworten; Muster `NoteLockTests`), rot sehen; `FinanceLock` umsetzen, in `AppEnvironment` mit demselben Prüfer anlegen, `TagwerkApp.swift` ruft `refresh()` und `appDidEnterBackground()` auch für die Finanzen.
- [ ] `FAST`; Commit `feat: add the lock session of the finance area`.

Tests: `concealed_whenEnabledAndPasscodeSet`; `notConcealed_withoutPasscode_orWithSwitchOff`; `unlock_opensUntilBackground`; `failedCheck_staysLocked`; `secondRequest_waitsForTheFirstPrompt`; `lockNow_duringAPrompt_staysLocked` (Generationenzähler); `enable_withoutPasscode_isRefused`; `disable_needsTheCheck`; `notesAndFinance_haveSeparateSessions` (Notizen entsperrt, Finanzen verdeckt, und umgekehrt).

#### Task 2a.4: Sicherung nur verschlüsselt

- [ ] Tests in `FinanceBackupTests` und `ReloadAfterRestoreTests`, rot sehen.
- [ ] Sechs `…Backup`-Typen, `FinanceSettingsBackup`, `includesFinance`, Sammeln und Wiederherstellen nach „Sicherung“, Zeilen in `BackupCoverageView` und `RestoreComparisonSheet`.
- [ ] `FAST`, `S2A-BESTAND`; Commit `feat: include finance data in encrypted backups only`.

Tests: `encryptedBackup_containsFinance_roundTrip` (alle Felder aller sechs Modelle und der Einstellungen); `plainBackup_containsNoFinance` (das JSON enthält keinen Titel, keinen Kontonamen, keinen Betrag der Testdaten, keinen Schlüssel `financeSettings` mit Wert; `includesFinance` ist nicht `true`); `plainBackup_settingsCarryNoFinanceField` (`AppSettingsBackup` als JSON enthält kein „finance“); `switchOff_leavesFinanceOut_evenEncrypted`; `moduleOff_withData_isStillBackedUp`; `safetyCopy_plain_containsNoFinance`, `safetyCopy_encrypted_containsFinance`; `automaticBackup_followsTheSameRule`; `restore_fileWithoutFinance_keepsTheDeviceData` (Klartextdatei und Datei von vor dem Modul: Schlüssel entfernt; Konten und Einstellungen des Geräts unverändert); `restore_fileWithFinance_replacesTheDeviceData`; `restore_reloadsFinance`; `comparison_namesFinanceCounts_withoutAmounts`; `comparison_warnsWhenTheSafetyCopyLacksFinance`; `coverage_listsFinanceByState`; die vorhandenen Vollständigkeitstests (`BackupTests.swift:283–311, 450–452`) bleiben grün.

#### Task 2a.5: Grenze des Moduls

- [ ] `FinanceBoundaryTests`: `aiSearchIntentsAndExtensions_neverMentionFinance` (Quelltexte unter `Tagwerk/AI/`, `Tagwerk/Search/`, `Tagwerk/Intents/`, `TagwerkWidget/`, `TagwerkShare/`, `TagwerkWatch/`, `TagwerkWatchWidget/` und `Packages/TagwerkCore/Sources/` enthalten die Zeichenfolge „Finance“ nicht; Muster `ConsentFollowUpTextTests.swift:21`); `financeFolder_doesNotLog` (kein `Logger(`, `os_log` oder `print(` unter `Tagwerk/Finance/`).
- [ ] `FAST`; Commit `test: guard the boundary of the finance module`; Pull Request.

**Abnahme S2a:** `FAST` und `S2A-BESTAND` grün; die App zeigt nichts Neues; eine unverschlüsselte Sicherung und eine unverschlüsselte Sicherheitskopie enthalten nachweislich keine Finanzdaten; eine Sicherung von vor S2a lässt sich wiederherstellen; die Sperre der Notizen verhält sich wie vorher.

---

### S2b Gerüst und Konten (`feat/finance-accounts`)

**Dateien.** Neu: in `Tagwerk/Finance/` `FinanceModel.swift`, `FinanceText.swift`, `FinancePage.swift`, `FinanceLockedView.swift`, `FinanceIntroSheet.swift`, `FinanceSettingsView.swift`, `FinanceOverviewPage.swift`, `FinanceAccountRow.swift`, `FinanceAccountSheet.swift`, `FinanceAccountPage.swift`, `FinanceBalancesSheet.swift`, `MoneyField.swift`, `PercentField.swift`; `TagwerkTests/FinanceTextTests.swift`, `FinanceModelTests.swift`; `TagwerkUITests/FinanceUITests.swift` (Basisklasse, `FinanceUITests`, `FinanceLockUITests` als zweite Klasse derselben Datei, `FinanceLargeTextUITests`), `TagwerkUITests/FinanceAccountsUITests.swift`. Geändert: `app/project.yml:63` und `Tagwerk/Info.plist:46` (Text der Berechtigung: „Tagwerk entsperrt damit gesperrte Notizen, private Ordner und den Bereich Finanzen.“), `Tagwerk/InfoPlist.xcstrings` (Englisch), `Tasks/TasksEntrySection.swift`, `Tasks/TasksDestination.swift`, `Tasks/TaskListView.swift`, `Settings/SettingsDestination.swift`, `Settings/SettingsSearchIndex.swift`, `Settings/SettingsView.swift`, `App/AppEnvironment.swift`, `App/UITestMode.swift`, `App/DemoData.swift`, `Common/AccessibilityID.swift`, Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`. Prüfen, ob `Notes/NoteLock.swift:249` (`reason`) denselben Wortlaut wie die Berechtigung tragen muss; wenn ja, bleibt er der Text der Notizen.

#### Task 2b.1: Schalter, Einstellungsseite, erstes Einschalten, Nachfrage zur Verschlüsselung

- [ ] Tests `FinanceModelTests`: `enable_firstTime_needsTheIntro`; `intro_done_turnsTheLockOnWhenAPasscodeIsSet`; `encryptionPrompt_onlyWhenEncryptionIsOff_andOnlyOnce` (nach „Einrichten“ und nach „Nicht jetzt“ nie wieder; mit eingeschalteter Verschlüsselung gar nicht); `introCancelled_leavesTheModuleOff`; `disable_keepsTheData`; `deleteAll_needsTheCheckWhenLocked`.
- [ ] `SettingsDestination.finance`, Zeile in `SettingsView`, Einträge im Suchindex (Seite „Finanzen“; Stichwörter Geld, Konto, Vermögen, Prognose, Rechner, Darlehen, Sparplan), `FinanceSettingsView` (Abschnitte ohne „Steuer“ und „Aufgaben“), `FinanceIntroSheet`, Abfrage.
- [ ] UI-Tests `FinanceUITests` (ohne `-TagwerkUITestFinance`, eigene Startargumente): `testModuleIsInvisibleWhenOff` (keine Zeile `tasks.finance`; die globale Suche nach „Girokonto“ findet nichts), `testEnablingShowsIntroThenAsksForEncryptionOnce` (Schalter an → Blatt → „Verstanden“ → Abfrage „Sicherung verschlüsseln?“ → „Nicht jetzt“; Schalter aus und wieder an: keine Abfrage), `testEncryptionPromptOpensTheEncryptionPage` („Verschlüsselung einrichten“ → Seite „Verschlüsselung“), `testFinanceSettingsAudit`; `SettingsNavigationUITests` deckt den neuen Fall über `CaseIterable` ab (prüfen, ggf. ergänzen).
- [ ] `S2B-NEU`, `S2B-BESTAND`; Commit `feat: add the finance switch, its settings page and the first-run sheets`.

#### Task 2b.2: Zeile in „Aufgaben“, Hülle mit Sperre, Sperrseite

- [ ] Tests `FinanceTextTests`: `entrySubtitle_neverShowsAnAmount` (gesperrt, ohne Konten, mit Ständen: „Gesperrt“, „Konten anlegen“, „Stände vom …“).
- [ ] `financeRow`, `TasksDestination.finance`, `FinancePageView` mit Sperre und Abdeckung im App-Umschalter, `FinanceLockedView`, Schloss in der Leiste, `-TagwerkUITestFinance` und `seedFinance` (Konten).
- [ ] UI-Tests `FinanceUITests`: `testEntryRowOpensTheOverview`; `FinanceLockUITests` (mit `-TagwerkUITestLockAuthentication`): `testLockedAreaShowsNoAmounts` (Antwort „nein“: Sperrseite, kein Text beginnt mit „21.850“ oder „2.340“; Zeile sagt „Gesperrt“), `testUnlockOpensTheOverview`, `testLockButtonLocksAtOnce_evenOnADeepPage` (Verlauf eines Kontos offen → Schloss → Sperrseite), `testBackgroundLocksAgain` (App in den Hintergrund und zurück), `testNotesUnlockDoesNotOpenFinance`.
- [ ] `S2B-NEU`; Commit `feat: open the finance area from the task list behind its own lock`.

#### Task 2b.3: Übersicht mit Konten, Betragseingabe

- [ ] Tests `FinanceModelTests`: `netWorth_sumsLatestBalances_liabilitiesNegative` (21.850,18 €); `balancesDate_isTheOldestLatestBalance`; `staleHint_from35Days`; `archivedAccounts_doNotCount`; `FinanceTextTests`: `amount_formatsWithTwoDigits_andWholeEurosForEstimates`, `liability_isSpokenAsDebt`, `accountDetail_namesNonLiquidAndDate`.
- [ ] `FinanceModel`, `FinanceOverviewPage` (Kopf „Vermögen“, Abschnitt „Konten“), `FinanceAccountRow`, `FinanceAccountSheet`, `MoneyField`, `PercentField`.
- [ ] UI-Tests `FinanceAccountsUITests`: `testOverviewShowsNetWorthAndAccounts` (Kopf beginnt mit „21.850“; vier Konten; Studienkredit beginnt mit Minus), `testAddAccountWithFirstBalance` („Bausparer“, 1.234,56 → Vermögen beginnt mit „23.084“), `testInvalidAmountIsRejectedWithText` („12,345“ → „Kein gültiger Betrag“, „Sichern“ gesperrt), `testEmptyStateWithoutAccounts`, `testOverviewAudit`, `testAccountSheetAudit`.
- [ ] `S2B-NEU`; Commit `feat: show accounts and net worth in the finance overview`.

#### Task 2b.4: „Stände eintragen“, Verlauf, Löschen

- [ ] `FinanceBalancesSheet`, `FinanceAccountPage`, Archivieren, Löschen mit Rückfrage, Löschen eines Stands mit Rückgängig-Kapsel, „Alle Finanzdaten löschen“.
- [ ] UI-Tests `FinanceAccountsUITests`: `testRecordBalancesUpdatesNetWorth` (Girokonto 2.198,40, Depot 14.455,00, zwei Felder leer → Vermögen beginnt mit „21.953“; „Stände vom“ nennt heute), `testHistoryShowsBalancesAndUndoRestoresADeletedOne`, `testArchivedAccountLeavesTheOverview`, `testDeleteAllFinanceData` (danach leerer Zustand, Schalter bleibt an), `testStaleBalancesHint` (Demo-Stand vor 40 Tagen über ein Startargument der Klasse), `testBalancesSheetAudit`, `testAccountHistoryAudit`.
- [ ] `S2B-NEU`; Commit `feat: record balances for all accounts in one sheet`.

#### Task 2b.5: Große Schrift, Messung, Abschluss

- [ ] `FinanceLargeTextUITests` (AX5, dunkel, fester Takt; Muster `BibleReadingPlanUITests.swift:254–259`): je eine Methode für Einstellungen, Sperrseite, Übersicht, Konto-Blatt, „Stände eintragen“, Verlauf. Eintrag in `nightly-only.txt` mit Kommentarzeile.
- [ ] `AX5`, bei Befunden `MESSEN`; Befunde beheben. Gewichte in `ui-test-durations.txt` aus dem Lauf nachtragen, Budget prüfen.
- [ ] `S2B-BESTAND`; Pull Request mit Verweis auf Mockups, diesen Plan und die Geräteliste G1–G10.

**Abnahme S2b:** `S2B-NEU`, `S2B-BESTAND`, `AX5` grün; ausgeschaltet ist nichts sichtbar; eingeschaltet sind Schalter, Sperre, Konten und Stände benutzbar; die Nachfrage zur Verschlüsselung kommt genau einmal; kein Betrag steht außerhalb der Sperre (Zeile, App-Umschalter); `scripts/check-strings.py --require-english` grün (Text der Berechtigung in `project.yml` und Katalog gleich).

---

### S3 Rechner (`feat/finance-calculators`)

**Dateien.** Neu: `Tagwerk/Finance/Calculators/` (`FinanceCalculatorsPage.swift`, `SavingsPlanCalculatorPage.swift`, `SavingsGoalCalculatorPage.swift`, `LoanCalculatorPage.swift`, `InvestmentCalculatorPage.swift`, `PurchasingPowerCalculatorPage.swift`, `FinanceFormulaSection.swift`, `LoanScheduleView.swift`, `CashFlowSeriesEditor.swift`, `FinanceCalculatorDrafts.swift`), `TagwerkTests/FinanceCalculatorDraftTests.swift`, `TagwerkUITests/FinanceCalculatorUITests.swift` (mit `FinanceCalculatorLargeTextUITests`). Geändert: `Finance/FinancePage.swift`, `Finance/FinanceOverviewPage.swift` (Zeile „Rechner“), `Finance/FinanceSettingsView.swift` (Abschnitt „Steuer“), `Finance/FinanceText.swift`, `App/DemoData.swift` (zwei Rechnungen), Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`.

#### Task 3.1: Seite „Rechner“, Entwürfe, Sparplan mit „So wird gerechnet“

- [ ] Tests `FinanceCalculatorDraftTests`: `savingsPlanDraft_buildsTheInput_fromTypedText` (Felder als Text nach Sprache → `SavingsPlanInput`); `draft_namesTheFirstInvalidField` (leeres Feld, Grenze überschritten: der Text der Grenze); `draft_roundTripsThroughSavedParameters` (JSON mit Version 1 → derselbe Entwurf); `unknownParametersVersion_opensEmptyWithANotice`; `formulaText_insertsTheValues` (Sparplan-Referenzfall: der Text enthält „200,00“, „6“ und „240“).
- [ ] `FinanceCalculatorsPage`, `SavingsPlanCalculatorPage`, `FinanceFormulaSection`, Sichern mit Titel, Zeile „Rechner“ in der Übersicht, Demo-Rechnungen.
- [ ] UI-Tests `FinanceCalculatorUITests`: `testSavingsPlanReferenceCase` (0 / 200 / 20 / 6 % → Endwert beginnt mit „90.687,73“, Einzahlungen „48.000,00“, mit Inflation 2 % Kaufkraft „61.030,24“), `testSavingsPlanStartOfMonth` („91.129,15“), `testInvalidInputNamesTheLimit` (Laufzeit 0 → Text der Grenze, kein Ergebnis), `testSaveAndReopenACalculation` (Titel vergeben → steht unter „Gespeichert“ → öffnen zeigt dieselben Felder), `testSavedDemoCalculationsAreListed`, `testFormulaSectionShowsTheInsertedValues`, `testCalculatorsPageAudit`, `testSavingsPlanAudit`.
- [ ] `S3-NEU`; Commit `feat: add the savings plan calculator with its formula`.

#### Task 3.2: Steuerabzug im Sparplan, Steuerwerte in den Einstellungen

- [ ] Tests: `taxSwitch_isOffByDefault`; `taxResult_usesTheSettings` (Ertrag aus dem Referenzfall 42.687,73 € → Steuer (42.687,73 · 0,7 − 1.000) · 0,26375 = 7.617,47 €, Endwert nach Steuer 83.070,26 €; gilt nur, wenn Task 1.7 die Startwerte bestätigt hat); `changedTaxValues_carryTheDayOfTheChange`; `resetToDefaults_clearsTheDay`.
- [ ] Schalter und Ergebniszeilen im Sparplan mit dem Text „Vereinfachte Näherung: ohne Vorabpauschale, Kirchensteuer, Günstigerprüfung und Verlustverrechnung. Kann nach oben oder unten abweichen.“ und „Werte: 26,375 %, Pauschbetrag 1.000 €, Teilfreistellung 30 % · Startwerte, Rechtsstand 2026“; Abschnitt „Steuer“ in `FinanceSettingsView`.
- [ ] UI-Tests: `testTaxDeductionIsOffAndCanBeSwitchedOn` (aus: keine Zeile „Steuer“; an: Zeilen „Steuer (vereinfacht)“ und „Endwert nach Steuer“), `testChangingTheAllowanceChangesTheTax` (Pauschbetrag 2.000 € → Steuer kleiner; Einstellungen zeigen „Geändert am“), `testTaxSettingsAudit`.
- [ ] `S3-NEU`; Commit `feat: deduct a simplified capital gains tax in the savings plan`.

#### Task 3.3: Sparziel, Darlehen mit Tilgungsplan

- [ ] Tests: Entwürfe beider Rechner (Umschalter Rate/Dauer, Laufzeit/Tilgung); `loanSchedule_groupsByYear_withYearTotals`; `loanText_payoffInYearsAndMonths` (344 Monate → „28 J. 8 Mon.“).
- [ ] `SavingsGoalCalculatorPage`, `LoanCalculatorPage`, `LoanScheduleView`.
- [ ] UI-Tests: `testSavingsGoalReferenceCase` (15.000 / 3.000 / 36 Monate / 2 % → „318,84“; 0 % → „333,33“), `testSavingsGoalReachedWithoutRates`, `testLoanReferenceCaseFiveYears` (20.000 / 5 % / 60 → Rate „377,42“, Zinsen „2.645,52“; im Plan Monat 1 „83,33“ und letzte Rate „377,74“), `testLoanReferenceCaseInitialRepayment` (300.000 / 3,6 % / 2 % / 10 Jahre → „1.400,00“, „227.907,12“, „95.907,12“, „28 J. 8 Mon.“), `testLoanNeverPaidOffSaysSo`, `testSavingsGoalAudit`, `testLoanAudit`, `testLoanScheduleAudit`.
- [ ] `S3-NEU`; Commit `feat: add the savings goal and loan calculators`.

#### Task 3.4: Investition, Kaufkraft

- [ ] Tests: `investmentDraft_buildsTheSeries_andKeepsPerYearOverrides`; `investmentText_namesAmbiguousRate`; `paybackText_yearsWithTwoDigits`.
- [ ] `InvestmentCalculatorPage`, `CashFlowSeriesEditor`, `PurchasingPowerCalculatorPage`.
- [ ] UI-Tests: `testInvestmentReferenceCase` (10.000 / 3.000 / 4 Jahre / 0 Restwert / 4 % → Kapitalwert „889,69“, interner Zinsfuß „7,71“, Amortisation „3,33“ und „3,65“), `testInvestmentPerYearEntryWithTwoSignChangesHidesTheRate`, `testPurchasingPowerReferenceCase` (1.000 / 2 % / 20 → „672,97“ und „1.485,95“), `testInvestmentAudit`, `testCashFlowEditorAudit`, `testPurchasingPowerAudit`.
- [ ] `S3-NEU`; Commit `feat: add the investment and purchasing power calculators`.

#### Task 3.5: Große Schrift, Abschluss

- [ ] `FinanceCalculatorLargeTextUITests` (je Rechner eine Methode, dazu Tilgungsplan und Seite „Rechner“); `nightly-only.txt`, `ui-test-durations.txt`; `AX5`, `FIN-BESTAND`; Pull Request mit G11–G16.

**Abnahme S3:** `S3-NEU`, `FIN-BESTAND`, `AX5` grün; jeder Rechner zeigt seinen Referenzwert aus Entwurf Abschnitt 8 in der Oberfläche; jede Ergebnisseite trägt den Satz „keine Beratung“ und „So wird gerechnet“; der Steuerabzug ist aus, bis er eingeschaltet wird, und nennt seine Werte samt Stand; gespeicherte Rechnungen überstehen Sicherung und Wiederherstellung (verschlüsselt).

---

### S4 Posten und Prognose (`feat/finance-forecast`)

**Dateien.** Neu: in `Tagwerk/Finance/` `FinanceRecurringPage.swift`, `FinanceRecurringSheet.swift`, `FinancePlannedSheet.swift`, `FinanceForecastPage.swift`, `FinanceForecastChart.swift`, `FinanceForecastTable.swift`, `FinanceGoalsPage.swift`, `FinanceGoalSheet.swift`; `TagwerkTests/FinanceForecastModelTests.swift`; `TagwerkUITests/FinanceForecastUITests.swift` (mit `FinanceForecastLargeTextUITests`). Geändert: `Finance/FinanceModel.swift`, `Finance/FinanceText.swift`, `Finance/FinancePage.swift`, `Finance/FinanceOverviewPage.swift` (Kopf „Frei bis Monatsende“, Ausblick, drei Zeilen), `Finance/FinanceSettingsView.swift` (Abschnitt „Prognose“ wirkt), `App/DemoData.swift`, Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`.

#### Task 4.1: Wiederkehrende Posten

- [ ] Tests `FinanceForecastModelTests`: `recordsMapToRecurringItems` (Tagesschlüssel → `FinanceDay`; unlesbarer Ankertag: Posten wird übergangen); `groups_sumPerMonth_proRata_withoutPaused` (Demo-Daten: 2.450,00 / 1.024,23 / 450,00); `FinanceTextTests`: `rhythmLine_monthlyQuarterlyYearly`, `rhythmLine_namesAdjustmentCancelByAndPaused`.
- [ ] `FinanceRecurringPage`, `FinanceRecurringSheet`, Zeile „Wiederkehrend“ in der Übersicht, Demo-Posten.
- [ ] UI-Tests `FinanceForecastUITests`: `testRecurringListShowsGroupsWithMonthlySums` („2.450,00“, „1.024,23“, „450,00“), `testAddRecurringExpenseChangesTheSum` (Versicherung 120,00 jährlich → Fixkosten beginnen mit „1.034,23“), `testPausedItemLeavesTheSum`, `testDeleteItemWithUndo`, `testRecurringAudit`, `testRecurringSheetAudit`.
- [ ] `S4-NEU`; Commit `feat: manage recurring income, fixed costs and savings`.

#### Task 4.2: „Frei bis Monatsende“ und Ausblick im Kopf

- [ ] Tests: `forecastInput_usesLiquidAccountsOnly` (Depot und Schulden zählen nicht in den Startwert); `free_usesTodayFromTheStoreClock`; `headline_estimateIsRoundedAndMarked` („etwa 14.000 €“, „≈ geschätzt“); `noLiquidAccount_showsAHintInsteadOfANumber`.
- [ ] Kopf der Übersicht nach „Oberfläche“; mit festem Takt der UI-Tests ist „frei“ prüfbar.
- [ ] UI-Tests: `testHeaderShowsFreeUntilMonthEndAboveNetWorth` (mit festem Takt; „Frei bis Monatsende“ steht vor „Vermögen“, die Zeile „Noch erwartet“ nennt „Gehalt“), `testEstimateCarriesTheWordEstimated`, `testOverviewWithForecastAudit`.
- [ ] `S4-NEU`; Commit `feat: show what is free until the end of the month`.

#### Task 4.3: Prognose mit Diagramm, Tabelle und Einmalposten

- [ ] Tests: `chartPoints_haveTwelveMonths_bandAndMarks`; `summary_namesStartEndLowestAndWarningMonth` (Text für VoiceOver); `statusText_bufferHolds_orNamesTheMonth`; `table_rowsEqualTheForecast`.
- [ ] `FinanceForecastPage`, `FinanceForecastChart`, `FinanceForecastTable`, `FinancePlannedSheet`, Zeile „Prognose“ in der Übersicht.
- [ ] UI-Tests: `testForecastShowsChartLegendAndStatus` (Kennung des Diagramms, Legende mit „Spanne der Schätzung“, Zustandstext), `testTableHasTwelveRows`, `testSwitchingOffAPlannedItemChangesTheTable` (Monat des Laptops: Mitte um 1.400 höher), `testHighBufferNamesAWarningMonth` (Puffer in den Annahmen auf 20.000 → Text beginnt mit „Im“ und enthält „geschätzt“), `testAddPlannedItem`, `testForecastAudit`, `testForecastTableAudit`, `testPlannedSheetAudit`.
- [ ] `S4-NEU`; Commit `feat: forecast twelve months with an estimate band and a table`.

#### Task 4.4: Sparziele

- [ ] Tests: `goalStatus_usesAssignedSavings_proRata_withoutPaused`; `goalSaved_fromAccountBalance`; `goalText_onTrackGapDueReached`.
- [ ] `FinanceGoalsPage`, `FinanceGoalSheet`, „Für Sparziel“ im Blatt des Postens, Zeile „Sparziele“ in der Übersicht.
- [ ] UI-Tests: `testGoalShowsRequiredRateAndGap` („171,43“, „Lücke“ und „21,43“), `testAssigningMoreSavingsPutsTheGoalOnTrack` (ETF-Sparplan dem Ziel zuordnen → „Im Plan“), `testGoalFromAccountBalance`, `testGoalsAudit`, `testGoalSheetAudit`.
- [ ] `S4-NEU`; Commit `feat: track savings goals against assigned savings`.

#### Task 4.5: Vorschlag für die variablen Ausgaben

- [ ] Tests: `suggestion_usesTheLastTwoCompleteBalanceDays` (zwei Tage, an denen jedes liquide Konto einen Stand hat, mindestens 21 Tage auseinander); `suggestion_hiddenWithoutTwoDays`; `adopt_setsTheSetting`.
- [ ] Zeile „≈ Aus deinen Ständen: etwa … € je Monat“ mit „Übernehmen“ unter den Annahmen der Prognose und in den Einstellungen.
- [ ] UI-Test: `testSuggestionFromBalancesCanBeAdopted` (Demo-Daten um einen zweiten Stand vor 32 Tagen ergänzt, nur für diese Methode über ein Startargument).
- [ ] `S4-NEU`; Commit `feat: suggest the variable spending from recorded balances`.

#### Task 4.6: Große Schrift, Abschluss

- [ ] `FinanceForecastLargeTextUITests` (Wiederkehrend, Blatt des Postens, Prognose, Tabelle, Sparziele, Übersicht mit Kopf); `nightly-only.txt`, `ui-test-durations.txt`; `AX5`, `FIN-BESTAND`; Pull Request mit G17–G24.

**Abnahme S4:** `S4-NEU`, `FIN-BESTAND`, `AX5` grün; die Übersicht entspricht dem Mockup „Kernansichten“; jede geschätzte Zahl trägt „≈“, „etwa“ oder „geschätzt“; das Band heißt „Spanne der Schätzung“; die Tabelle zeigt dieselben Werte wie das Diagramm; Depot und Schulden gehen nicht in die Prognose ein.

---

### S5 Aufgaben (`feat/finance-tasks`)

**Dateien.** Neu: `Tagwerk/Finance/FinanceTasks.swift`, `TagwerkTests/FinanceTasksTests.swift`, `TagwerkUITests/FinanceTasksUITests.swift`. Geändert: `Finance/FinanceModel.swift`, `Finance/FinanceRecurringSheet.swift`, `Finance/FinanceRecurringPage.swift`, `Finance/FinanceOverviewPage.swift`, `Finance/FinanceSettingsView.swift` (Abschnitt „Aufgaben“), `App/AppEnvironment.swift` (Haken bei `:529`), `App/RootView.swift` (Weg zum Blatt), Kataloge, `en.json`, `ui-test-durations.txt`. Nicht geändert: `Persistence/LocalTask.swift` (A6).

#### Task 5.1: „Kündigen bis“ als Aufgabe

- [ ] Tests `FinanceTasksTests` (Modell mit `FakeTaskProvider`): `cancelTask_createsLocalTaskDueOnTheCancelDay_withoutAmount` (Titel „Fitnessstudio kündigen“, Notiz „Aus Finanzen“; Titel und Notiz enthalten keine Ziffer); `cancelTask_twice_createsOne`; `staleCancelTaskKey_isCleared` (Aufgabe gelöscht → Taste wieder da); `offerSwitchOff_hidesTheButton`; `itemWithoutCancelDay_hasNoButton`.
- [ ] Taste am Posten, Abschnitt „Aufgaben“ in den Einstellungen.
- [ ] UI-Tests `FinanceTasksUITests`: `testCancelTaskAppearsInTheTaskList` (Aufgabe beginnt mit „Fitnessstudio“), `testNoButtonWithSwitchOff`.
- [ ] `S5-NEU`; Commit `feat: turn a cancellation deadline into a task`.

#### Task 5.2: „Kontostände eintragen“ als monatliche Aufgabe

- [ ] Tests: `balanceTask_isMonthlyAndDueOnTheFirstOfNextMonth`; `balanceTask_twice_createsOne`; `completingTheBalanceTask_requestsTheBalancesSheet`; `completingAnotherTask_requestsNothing`; `request_withLock_waitsForTheCheck_andIsDroppedWhenTheCheckFails` (Review Focus 6); `moduleOff_completingTheTask_requestsNothing`. Nachlesen, ob eine wiederholte lokale Aufgabe nach dem Abhaken denselben `TaskID.key` behält (`LocalTask` rückt auf die nächste Fälligkeit); wenn nicht, den Schlüssel im Haken nachführen.
- [ ] Taste beim Hinweis auf alte Stände und in den Einstellungen; Haken in `onCompletedItem`; `RootView` wählt den Tab „Aufgaben“, setzt den Pfad `[.finance(.overview)]` und öffnet das Blatt, sobald kein anderes offen ist (Bedingung wie `RootView.swift:45`) und die Sperre offen ist.
- [ ] UI-Tests: `testBalanceTaskOpensTheBalancesSheetWhenTickedOff`, `testBalanceTaskWithLockAsksFirst` (mit `-TagwerkUITestLockAuthentication`, Antwort „nein“: kein Blatt, Sperrseite), `testFinanceTasksSettingsAudit`.
- [ ] `S5-NEU`, `FIN-BESTAND`; Gewichte nachtragen; Pull Request mit G25–G27.

**Abnahme S5:** `S5-NEU`, `FIN-BESTAND` grün; Aufgaben entstehen nur auf Tipp; kein Betrag in Titel oder Notiz; beide Arten sind einzeln abschaltbar; das Blatt öffnet sich nie ohne bestandene Prüfung; `TaskFlowUITests` und `UndoCapsuleUITests` unverändert grün.

## Reihenfolge und Parallelität

1. Dokumenten-Branch mergen.
2. S1 und S2a parallel (zwei Agenten), sofern kein Strang der Freunde gerade einen Agenten belegt; sonst S1 zuerst.
3. S2b allein, nach S1, S2a und Freunde S2.
4. S3 und S4 parallel.
5. S5 nach S4 (parallel zu S3 erlaubt).

Nach S1 ist der Rechenkern vollständig getestet, nach S2b ist das Modul mit Konten benutzbar, nach S3 kommen die Rechner dazu, nach S4 Prognose und Sparziele, nach S5 die Aufgaben. Wer als Zweiter merged, holt `main` vorher in seinen Branch und lässt `FAST` oder die `-NEU`-Auswahl noch einmal laufen.

## Gerätetests für den Besitzer

Am iPhone, jeweils nach der Installation des genannten Strangs. Vor der ersten Installation von S2a eine Sicherung erstellen (neue Modelle im Schema).

| Nr. | Nach | Schritte | Erwartung |
|---|---|---|---|
| G1 | S2a | App nach dem Update öffnen, Aufgaben, Notizen und Einstellungen durchsehen. Eine gesperrte Notiz öffnen. | Alles wie vorher; Face ID bei Notizen wie vorher; nirgends „Finanzen“ (außer nach S2b). |
| G2 | S2b | Einstellungen › Finanzen › „Finanzen verwenden“ einschalten. | Blatt mit drei Aussagen. Danach, wenn die Verschlüsselung der Sicherung aus ist, einmal die Frage „Sicherung verschlüsseln?“. |
| G3 | S2b | In der Frage „Verschlüsselung einrichten“ wählen und ein Passwort setzen (oder „Nicht jetzt“). Schalter aus und wieder an. | Die Frage kommt kein zweites Mal. Einstellungen › Datensicherung › „Was wird gesichert?“ nennt Finanzen passend zum Zustand. |
| G4 | S2b | Aufgaben › Zeile „Finanzen“. | Face ID wird abgefragt; danach die Übersicht. Die Zeile zeigt keinen Betrag. |
| G5 | S2b | Vier Konten anlegen (Giro, Tagesgeld, Depot als „nicht liquide“, ein Kredit mit negativem Stand). | Vermögen = Summe; Kredit mit Minus; Depot mit „nicht liquide“. |
| G6 | S2b | „Stände eintragen“: zwei Felder ändern, zwei leer lassen, einmal „1.5“ und einmal „1.000“ tippen. | Leere Felder behalten den letzten Stand; „1.5“ wird 1,50 €, „1.000“ wird 1.000,00 €. |
| G7 | S2b | App-Umschalter öffnen, während die Übersicht zu sehen ist; Tagwerk verlassen und zurückkehren; Schloss in der Leiste tippen. | Im Umschalter verdeckt; nach der Rückkehr gesperrt; das Schloss sperrt sofort. |
| G8 | S2b | Eine gesperrte Notiz entsperren, dann „Finanzen“ öffnen. | Finanzen fragen trotzdem nach Face ID. |
| G9 | S2b | Mit eingeschalteter Verschlüsselung: Sicherung erstellen, ein Konto löschen, Sicherung wiederherstellen. Danach Verschlüsselung aus, Sicherung erstellen, die Datei in der Dateien-App als Text ansehen. | Konto ist zurück. Die unverschlüsselte Datei enthält keinen Kontonamen und keinen Betrag. |
| G10 | S2b | VoiceOver durch die Übersicht; größte Schrift, hell und dunkel. Suche (global und im Assistenten) nach einem Kontonamen. | Jeder Betrag wird mit Bezeichnung gelesen; nichts abgeschnitten; die Suche und der Assistent finden nichts. |
| G11 | S3 | Rechner › Sparplan: 0 €, 200 €, 20 Jahre, 6 %, Inflation 2 %. | Endwert 90.687,73 €, Einzahlungen 48.000,00 €, Kaufkraft 61.030,24 €. |
| G12 | S3 | „So wird gerechnet“ aufklappen; „Steuer beim Verkauf am Ende abziehen“ einschalten. | Formel mit den eigenen Werten; Steuer mit dem Hinweis „vereinfacht“ und den verwendeten Werten samt Stand. |
| G13 | S3 | Darlehen: 300.000 €, 3,6 %, Tilgung 2 %, Zinsbindung 10 Jahre; Tilgungsplan öffnen. Einen eigenen, bekannten Kredit mit dem Plan der Bank vergleichen. | 1.400,00 €; Restschuld 227.907,12 €; „28 J. 8 Mon.“. Der eigene Plan weicht höchstens um wenige Euro ab; bitte die Abweichung notieren. |
| G14 | S3 | Investition: 10.000 €, 3.000 € je Jahr, 4 Jahre, 4 %. Danach „Je Jahr eintragen“ mit einer Auszahlung in der Mitte. | Kapitalwert 889,69 €, interner Zinsfuß 7,71 %, Amortisation 3,33 und 3,65 Jahre. Mit zwei Vorzeichenwechseln steht „nicht eindeutig“. |
| G15 | S3 | Sparziel (15.000 €, Start 3.000 €, 36 Monate, 2 %) und Kaufkraft (1.000 €, 2 %, 20 Jahre). | 318,84 € je Monat; 672,97 €. |
| G16 | S3 | Eine Rechnung sichern, App beenden, wieder öffnen. Einen unsinnigen Wert tippen (Laufzeit 0, Zins 50 %). | Rechnung steht unter „Gespeichert“. Statt eines Ergebnisses steht die Grenze. |
| G17 | S4 | Eigene wiederkehrende Posten anlegen: Gehalt, Miete (mit Anpassung), einen Posten am 31., einen vierteljährlichen, einen mit Ende. | Summen je Monat stimmen; nächste Fälligkeiten stimmen; der 31. fällt in kurzen Monaten auf den letzten Tag. |
| G18 | S4 | Übersicht ansehen; die Zahl „Frei bis Monatsende“ von Hand nachrechnen (liquide Stände − noch fällige Posten − Puffer). | Stimmt auf den Cent; „Noch erwartet“ nennt das Gehalt, ohne es mitzuzählen. |
| G19 | S4 | Prognose öffnen; variable Ausgaben und Puffer setzen; einen Einmalposten anlegen und den Schalter „mitrechnen“ umlegen. | Linie, Band, Marke; die Linie springt im Monat des Postens; das Band heißt „Spanne der Schätzung“. |
| G20 | S4 | Puffer so hoch setzen, dass er unterschritten wird. | Text nennt den ersten Monat, mit „≈ geschätzt“; nicht nur Farbe. |
| G21 | S4 | „Als Tabelle zeigen“; mit VoiceOver das Diagramm ansteuern. | Tabelle mit 12 Monaten und denselben Werten; das Diagramm liest eine Zusammenfassung. |
| G22 | S4 | Sparziel anlegen, eine Sparrate zuordnen, Rate ändern. | „… je Monat nötig“, „Im Plan“ oder „Lücke von …“. |
| G23 | S4 | Nach drei bis vier Wochen ein zweites Mal „Stände eintragen“. | Unter den Annahmen erscheint „≈ Aus deinen Ständen: etwa … € je Monat“ mit „Übernehmen“. |
| G24 | S4 | Größte Schrift, dunkel: Wiederkehrend, Prognose, Tabelle, Sparziele. | Beträge brechen um, nichts abgeschnitten. |
| G25 | S5 | Bei einem Posten „kündbar bis“ setzen, „Als Aufgabe anlegen“. | Aufgabe „… kündigen“ mit dem Datum, ohne Betrag. |
| G26 | S5 | „Monatlich an die Stände erinnern“; die Aufgabe „Kontostände eintragen“ abhaken. | Face ID, dann das Blatt „Stände eintragen“; die Aufgabe steht für den nächsten Monat wieder da. |
| G27 | S5 | Beide Schalter unter Einstellungen › Finanzen › Aufgaben ausschalten; Modul ausschalten. | Keine Tasten mehr; vorhandene Aufgaben bleiben normale Aufgaben; ausgeschaltet öffnet das Abhaken nichts. |

## Risiken

| Nr. | Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|---|
| R1 | Ein Rechenfehler führt zu einer falschen Geldentscheidung. | Hauptrisiko | Referenzwerte (zweifach unabhängig gerechnet), Eigenschaftstests, „So wird gerechnet“, G13 gegen einen echten Bankplan. |
| R2 | Ein getippter Betrag wird falsch gelesen (A11). | mittel | Tests in Task 1.1, formatierte Anzeige beim Verlassen des Felds, G6. |
| R3 | Die Steuerwerte stimmen nicht mit dem Gesetz überein. | ungeprüft bis Task 1.7 | Prüfpflicht vor dem Code; Standard aus; Werte änderbar und datiert. |
| R4 | Finanzdaten gelangen in eine Klartextdatei. | gering nach S2a | Tests in Task 2a.4 durchsuchen das JSON; G9. |
| R5 | Wiederherstellen ersetzt Finanzdaten, die Sicherheitskopie enthält sie nicht (A8). | selten (Verschlüsselung aus, Datei mit Passwort) | Warnsatz in der Vergleichsansicht; eine andere Regel wäre eine neue Entscheidung (O2). |
| R6 | Wer die Nachfrage ablehnt, hat keine Sicherung seiner Finanzdaten. | wahrscheinlich bei „Nicht jetzt“ | Zeile in „Was wird gesichert?“, Fußtext in den Einstellungen des Moduls. |
| R7 | Die Sperre lässt sich über einen alten Pfad im Stapel oder ein offenes Blatt umgehen. | mittel | eine Hülle für alle Seiten, Blätter schließen beim Sperren; Tests in Task 2b.2 und 5.2; G7. |
| R8 | Die sechste Zeile am Kopf von „Aufgaben“ schiebt die Liste bei großer Schrift unter den Falz. | sicher bei eingeschaltetem Modul | vom Besitzer als spätere Runde bestätigt (FM2b); bestehende Tests sehen die Zeile nicht. |
| R9 | Prognose wird als Zusage gelesen. | wahrscheinlich | „≈“, „etwa“, „geschätzt“, Alter der Stände an der Zahl, keine Nachkommastellen im Diagramm. |
| R10 | AX5-Audits (lange Beträge, Tabelle, Tilgungsplan, Diagramm). | mittel bis hoch | eigene Methode je Bildschirm, Umbruch statt Verkleinern, Messung vor einem Allowlist-Eintrag. |
| R11 | Mehr CI-Zeit: acht neue UI-Klassen, geschätzt 2.300 s. | sicher | AX5-Klassen nur nachts; Gewichte ab dem ersten Commit; Budget nach der Formel neu rechnen. |
| R12 | Schema-Erweiterung um sechs Modelle und vierzehn Einstellungsfelder. | gering (nur Neues mit Standardwerten) | Test mit dem alten Schema (Task 2a.1); Sicherung vor der ersten Installation (G1). |
| R13 | Konflikte mit der laufenden Freunde-Runde (`TasksEntrySection`, `TasksDestination`, `TaskListView`, `DemoData`, `UITestMode`, `AppEnvironment`, `RootView`, Kataloge). | wahrscheinlich | S2b wartet auf Freunde S2; wer als Zweiter merged, holt `main`. |
| R14 | `Decimal` und nicht ganzzahlige Potenzen. | gering | Regel aus Entwurf 8.1; Tests auf den Cent, auch an den Grenzen der Eingabe. |
| R15 | Der Name des Postens gelangt über den Aufgabentitel an die KI-Planung. | tritt ein, sobald S5 genutzt wird und die KI-Planung an ist | Fußtext an der Taste; nie ein Betrag; vom Besitzer so entschieden (FM11b). |

## Offene Punkte

| Nr. | Punkt | Vorgabe im Plan |
|---|---|---|
| O1 | Ergebnis der Prüfung der Steuerwerte am Gesetz. | Task 1.7; bei Abweichung Meldung an die Hauptsitzung vor dem Weiterbauen. |
| O2 | Regel für Sicherheitskopien ohne Finanzdaten (A8). | Wie A8; der Besitzer kann nach G9 anders entscheiden. |
| O3 | Punkt als Dezimaltrennzeichen in deutscher Eingabe (A11). | Wie A11; G6 zeigt, ob es sich richtig anfühlt. |
| O4 | Untertitel der Zeile ohne Betrag, auch ohne Sperre (A4). | Wie A4. |
| O5 | Verhalten des Schlüssels einer wiederholten lokalen Aufgabe nach dem Abhaken. | In Task 5.2 nachlesen. |
| O6 | Tracking. | Vorschlag unten; noch nicht angelegt. |

## GitHub-Issues

Angelegt am 12.12.2026: Epic #436, S1 #437, S2a #438, S2b #439, S3 #440, S4 #441, S5 #442.

### Ursprünglicher Vorschlag

Zum Anlegen nach Bestätigung durch den Besitzer (`t3gh todo-import --plan FILE --apply`). Aufwand in Stunden und Termine sind Schätzungen; die Termine setzen voraus, dass die Freunde-Runde (#427) bis 19.12.2026 läuft und zwei Agenten zur Verfügung stehen.

| Art | Titel | Kurzbeschreibung | Aufwand (geschätzt) | Priorität | Start / fällig (geschätzt) |
|---|---|---|---|---|---|
| Epic | Modul „Finanzen“ | Abschaltbarer Bereich mit Konten und Ständen, wiederkehrenden und geplanten Posten, Prognose über zwölf Monate, Sparzielen und fünf Rechnern; eigene Sperre, nur in der verschlüsselten Sicherung. Entwurf, Mockups und Plan vom 12.12.2026. | 59 h | P3 (Medium) | 2026-12-14 / 2027-01-09 |
| S1 | Finanzen S1: Rechenkern `TagwerkFinance` | Neues Package mit Rundung, Fälligkeiten, Prognose, Sparplan, Sparziel, Darlehen, Investition, Kaufkraft und vereinfachtem Steuerabzug; Referenzwerte und Eigenschaftstests; Steuerwerte am Gesetz geprüft. | 8 h | P3 (Medium) | 2026-12-14 / 2026-12-17 |
| S2a | Finanzen S2a: Modelle, Sperre und Sicherung | Sechs Modelle, Einstellungsfelder, `FinanceStore`, eigene Sperrsitzung; Finanzdaten nur in verschlüsselten Sicherungen und Sicherheitskopien; Test der Modulgrenze. Nichts Sichtbares. | 8 h | P3 (Medium) | 2026-12-14 / 2026-12-17 |
| S2b | Finanzen S2b: Schalter, Sperrseite, Konten und Stände | Schalter und Einstellungsseite, Blatt beim ersten Einschalten mit einmaliger Nachfrage zur Verschlüsselung, Zeile in „Aufgaben“, Sperrseite, Übersicht mit Vermögen und Konten, Blatt „Stände eintragen“, Betragseingabe. | 12 h | P3 (Medium) | 2026-12-21 / 2026-12-24 |
| S3 | Finanzen S3: Rechner | Sparplan (mit abschaltbarem Steuerabzug), Sparziel, Darlehen mit Tilgungsplan, Investition, Kaufkraft; „So wird gerechnet“; gespeicherte Rechnungen. | 12 h | P3 (Medium) | 2026-12-28 / 2027-01-02 |
| S4 | Finanzen S4: Posten, Prognose und Sparziele | Wiederkehrende und geplante Posten, „Frei bis Monatsende“, Prognose mit Schätzband, Tabelle und Warnmonat, Sparziele, Vorschlag für die variablen Ausgaben. | 14 h | P3 (Medium) | 2026-12-28 / 2027-01-05 |
| S5 | Finanzen S5: Aufgaben aus Finanzen | „… kündigen“ zum Tag „kündbar bis“ und monatlich „Kontostände eintragen“ als lokale Aufgaben auf Wunsch; Abhaken öffnet das Blatt nach der Prüfung. | 5 h | P4 (Low) | 2027-01-06 / 2027-01-09 |

Pull Requests der Stränge mit `Refs #<Strang>`, der letzte zusätzlich `Closes #<Epic>`. Nicht als Issue vorgeschlagen, aber als spätere Runden vermerkt: Stufe 2 (Haushaltsbuch, Import) und der Kopf von „Aufgaben“ (FM2b).
