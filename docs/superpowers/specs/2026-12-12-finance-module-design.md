# Modul „Finanzen“: Design-Entwurf

Stand: 12. Dezember 2026. Status: entschieden (Besitzer, 12.12.2026), nichts ist gebaut.
Mockups und Varianten: `docs/superpowers/mockups/2026-12-12-finanzen-modul-mockups.html` (Kürzel FM1–FM12).
Umsetzungsplan: `docs/superpowers/plans/2026-12-12-finance-module.md`.
Name des Moduls: „Finanzen“.

Vermerke wie „(FM5b)“ nennen die Entscheidung, auf der eine Stelle beruht. Die Referenzwerte in Abschnitt 8 wurden am 12.12.2026 von der Hauptsitzung unabhängig mit Dezimalarithmetik nachgerechnet und stimmen.

## Entscheidungen des Besitzers (12.12.2026)

Wortlaut: „Alle Empfehlungen übernehmen, aber Vermögen meint Finanzübersicht.“ Verbindlich; nicht neu verhandeln.

| Kürzel | Entscheidung |
|---|---|
| FM1b | Erster Ausbau: Konten mit Ständen, wiederkehrende und geplante Posten, Prognose, Sparziele, Rechner. Kein Haushaltsbuch mit Einzelbuchungen. „Finanzübersicht“ heißt: wo das Geld liegt (Vermögen, Konten), nicht wohin es fließt (Ausgaben nach Kategorien). |
| FM2a | Schalter „Finanzen“ in den Einstellungen (Standard: aus); eingeschaltet erscheint eine Zeile am Kopf von „Aufgaben“. Tab-Leiste unverändert. |
| FM3c | Kopf der Übersicht: „Frei bis Monatsende“ als Hauptzahl, darunter Vermögen und die Prognose als kleine Linie. |
| FM4a | Erfassung von Hand; keine Bankanbindung. |
| FM5b | Wiederkehrende Posten mit Rhythmus, Enddatum, „kündbar bis“ und jährlicher Anpassung. |
| FM6b | Prognose über 12 Monate als eine Linie mit Schätzband für die variablen Ausgaben. Das Band (Startwert ±15 %) ist eine Setzung und wird in der App als Schätzung beschriftet. |
| FM7b | Genau fünf Rechner: Sparplan, Sparziel, Darlehen, Investition (Kapitalwert, interner Zinsfuß, Amortisation), Kaufkraft. Kein Entnahmeplan, kein Vergleich Leasing gegen Kauf. |
| FM8b | Steuer als abschaltbarer, vereinfachter Abzug am Ende (Standard: aus). Startwerte: Einzelveranlagung (Sparer-Pauschbetrag 1.000 €), ohne Kirchensteuer; alle Werte änderbar. |
| FM9b | Eigene Sperre mit Face ID (beim Einschalten des Moduls an), Beträge im App-Umschalter verdeckt. |
| FM10b | In der Sicherung nur, wenn diese verschlüsselt ist. |
| FM11b | Einzige Verbindung zum Rest der App: zwei Arten lokaler Aufgaben auf Wunsch. |
| FM12b | Rechenkern als eigenes Swift-Package `TagwerkFinance`; Oberfläche und Modelle im Ordner `app/Tagwerk/Finance/`, im bestehenden Datenspeicher. |

Antworten auf die offenen Fragen des Mockups:

| Frage | Antwort |
|---|---|
| Kopf von „Aufgaben“ (Seite „Module“ oder einklappbarer Kopf, FM2b) | Nicht in dieser Runde. Als spätere eigene Runde vermerkt (Abschnitt 13). |
| Rechenfälle | Genau FM7b. |
| Mindestpuffer | Ja, als feste Größe: Er verringert „frei“ und bestimmt den Warnmonat. |
| Depot | Nur ein von Hand eingetragener Wert; die Prognose schreibt es nicht fort. |
| Steuer | Wie FM8b oben. |
| Haushalt | Nur eine Person. |
| Banken und Exportformate | Entfällt: Stufe 2 ist nicht Teil dieser Runde. |
| Name | „Finanzen“. |
| Reihenfolge | Wie der Strangschnitt in Abschnitt 13: Rechenkern zuerst. |

Zusätze aus der Prüfung durch die Hauptsitzung (mit „alle Empfehlungen“ übernommen):

1. **Nachfrage zur Verschlüsselung der Sicherung.** Die Verschlüsselung der Sicherung ist standardmäßig aus, und FM10b lässt Finanzdaten dann weg. Beim ersten Einschalten des Moduls fragt die App deshalb einmal, ob die Verschlüsselung der Sicherung eingeschaltet werden soll. Die Frage ist ablehnbar und kommt nicht wieder; die Abdeckungsansicht nennt den Zustand weiterhin (Abschnitte 9 und 10).
2. **Prüfpflicht Steuerwerte.** Abgeltungsteuersatz, Solidaritätszuschlag, Sparer-Pauschbetrag und Teilfreistellung werden vor der Umsetzung am Gesetzeswortlaut geprüft (§ 32d EStG, § 20 Abs. 9 EStG, § 20 InvStG, SolZG). Die Prüfung ist eine Aufgabe des Strangs, der die Startwerte anlegt (S1, Abschnitt 13). Sie wurde am 12.12.2026 im Strang S1 durchgeführt; alle vier Werte stimmen mit dem Wortlaut überein (Fundstellen in Abschnitt 8.10).
3. **Schätzband.** Die Spanne von ±15 % ist eine Setzung dieses Entwurfs und kein statistisches Maß. Die App beschriftet sie überall als Schätzung (Abschnitt 8.3).

## 1. Ziel

Tagwerk soll auf Wunsch einen abgegrenzten Bereich bekommen, der drei Fragen beantwortet: Wie stehe ich heute da? Wie stehe ich in zwölf Monaten da, wenn alles so weiterläuft? Lohnt sich eine bestimmte Geldentscheidung (Sparplan, Kredit, Anschaffung)?

Wunsch im Wortlaut: „Könnten wir auch noch als Modul eine Finanzübersicht, -planung, -prognose und Investitionsrechnung einbauen? Da die Funktionalität nicht direkt zur Hauptfunktionalität gehört, könnte man es auch irgendwie als Modul einbauen, falls sich das lohnt, damit nicht alles so überladen ist.“

## 2. Ziele, Nicht-Ziele, Anti-Ziele

**Ziele**

- Ein Bereich, der ausgeschaltet nirgends in der App sichtbar ist (keine Zeile, kein Suchtreffer, kein Abschnitt in Routinen).
- Vermögen und Verbindlichkeiten als Liste von Konten mit von Hand gepflegten Ständen.
- Wiederkehrende Posten (Einnahmen, Fixkosten, Abos, Sparraten) und geplante Einmalposten als Grundlage einer Prognose.
- Eine Prognose, die sichtbar trennt, was gerechnet und was geschätzt ist.
- Rechner mit dokumentierten Formeln, festen Rundungsregeln und Referenzwerten in den Tests.
- Vollständig bedienbar mit VoiceOver, großer Schrift, hell und dunkel; Diagramme haben eine Tabelle als Alternative, Zustände sind nie nur Farbe.

**Nicht-Ziele (erster Ausbau)**

- Keine Bankanbindung (Befund in Abschnitt 4), kein automatischer Abgleich.
- Kein Haushaltsbuch: keine Einzelbuchungen, keine Kategorien-Auswertung, keine Budgets je Kategorie (FM1b; Stufe 2 ist nicht Teil dieser Runde).
- Keine Fremdwährungen, keine Kurse, keine Wertpapier-Positionen. Ein Depot ist ein Konto mit einem von Hand eingetragenen Wert.
- Keine Steuererklärung, keine Vorabpauschale, keine Kirchensteuer, keine Günstigerprüfung, keine Zusammenveranlagung als Startwert.
- Kein Entnahmeplan, kein Vergleich Leasing gegen Kauf (FM7b).
- Keine allgemeine Seite „Module“ und kein einklappbarer Kopf von „Aufgaben“ (FM2b; spätere eigene Runde).
- Kein Widget, keine Mitteilungen, keine Apple Watch, kein Siri-Satz, keine Synchronisation zwischen Geräten.
- Keine gemeinsamen Haushalte (mehrere Personen, Aufteilung von Kosten).

**Anti-Ziele**

- Keine Anlageberatung: Die Rechner zeigen Ergebnisse von Formeln zu Annahmen, die der Besitzer selbst einträgt. Sie empfehlen kein Produkt und keine Entscheidung. Jeder Rechner trägt den Hinweis „Rechenbeispiel, keine Anlage-, Steuer- oder Rechtsberatung“.
- Keine Scheingenauigkeit: Geschätzte Größen sind als Schätzung beschriftet; eine Prognose wird nie als Zusage formuliert.
- Keine Finanzdaten an Server: weder an OpenAI noch an einen Bankdienst.
- Kein schlechtes Gewissen: keine Noten, keine Ranglisten, keine Mitteilungen über Ausgaben.

## 3. Befund: Was die App heute hat

Aus dem Quelltext gelesen (Pfade unter `app/`, Stand Branch `feat/financial-planning-module`):

| Bereich | Stand | Folge |
|---|---|---|
| Module, Feature-Schalter | Es gibt keinen allgemeinen Mechanismus. Einzelne Bereiche hängen an einzelnen Feldern von `AppSettings`: `bibleStudyOffer` (bei `.never` fehlt die Zeile in „Aufgaben“), `adviceEnabled`, `travelTimeEnabled`. Ernährung und Training sind fest im Tab „Erfassen“. | Das Modul bekommt einen eigenen Schalter nach dem Muster von Bible Study (FM2a). Eine allgemeine Seite „Module“ (FM2b) ist nicht Teil dieser Runde. |
| Navigation | Vier Tabs in `Tagwerk/App/RootView.swift` (Planen, Aufgaben, Erfassen, Einstellungen). Einstiege am Kopf von „Aufgaben“ in `Tasks/TasksEntrySection.swift`: Einkaufsliste, Notizen, Bible Study, Projektfortschritt; „Freunde“ kommt mit dem laufenden Strang S2 der Freunde-Runde dazu. Seiten über `TasksDestination`. | Die Zeile „Finanzen“ ist die sechste. Der Kopf wird voll; siehe Risiko in Abschnitt 14. |
| Persistenz | SwiftData, ein Container, feste Modell-Liste in `Persistence/ModelContainerFactory.swift`; Einstellungen in `AppSettings`. | Neue `@Model`-Klassen im selben Schema (FM12b). |
| Sicherung | `Backup/BackupCoverage.swift` verlangt je Modell eine Entscheidung; ein Test vergleicht mit dem Schema. Verschlüsselung ist wählbar und standardmäßig aus (`backupEncryptionEnabled`). Für private Notizen gibt es schon einen Schalter (`backupIncludesPrivateNotes`). | Finanzdaten in einer unverschlüsselten Sicherungsdatei wären ein Rückschritt; daher FM10b. |
| Sperre | `Tagwerk/Notes/NoteLock.swift` prüft den Besitzer über `LocalAuthentication` (Face ID oder Touch ID, dann Gerätecode); Regeln in `TagwerkCore/NoteProtection.swift`. `NSFaceIDUsageDescription` nennt nur Notizen. | Die Prüfung (`DeviceOwnerAuthenticating` mit ihren zwei Umsetzungen) ist wiederverwendbar; `NoteLock` selbst ist an die Notizen gebunden. Der Text der Berechtigung muss allgemeiner werden (FM9b). |
| KI | Werkzeuge des Assistenten in `Tagwerk/AI/AppTools*.swift`, Suche des Assistenten in `AppTools+Search.swift`; Daten gehen nach Einwilligung an OpenAI. | Finanzdaten werden keinem Werkzeug und nicht der Suche des Assistenten bereitgestellt. |
| Widgets | Lesen `widget-snapshot.json` aus der App Group (`TagwerkCore/WidgetSnapshot.swift`). | Keine Finanzfelder im Schnappschuss. |
| Mitteilungen | 64 Plätze: 44 + 17 + 1 + 2 Reserve (`TagwerkCore/NotificationBudget.swift`). | Das Modul nutzt keine Mitteilung. |
| Diagramme | Swift Charts ist im Einsatz (`Capture/WeightChart.swift`, `Capture/IntakeChart.swift`, `Projects/ProjectProgressChart.swift`). | Die Prognose folgt diesen Vorbildern, auch bei den Audit-Regeln. |
| Zahleneingabe | `TagwerkCore/NumberEntry.swift` und `Common/ValueEntryModel.swift` lesen Zahlen als `Double` und lassen keine negativen Werte zu. | Geldbeträge brauchen eine eigene Eingabe auf `Decimal` (Abschnitt 8.1). |
| CSV | `TagwerkCore/NotionCSV.swift` liest kommagetrennte Dateien mit Anführungszeichen. | Für Bankexporte (Semikolon, andere Zeichensätze) müsste der Leser verallgemeinert werden (Stufe 2). |
| Packages | Sechs lokale Packages; `TagwerkCore` hat rund 150 Quelldateien und wird auch von Widget, Share-Erweiterung und Watch gebunden. Paket-Tests laufen laut Tabelle `PACKAGE_TEST_PLATFORM` in `app/test-all.sh` auf macOS. | Ein neues Package braucht je einen Eintrag in `project.yml` und in dieser Tabelle (FM12b). |
| Namen | „Budget“ ist in `TagwerkCore` schon für Kalorien und Mitteilungen vergeben (`BudgetEquation`, `EnergyBudget`, `NotificationBudget`). | Alle Typen des Moduls tragen das Präfix `Finance`. |
| Signierung | Die App wird mit dem kostenlosen Personal Team installiert (README). | Verwaltete Berechtigungen wie FinanceKit sind damit ausgeschlossen. |

## 4. Bankanbindung: Befund und Bewertung

Geprüft am 12.12.2026. Quellen stehen bei jeder Aussage; „nicht nachgeschlagen“ heißt, dass die Aussage auf Vorwissen beruht und vor einer Umsetzung zu prüfen ist.

| Weg | Befund | Quelle | Bewertung für Tagwerk |
|---|---|---|---|
| **FinanceKit (Apple)** | Verfügbar in den USA (ab iOS 17.4: Apple Card, Apple Cash, Savings) und im Vereinigten Königreich (ab iOS 18.4, über Open Banking). Deutschland und die EU werden nicht genannt. Die App muss in der Kategorie „Finanzen“ über den App Store in den USA oder im Vereinigten Königreich vertrieben werden. Nötig sind eine verwaltete Berechtigung auf Antrag, vergeben je Bundle-ID, und laut Framework-Dokumentation ein Entwicklerkonto einer Organisation. | https://developer.apple.com/financekit · https://developer.apple.com/documentation/financekit | Ausgeschlossen, aus drei voneinander unabhängigen Gründen: Region, Vertrieb über den App Store, Personal Team. |
| **FinTS/HBCI direkt** | Seit dem 1. August 2019 erhalten nur registrierte Produkte Zugang. Die Registrierung läuft über ein Formular bei der Deutschen Kreditwirtschaft; die Nummer kommt in der Regel nach 10–15 Werktagen und wird bei jedem Dialog übermittelt. Dass die Registrierung kostenlos ist, sagt nur ein Bankhinweis, nicht die Registrierungsseite selbst. | https://www.fints.org/de/hersteller/produktregistrierung | Technisch möglich, aber teuer: eigenes Protokoll samt TAN-Verfahren, Unterschiede je Bank, Zugangsdaten der Bank in der App. Eine gepflegte Swift-Bibliothek ist mir nicht bekannt (nicht systematisch geprüft). Nicht empfohlen. |
| **PSD2-Schnittstellen direkt** | Zugriff als Kontoinformationsdienst setzt eine Registrierung bei der BaFin (§ 34 ZAG) und ein eIDAS-Zertifikat voraus (nicht nachgeschlagen). Ein einzelner Blogbeitrag nennt 2.000–10.000 € im Jahr für das Zertifikat; der Autor betreibt einen Konkurrenzdienst. | https://dev.to/johnfrandsen/gocardless-bank-account-data-alternatives-what-to-use-when-signups-are-disabled-326d | Für eine private App ausgeschlossen. |
| **Aggregator: GoCardless Bank Account Data (früher Nordigen)** | „New signups for Bank Account Data are currently disabled.“ | https://bankaccountdata.gocardless.com/new-signups-disabled | Der bisher übliche kostenlose Weg steht neuen Nutzern nicht offen. |
| **Aggregator: finAPI** | Preisseite: Basislizenz bis 200 Nutzer 60 € im Monat (nur Privatkonten), Webform 49 € im Monat, netto. Ob ein Vertrag mit einer Privatperson möglich ist, ist ungeprüft. | https://www.finapi.io/en/prices/ | Laufende Kosten von über 100 € im Monat für einen Nutzer; unverhältnismäßig. |
| **Aggregator: Enable Banking** | Preis nach Volumen auf Anfrage; Produktivzugang setzt einen Vertrag und eine Unternehmensprüfung (KYB) voraus. | https://enablebanking.com/docs/faq | Für eine Privatperson voraussichtlich nicht zugänglich. |
| **Dateiimport (CSV, CAMT)** | Banken bieten Umsatzexporte an. CSV ist je Bank verschieden (Trennzeichen, Zeichensatz, Kopfzeilen, Datums- und Zahlenformat). CAMT.053 ist ein einheitliches XML-Format (ISO 20022); welche Privatkundenbanken es anbieten, ist ungeprüft. | – (nicht nachgeschlagen) | Der einzige realistische Weg zu Einzelbuchungen. Kostet eine Spaltenzuordnung je Bank und Dublettenerkennung; bleibt ein Handgriff je Monat. Stufe 2. |

Jeder Aggregator verlangt außerdem ein Client-Geheimnis, das nicht in einer App liegen darf, also einen eigenen Server. Tagwerk hat keinen.

**Folgerung:** Eine Bankanbindung ist für diese App derzeit nicht mit vertretbarem Aufwand zu haben. Der Entwurf plant ohne sie (FM4a) und richtet den ersten Ausbau so aus, dass er ohne Einzelbuchungen nützlich ist (FM1b).

## 5. Lohnt sich das Modul?

Bewertung je Teil; Aufwand als grobe Schätzung in Strängen, nicht gemessen.

| Teil | Nutzen | Bauaufwand | Pflegeaufwand für den Besitzer | Urteil |
|---|---|---|---|---|
| Rechner | hoch bei jeder Einzelentscheidung; ersetzt Tabellen und Web-Rechner mit unklaren Annahmen | gering (reine Formeln, zustandslos) | keiner | lohnt sich |
| Wiederkehrende Posten und Prognose | hoch: beantwortet „Reicht es für X im Sommer?“ | mittel | gering: Posten ändern sich wenige Male im Jahr; Kontostände einmal im Monat | lohnt sich |
| Konten und Vermögen | mittel: Überblick, Ausgangswert der Prognose | gering | gering (monatlich) | lohnt sich als Teil der Prognose |
| Haushaltsbuch mit Einzelbuchungen, Kategorien, Budgets | hoch, aber nur bei lückenloser Erfassung | hoch (Erfassung, Import, Kategorien, Regeln, Auswertung) | hoch ohne Bankanbindung: tägliches Eintippen oder monatlicher Import mit Nacharbeit | nicht im ersten Ausbau; nur bauen, wenn der Besitzer nach einigen Wochen mit Stufe 1 Einzelbuchungen vermisst |
| Bankanbindung | hoch | sehr hoch, dazu laufende Kosten | – | nein (Abschnitt 4) |

Gegen das Modul spricht: Tagwerk hat schon rund 500 Quelldateien in der App und über 50 Modelle. Jeder neue Bereich verlängert Builds und UI-Tests, die auf fünf macOS-Jobs begrenzt sind, und vergrößert die Fläche für Audits (Kontrast, große Schrift). Spezialisierte Apps mit Bankanbindung leisten beim Haushaltsbuch mehr, als Tagwerk je leisten kann. Der Entwurf beschränkt sich deshalb auf das, was ohne Bankdaten trägt, und hält das Modul so getrennt, dass es den Rest nicht belastet (Abschnitt 6).

## 6. Architektur und Modulgrenze (FM12b)

```
app/Packages/TagwerkFinance/          reine Rechenlogik, nur Foundation, Tests auf macOS
    Sources/TagwerkFinance/
        Money.swift                   Betrag in Cent, Rundung
        MoneyEntry.swift              Lesen getippter Beträge und Sätze nach Sprache
        FinanceDay.swift              Tag und Monat ohne Kalenderobjekt
        FinanceRecurrence.swift       Fälligkeiten eines wiederkehrenden Postens
        CashflowForecast.swift        Monatsreihe, Schätzband, Warnmonat, „Frei bis Monatsende“
        VariableSpendingEstimate.swift Vorschlag für die variablen Ausgaben aus zwei Ständen
        SavingsGoal.swift             nötige Monatsrate, Stand
        SavingsPlan.swift             Endwert, Dynamik, Kosten, Kaufkraft
        Loan.swift                    Annuität, Tilgungsplan, Restschuld
        InvestmentAppraisal.swift     Kapitalwert, interner Zinsfuß, Amortisation
        PurchasingPower.swift         Kaufkraft
        CapitalGainsTax.swift         vereinfachter Abzug (FM8b)
    Tests/TagwerkFinanceTests/        Referenzwerte aus Abschnitt 8

app/Tagwerk/Finance/                  Modelle, Store, Seiten, Sperre, Demo-Daten
```

Regeln der Grenze:

1. `TagwerkFinance` hängt von keinem anderen Package ab, auch nicht von `TagwerkCore`. Es kennt weder SwiftData noch SwiftUI noch Texte der Oberfläche. Tage werden als `(Jahr, Monat, Tag)` in einem eigenen kleinen Typ geführt; die App wandelt vom Tagesschlüssel um.
2. Nur das App-Ziel bindet `TagwerkFinance`. Widget, Share-Erweiterung und Watch binden es nicht.
3. Außerhalb von `app/Tagwerk/Finance/` berührt das Modul nur die in Abschnitt 11 genannten Dateien, jeweils mit wenigen Zeilen.
4. Kein Code außerhalb des Ordners liest Finanzmodelle. Ein Test prüft, dass die Werkzeuge des Assistenten und der Widget-Schnappschuss keinen Finanztyp erwähnen (Quelltext-Prüfung nach dem Muster der vorhandenen Abdeckungstests).

Begründung für das eigene Package statt weiterer Dateien in `TagwerkCore`: Die Rechenlogik ist fachfremd, `TagwerkCore` wird von drei weiteren Zielen gebunden, und eine Grenze, die der Compiler durchsetzt, hält das Modul entfernbar. Kosten: ein Eintrag in `project.yml`, eine Zeile in `PACKAGE_TEST_PLATFORM` (`TagwerkFinance macos`), ein weiterer Paket-Testlauf von wenigen Sekunden. `scripts/sync-strings.sh` (Schleife über `app/Packages/*`, überspringt Packages ohne Katalog), `scripts/clean-test-env.sh`, die Paket-Stufe von `app/test-all.sh` (Schleife über `Packages/*`) und die Cache-Schlüssel der CI (`app/Packages/*/Package.swift`) erfassen Packages über ein Muster und brauchen keine Änderung (im Quelltext nachgelesen, nicht ausgeführt). `TagwerkFinance` enthält keine Texte der Oberfläche und deshalb keinen String-Katalog.

Verworfen: ein zweiter SwiftData-Container nur für Finanzen (FM12c). Er brächte strengeren Dateischutz und sauberes Löschen, kostet aber eine zweite Quelle für Sicherung, Wiederherstellung und den Abdeckungstest. Der Schutz gegen fremde Blicke entsteht in beiden Varianten durch die Sperre der Oberfläche, wie bei den Notizen.

## 7. Datenmodell (Skizze, erster Ausbau)

Lokal in SwiftData. Beträge werden als ganze Cent gespeichert, nie als Gleitkommazahl: im Modell als `Int` (auf allen Zielgeräten 64 Bit, wie in den vorhandenen Modellen), im Rechenkern als `Int64` in `Money`. Tagesschlüssel sind Zeichenketten „JJJJ-MM-TT“ wie in den vorhandenen Modellen. Alle Felder haben Standardwerte; es gibt keine Beziehungen und nichts Eindeutiges.

**`FinanceAccountRecord`** (ein Konto oder ein Vermögenswert)

| Feld | Typ | Bedeutung |
|---|---|---|
| `id` | UUID | Schlüssel |
| `name` | String | „Girokonto“, „Tagesgeld“, „Depot“ |
| `kind` | String | `checking`, `savings`, `cash`, `securities`, `liability`, `other` |
| `countsAsLiquid` | Bool | geht in den Startwert der Prognose ein; Standard an für `checking`, `savings`, `cash` |
| `sortIndex` | Int | Reihenfolge |
| `isArchived` | Bool | aufgelöst, bleibt im Verlauf |
| `note` | String | Freitext |

Nicht gespeichert: IBAN, Kontonummer, Bankname als eigenes Feld, Zugangsdaten.

**`FinanceBalanceRecord`** (ein Stand eines Kontos an einem Tag)

| Feld | Typ | Bedeutung |
|---|---|---|
| `id` | UUID | Schlüssel |
| `accountID` | UUID | Konto |
| `day` | Tagesschlüssel | „JJJJ-MM-TT“, höchstens ein Stand je Konto und Tag |
| `amountCents` | Int | Stand; bei `liability` negativ |

**`FinanceRecurringRecord`** (ein wiederkehrender Posten; FM5b)

| Feld | Typ | Bedeutung |
|---|---|---|
| `id` | UUID | Schlüssel |
| `title` | String | „Miete“, „Gehalt“ |
| `direction` | String | `income`, `expense`, `saving` (Abfluss vom liquiden Geld in ein nicht liquides Konto) |
| `amountCents` | Int | Betrag je Fälligkeit, immer positiv |
| `intervalMonths` | Int | 1, 3, 6 oder 12; frei wählbar von 1 bis 24 |
| `anchorDay` | Tagesschlüssel | eine bekannte Fälligkeit; alle weiteren liegen im Abstand von `intervalMonths` davor und danach |
| `endDay` | Tagesschlüssel? | letzte mögliche Fälligkeit (Vertragsende) |
| `adjustBasisPointsPerYear` | Int? | jährliche Anpassung in Hundertstel Prozent, z. B. 200 = 2 % |
| `category` | String | fester Schlüssel aus einer kurzen Liste (Wohnen, Mobilität, Versicherung, Abo, Einkommen, Sparen, Sonstiges) |
| `cancelByDay` | Tagesschlüssel? | „Kündigen bis“ (für die Aufgabe, FM11b) |
| `cancelTaskKey` | String? | Schlüssel der daraus angelegten Aufgabe (`TaskID.key`); der Verweis liegt beim Posten, `LocalTask` bleibt unverändert |
| `goalID` | UUID? | nur bei `saving`: das Sparziel, dem die Rate zugeordnet ist (Abschnitt 8.4) |
| `isPaused` | Bool | zählt nicht in der Prognose |
| `note` | String | Freitext |

**`FinancePlannedItemRecord`** (ein geplanter Einmalposten): `id`, `title`, `direction` (`income`, `expense`), `amountCents`, `day`, `isIncluded` (Schalter „in der Prognose mitrechnen“, das einfache Was-wäre-wenn), `note`.

**`FinanceGoalRecord`** (ein Sparziel): `id`, `title`, `targetCents`, `targetDay`, `savedCents` (von Hand) oder `accountID` (der letzte Stand dieses Kontos zählt als gespart), `createdAt`.

**`FinanceCalculationRecord`** (eine gespeicherte Rechnung): `id`, `kind` (`savingsPlan`, `savingsGoal`, `loan`, `investment`, `purchasingPower`), `title`, `parameters` (JSON der Eingaben, mit Versionsnummer), `createdAt`. Ergebnisse werden nicht gespeichert, sondern neu gerechnet.

**`AppSettings`** (neue Felder, alle mit Standardwert):

| Feld | Standard | Bedeutung |
|---|---|---|
| `financeEnabled` | aus | Schalter des Moduls (FM2a) |
| `financeIntroShown` | aus | das Blatt beim ersten Einschalten wurde gezeigt |
| `financeEncryptionPromptShown` | aus | die Nachfrage zur Verschlüsselung der Sicherung wurde gestellt (Zusatz 1) |
| `financeLockEnabled` | an | „Finanzen mit Face ID schützen“ (FM9b); wirkt nur mit Gerätecode |
| `financeInBackup` | an | Finanzdaten in die verschlüsselte Sicherung aufnehmen (FM10b) |
| `financeVariableSpendingCents` | 0 | geschätzte variable Ausgaben je Monat |
| `financeVariableMarginPercent` | 15 | Spanne der Schätzung in Prozent (Setzung) |
| `financeBufferCents` | 0 | Mindestpuffer |
| `financeCancelTaskOffered`, `financeBalanceTaskOffered` | an | die zwei Arten von Aufgaben (FM11b), einzeln abschaltbar |
| `financeBalanceTaskKey` | leer | Schlüssel der Aufgabe „Kontostände eintragen“ |
| `financeTaxRateMilliPercent` | 26375 | Steuersatz in Tausendstel Prozent (26,375 %) |
| `financeTaxAllowanceCents` | 100000 | noch freier Sparer-Pauschbetrag (1.000 €, Einzelveranlagung) |
| `financeTaxPartialExemptionPercent` | 30 | Teilfreistellung (0, 15 oder 30) |
| `financeTaxValuesDayKey` | leer | Tag der letzten Änderung der Steuerwerte; leer heißt „Startwerte, Rechtsstand 2026“ |

Die Beträge und Steuerwerte unter den Einstellungen sind selbst Finanzdaten. In der Sicherung stehen deshalb alle Felder dieser Tabelle nicht bei den übrigen Einstellungen, sondern im Finanzteil, der nur in einer verschlüsselten Datei enthalten ist (Abschnitt 10).

**Stufe 2, nicht Teil dieser Runde:** `FinanceTransactionRecord`, `FinanceCategoryRecord`, `FinanceBudgetRecord`, `FinanceImportProfileRecord`.

## 8. Rechenkern

### 8.1 Zahlen, Rundung, Grenzen

- **Geldbeträge** sind `Decimal` im Rechenkern und ganze Cent in der Datenbank. `Double` ist für Geldbeträge verboten.
- **Sätze und Faktoren** (Zins, Rendite, Inflation) sind `Decimal` aus der Eingabe. Wo eine nicht ganzzahlige Potenz nötig ist (Monatsfaktor aus Jahresrendite, interner Zinsfuß), wird genau dieser Faktor in `Double` gerechnet und danach als `Decimal` weiterverwendet. Der Fehler liegt bei Beträgen bis 100 Mio. € weit unter einem Cent; die Tests prüfen Ergebnisse auf den Cent.
- **Rundung:** kaufmännisch auf zwei Stellen (ab 5 von der Null weg, `NSDecimalNumber.RoundingMode.plain`). Gerundet wird nur an festgelegten Stellen: jeder Zinsbetrag einer Periode im Tilgungsplan, jede Rate, jedes ausgegebene Ergebnis. Zwischenergebnisse bleiben ungerundet.
- **Zeit:** Die Rechner arbeiten mit ganzen Monaten. Tagesgenaue Zinsen (30/360, act/365) gibt es nicht; echte Bankpläne können deshalb um Cent bis wenige Euro abweichen. Der Hinweis steht am Ergebnis.
- **Grenzen der Eingabe:** Beträge 0,01 € bis 100.000.000 €; Laufzeit 1 bis 600 Monate; Sätze −10 % bis +30 % im Jahr; Satz 0 ist überall ein eigener Fall (keine Division durch null). Außerhalb der Grenzen rechnet der Rechner nicht und nennt die Grenze.
- **Eingabe:** eigene Betragseingabe auf `Decimal` mit Komma oder Punkt nach Sprache; die vorhandene `NumberEntry` liest `Double` und wird nicht benutzt.

### 8.2 Fälligkeiten wiederkehrender Posten (deterministisch)

Größen: Ankertag a, Abstand k Monate, Ende e (optional), Betrachtungsmonat M.

- Ein Posten ist in M fällig, wenn (Monatsabstand zwischen M und dem Monat von a) durch k teilbar ist und der Fälligkeitstag nicht nach e liegt.
- Fälligkeitstag in M: der Tag von a; gibt es ihn in M nicht (31. im Februar), der letzte Tag von M.
- Betrag in M mit jährlicher Anpassung g: B(M) = B₀ · (1 + g)ʲ, gerundet auf Cent; j = Zahl der vollen Jahre zwischen a und der Fälligkeit, nie negativ.

### 8.3 Cashflow-Prognose (FM6b)

Größen:

- L₀ = Summe der letzten Stände aller Konten mit „zählt als liquide“
- E(m), F(m), S(m) = Summen der in Monat m fälligen Einnahmen, Ausgaben und Sparraten (Abschnitt 8.2)
- P(m) = Saldo der eingeschalteten Einmalposten in Monat m (Einnahmen positiv)
- V = geschätzte variable Ausgaben je Monat (Eingabe)
- δ = Spanne der Schätzung als Anteil (Eingabe, Startwert 0,15; eine Setzung)
- W(m) = Summe der bis einschließlich Monat m abgezogenen variablen Ausgaben
- Puffer = Mindestbetrag, der nicht unterschritten werden soll (Eingabe)

Rechnung für m = 1 … 12. m = 1 ist der Rest des laufenden Monats ab morgen: Es zählen nur Posten, deren Fälligkeitstag nach heute liegt (was heute fällig ist, gilt als gebucht und steckt im Kontostand), und V wird anteilig abgezogen: V₁ = V · (Tage des Monats − heutiger Tag) ÷ Tage des Monats, auf Cent gerundet.

- Mitte: L(m) = L(m−1) + E(m) − F(m) − S(m) + P(m) − V (im ersten Monat V₁)
- Unten: U(m) = L(m) − δ · W(m)
- Oben: O(m) = L(m) + δ · W(m)
- Warnmonat: der erste Monat mit U(m) < Puffer
- „Frei bis Monatsende“ (FM3c): L₀ minus alle bis Monatsende fälligen Ausgaben, Sparraten und eingeschalteten Einmalausgaben minus Puffer. Einnahmen, die bis Monatsende noch erwartet werden, zählen nicht mit (was noch nicht da ist, ist nicht frei) und stehen als eigene Zeile darunter. V wird nicht abgezogen; die Zahl sagt, was für variable Ausgaben übrig ist.

Was ist was:

| Größe | Art |
|---|---|
| Fälligkeiten und Beträge wiederkehrender Posten, Einmalposten | gerechnet aus den Eingaben (deterministisch) |
| L₀ | Messwert, so alt wie der älteste eingetragene Kontostand; das Alter steht an der Zahl |
| V, δ | Schätzung des Besitzers; δ ist eine Setzung dieses Entwurfs, kein statistisches Maß. Das Band ist kein Vertrauensintervall und trägt in der App überall die Beschriftung „Spanne der Schätzung“ oder „≈ geschätzt“. |
| jährliche Anpassung g | Annahme |
| nicht liquide Konten (Depot) | gehen nicht in die Prognose ein; kein Kursverlauf wird fortgeschrieben |

Nicht abgebildet: Zinsen auf Guthaben, Dispozinsen, Buchungstag abweichend vom Fälligkeitstag, Wochenend-Verschiebung.

Präzisierung gegenüber der ersten Fassung: Das Band wächst mit den tatsächlich abgezogenen variablen Ausgaben W(m) statt mit δ · V · m. Für volle Monate ist das dasselbe; im angebrochenen ersten Monat wird das Band nicht breiter, als der anteilige Abzug rechtfertigt.

**Vorschlag für V aus zwei Ständen** (Gegenmaßnahme zum Risiko „variable Ausgaben zu niedrig geschätzt“, Abschnitt 14): Liegen für zwei Tage d₁ < d₂ mit mindestens 21 Tagen Abstand Stände aller liquiden Konten vor, ist der eingetretene Rest V_ist = L(d₁) + E − F − S + P − L(d₂), mit den Summen der Posten, die nach d₁ und bis einschließlich d₂ fällig waren. Der Vorschlag je Monat ist V_ist ÷ (Tage zwischen d₁ und d₂) · 30, auf ganze Euro gerundet und nie negativ. Er wird als „≈ aus deinen Ständen“ angezeigt und nur auf Tipp übernommen.

### 8.4 Sparziel im Bereich „Planung“

Ziel Z, bisher gespart G, verbleibende volle Monate n bis zum Zieltag:

- nötige Monatsrate ohne Zinsen: R = (Z − G) ÷ n, auf Cent aufgerundet; für n = 0 ist das Ziel fällig
- Stand: „im Plan“, wenn die Summe der dem Ziel zugeordneten Sparraten je Monat (Posten mit `goalID`, längere Rhythmen anteilig, pausierte nicht) ≥ R ist, sonst „Lücke von … je Monat“

Zinsen bleiben hier bewusst weg (kurze Zeiträume, einfache Aussage); der Rechner „Sparziel“ rechnet mit Rendite.

### 8.5 Rechner „Sparplan“ (Endwert)

Größen: K₀ Startkapital, R Monatsrate, r Jahresrendite (effektiv), n Jahre, N = 12 · n Monate, g jährliche Erhöhung der Rate (Dynamik), k laufende Kosten im Jahr als Anteil, π Inflation im Jahr.

- Rendite nach Kosten: r′ = (1 + r) · (1 − k) − 1
- Monatsfaktor: q = (1 + r′) hoch (1 ÷ 12)
- Endwert ohne Dynamik, Rate am Monatsende: FV = K₀ · qᴺ + R · (qᴺ − 1) ÷ (q − 1)
- Rate am Monatsanfang: der zweite Summand mal q
- für r′ = 0: FV = K₀ + R · N
- mit Dynamik: Rate im Jahr j ist Rⱼ = R · (1 + g)ʲ⁻¹; Jahresendwert der zwölf Raten s = (q¹² − 1) ÷ (q − 1); FV = K₀ · (1 + r′)ⁿ + Summe über j = 1 … n von Rⱼ · s · (1 + r′)ⁿ⁻ʲ
- Einzahlungen: K₀ + Summe aller Raten; Ertrag = FV − Einzahlungen
- Kaufkraft heute: FV_real = FV ÷ (1 + π)ⁿ; reale Rendite: (1 + r′) ÷ (1 + π) − 1

Referenzwerte für die Tests:

| Fall | Ergebnis |
|---|---|
| K₀ = 10.000 €, R = 0, r = 5 %, n = 10 | 16.288,95 € |
| K₀ = 0, R = 200 €, r = 6 %, n = 20, Rate am Monatsende | 90.687,73 € (Einzahlungen 48.000,00 €) |
| derselbe Fall, Rate am Monatsanfang | 91.129,15 € |
| derselbe Fall (Monatsende) mit g = 2 % | 106.081,37 € (Einzahlungen 58.313,69 €) |
| derselbe Fall (Monatsende, ohne Dynamik), π = 2 % | Kaufkraft 61.030,24 €; reale Rendite 3,9216 % |

Grenzen: Eine feste Rendite über Jahrzehnte gibt es am Kapitalmarkt nicht; das Ergebnis ist die Folge der Annahme r, keine Erwartung. Schwankungen, Reihenfolge der Renditen und Steuern während der Laufzeit sind nicht abgebildet.

### 8.6 Rechner „Sparziel“

Größen wie 8.5, dazu Zielbetrag Z.

- nötige Monatsrate (Monatsende): R = (Z − K₀ · qᴺ) · (q − 1) ÷ (qᴺ − 1); für r′ = 0: R = (Z − K₀) ÷ N
- nötige Dauer bei gegebener Rate: N = ln((Z · (q − 1) + R) ÷ (K₀ · (q − 1) + R)) ÷ ln q, aufgerundet auf ganze Monate
- Ist K₀ · qᴺ ≥ Z, lautet das Ergebnis „Ziel ohne weitere Raten erreicht“.

Referenzwert: Z = 15.000 €, K₀ = 3.000 €, 36 Monate, r = 2 % → R = 318,84 €; mit r = 0 → 333,33 € (aufgerundet 333,34 € in 8.4).

### 8.7 Rechner „Darlehen“ (Annuitätendarlehen, Tilgungsplan)

Größen: S Darlehensbetrag, p Sollzins im Jahr (nominal), i = p ÷ 12 Monatszins, q = 1 + i, N Laufzeit in Monaten oder t₀ anfängliche Tilgung im Jahr, A Monatsrate.

- Rate bei gegebener Laufzeit: A = S · i · qᴺ ÷ (qᴺ − 1); für p = 0: A = S ÷ N
- Rate bei gegebener anfänglicher Tilgung: A = S · (p + t₀) ÷ 12
- Plan für Monat k: Zinsₖ = gerundet(Restₖ₋₁ · i); Tilgungₖ = A − Zinsₖ; Restₖ = Restₖ₋₁ − Tilgungₖ
- letzte Rate: Tilgung = Rest, Rate = Rest + Zins (gleicht die Rundung aus)
- Sondertilgung: ein Betrag je Jahr in einem gewählten Monat, verringert den Rest direkt
- Restschuld nach N Monaten ohne Rundung: Rest = S · qᴺ − A · (qᴺ − 1) ÷ i (nur zur Gegenprobe; maßgeblich ist der gerundete Plan)
- Laufzeit bis zur vollständigen Tilgung: N = ln(A ÷ (A − S · i)) ÷ ln q; ist A ≤ S · i, wird das Darlehen nie getilgt und der Rechner sagt das.

Referenzwerte:

| Fall | Ergebnis |
|---|---|
| S = 20.000 €, p = 5 %, N = 60 | A = 377,42 €; Monat 1: Zins 83,33 €, Tilgung 294,09 €, Rest 19.705,91 €; letzte Rate 377,74 €; Zinsen gesamt 2.645,52 € |
| S = 300.000 €, p = 3,6 %, t₀ = 2 % | A = 1.400,00 €; Rest nach 120 Monaten 227.907,12 € (geschlossene Formel 227.907,14 €); Zinsen in 10 Jahren 95.907,12 €; volle Tilgung nach 344 Monaten |

Grenzen: Sollzins, nicht effektiver Jahreszins; keine Gebühren, kein Disagio, keine Bereitstellungszinsen, keine tagesgenaue Verzinsung. Der effektive Jahreszins nach Preisangabenverordnung wird nicht berechnet.

### 8.8 Rechner „Investition“ (Kapitalwert, interner Zinsfuß, Amortisation)

Für Anschaffungen, die sich über Jahre auszahlen sollen (Balkonkraftwerk, Wärmepumpe, Weiterbildung). Größen: Zahlungsreihe Z₀ … Z_T in Jahren (Z₀ ist die Anschaffung, negativ), Kalkulationszins i (die Rendite der Alternative, auf die verzichtet wird).

- Kapitalwert: C₀ = Summe über t = 0 … T von Zₜ ÷ (1 + i)ᵗ. Positiv heißt: besser als die Alternative mit Zins i.
- Interner Zinsfuß: der Zins i*, bei dem C₀ = 0 ist. Gesucht per Intervallhalbierung zwischen −99 % und +1.000 % bis auf 0,00001 Prozentpunkte. Ausgegeben wird er nur, wenn die Reihe genau einen Vorzeichenwechsel hat; sonst ist er nicht eindeutig, und der Rechner zeigt stattdessen nur den Kapitalwert.
- Amortisation statisch: der Zeitpunkt, an dem die aufsummierten Zahlungen null erreichen, innerhalb des Jahres linear verteilt.
- Amortisation dynamisch: dasselbe mit abgezinsten Zahlungen.
- Vereinfachte Eingabe: Anschaffung, gleichbleibender Jahresüberschuss, Dauer, Restwert; die Reihe wird daraus gebildet und lässt sich je Jahr überschreiben.

Referenzwerte: Reihe −10.000, +3.000, +3.000, +3.000, +3.000; i = 4 % → Kapitalwert 889,69 €; interner Zinsfuß 7,7138 %; Amortisation statisch 3,33 Jahre, dynamisch 3,65 Jahre.

Grenzen: Der interne Zinsfuß unterstellt, dass Rückflüsse zum selben Zins wieder angelegt werden; zwei Vorhaben unterschiedlicher Größe oder Dauer lassen sich damit nicht verlässlich reihen, dafür ist der Kapitalwert da. Die Amortisationsdauer sagt nichts über die Zeit danach. Alle Zahlungen sind Annahmen des Besitzers.

### 8.9 Rechner „Kaufkraft“

- Wert von heute in n Jahren: W = B ÷ (1 + π)ⁿ
- nötiger Betrag in n Jahren für die Kaufkraft von heute: B · (1 + π)ⁿ

Referenzwert: 1.000 € bei π = 2 % über 20 Jahre → Kaufkraft 672,97 €.

### 8.10 Steuer, vereinfacht (FM8b)

Nur im Rechner „Sparplan“, als Schalter „Steuer beim Verkauf am Ende abziehen“ (Standard: aus). Größen: Gewinn G = Endwert − Einzahlungen, Teilfreistellung TF (0 %, 15 % oder 30 %), noch freier Sparer-Pauschbetrag F, Satz s.

- Steuer = das Größere von 0 und (G · (1 − TF) − F), mal s
- Startwerte, Rechtsstand 2026: s = 25 % · 1,055 = 26,375 % (Abgeltungsteuer mit Solidaritätszuschlag, ohne Kirchensteuer), F = 1.000 € (Einzelveranlagung; wer zusammen veranlagt wird, trägt 2.000 € selbst ein), TF = 30 % für Aktienfonds. Die Werte sind in den Einstellungen des Moduls änderbar und tragen ihr Datum.

Referenzwert: G = 20.000 €, TF = 30 %, F = 1.000 € → 3.428,75 €.

Ausdrücklich nicht abgebildet: Vorabpauschale während der Laufzeit (der Basiszins wird jedes Jahr neu festgesetzt, 2026: 3,20 %), Kirchensteuer, Günstigerprüfung, Verlustverrechnung, ausländische Quellensteuer, künftige Rechtsänderungen. Der Abzug ist eine Näherung nach oben oder unten, je nach Fall; der Text am Ergebnis sagt das. Quelle zum Basiszins: https://www.haufe.de/steuern/finanzverwaltung/18-abs-4-invstg-basiszins-zur-berechnung-der-vorabpauschale_164_481896.html (Sekundärquelle, nicht Teil der Prüfung unten).

**Prüfung am Gesetzeswortlaut (Strang S1, Task 1.7, abgerufen am 12.12.2026 auf gesetze-im-internet.de; kein Wert weicht ab):**

| Wert | Fundstelle und Wortlaut | Befund |
|---|---|---|
| Steuersatz 25 % | § 32d Abs. 1 Satz 1 EStG (https://www.gesetze-im-internet.de/estg/__32d.html): „Die Einkommensteuer für Einkünfte aus Kapitalvermögen, die nicht unter § 20 Absatz 8 fallen, beträgt 25 Prozent.“ Satz 3: Bei Kirchensteuerpflicht ermäßigt sich die Steuer um 25 % der Kirchensteuer. | stimmt; Kirchensteuer bleibt außen vor (FM8b) |
| Solidaritätszuschlag 5,5 % | § 4 Satz 1 SolZG 1995 (https://www.gesetze-im-internet.de/solzg_1995/__4.html): „Der Solidaritätszuschlag beträgt 5,5 Prozent der Bemessungsgrundlage.“ § 3 Abs. 1 Nr. 5 (https://www.gesetze-im-internet.de/solzg_1995/__3.html): Bemessungsgrundlage ist bei Kapitalertragsteuer „die ab 1. Januar 1998 zu erhebende Kapitalertragsteuer“. | stimmt: 25 % × 1,055 = 26,375 % |
| Freigrenze des SolZG | § 3 Abs. 3 Satz 1 SolZG nennt 20.350 € (40.700 € bei Splitting) nur für die Bemessungsgrundlage nach Absatz 1 Nummer 1 und 2 (veranlagte Einkommensteuer). Nummer 5 (Kapitalertragsteuerabzug) steht nicht darin; Satz 2: Auf die Einkommensteuer nach § 32d Abs. 3 und 4 EStG „ist der Solidaritätszuschlag ungeachtet des Satzes 1 zu erheben“, § 4 Satz 4: „ungeachtet des Satzes 2 5,5 Prozent“. | Freigrenze und Milderungszone greifen bei der Abgeltungsteuer nicht. Der Wortlaut sagt das für den Abzug nach Nr. 5 nicht ausdrücklich, es folgt aus der Beschränkung des Absatzes 3 auf Nr. 1 und 2; für die Veranlagung nach § 32d Abs. 3 und 4 EStG steht es ausdrücklich da. |
| Sparer-Pauschbetrag | § 20 Abs. 9 Sätze 1 und 2 EStG (https://www.gesetze-im-internet.de/estg/__20.html): „… ein Betrag von 1 000 Euro abzuziehen (Sparer-Pauschbetrag)“; „Ehegatten, die zusammen veranlagt werden, wird ein gemeinsamer Sparer-Pauschbetrag von 2 000 Euro gewährt.“ | stimmt (1.000 € / 2.000 €) |
| Teilfreistellung | § 20 Abs. 1 Satz 1 InvStG (https://www.gesetze-im-internet.de/invstg_2018/__20.html): „Steuerfrei sind bei Aktienfonds 30 Prozent der Erträge (Aktienteilfreistellung).“ Abs. 2: „Bei Mischfonds ist die Hälfte der für Aktienfonds geltenden Aktienteilfreistellung anzusetzen“ (= 15 %, der Satz steht nicht im Text). | stimmt für Privatanleger (30 % / 15 %); die App bietet 0, 15 und 30 % |

Grenzen der Prüfung: Die abgerufenen Seiten tragen im Text keinen „Stand“; die Prüfung belegt den Wortlaut am Abrufdatum, nicht eine bestimmte Fassung. Nicht angeboten werden Immobilienfonds (60 %, Auslands-Immobilienfonds 80 %, § 20 Abs. 3 InvStG) und die höheren Sätze für Betriebsvermögen (60 %) und Körperschaften (80 %, § 20 Abs. 1 Sätze 2 und 3 InvStG); wer solche Anteile hält, kann die Teilfreistellung mit den angebotenen Stufen nicht abbilden. Die Voraussetzungen der Fondsarten (Aktienfonds: fortlaufend mehr als 50 % Kapitalbeteiligungen, Mischfonds: mindestens 25 %, § 2 Abs. 6 und 7 InvStG) prüft die App nicht. Die Fußnote zu § 20 Abs. 6 Satz 4 EStG verweist auf einen Beschluss des Bundesverfassungsgerichts zur Verlustverrechnung von Aktienverlusten; sie liegt außerhalb dieses Abzugs (keine Verlustverrechnung) und wurde nicht weiter geprüft.

## 9. Funktionsumfang

1. **Einschalten:** Einstellungen › Finanzen › „Finanzen verwenden“. Beim ersten Einschalten ein Blatt mit drei Aussagen: bleibt auf dem iPhone, für die KI unsichtbar, mit Face ID geschützt. Ist die Verschlüsselung der Sicherung aus, folgt einmal die Frage „Sicherung verschlüsseln?“ mit dem Satz „Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert.“ und den Antworten „Verschlüsselung einrichten“ (öffnet Einstellungen › Datensicherung › Verschlüsselung) und „Nicht jetzt“. Die Frage kommt nach jeder der beiden Antworten nicht wieder.
2. **Einstieg:** Zeile „Finanzen“ am Kopf von „Aufgaben“. Der Untertitel zeigt nie Beträge: „Gesperrt“, solange die Sperre zu ist, sonst „Stände vom 1. Dez.“ oder „Konten anlegen“.
3. **Übersicht:** Kopf mit „Frei bis Monatsende“, Vermögen und Prognose-Linie; darunter Abschnitte Konten, Wiederkehrend, Geplant, Sparziele, Rechner.
4. **Konten:** anlegen, Stand eintragen (ein Blatt, alle Konten untereinander), Verlauf je Konto.
5. **Wiederkehrende Posten:** Liste nach Einnahmen, Fixkosten, Sparen; Summe je Monat (jährliche Posten anteilig) und nächste Fälligkeiten.
6. **Geplante Posten:** Einmalposten mit Datum und dem Schalter „mitrechnen“.
7. **Prognose:** Diagramm über 12 Monate mit Band, Marken für Einmalposten, Warnmonat; darunter dieselben Werte als Tabelle.
8. **Sparziele:** Ziel, Zieltag, nötige Monatsrate, Stand. Die Übersicht zeigt das erste noch nicht erreichte Ziel in der Reihenfolge der Zielseite; sind alle erreicht, zeigt sie das erste Ziel. Erreichte und fällige Ziele tragen den jeweiligen Status statt einer Monatsrate.
9. **Rechner:** fünf Rechner; jede Rechnung lässt sich benennen und speichern.
10. **Ohne eigene Entscheidung:** Löschen mit der vorhandenen Rückgängig-Kapsel; „Alle Finanzdaten löschen“ in den Einstellungen des Moduls; Deutsch und Englisch; ein Treffer „Finanzen“ in der Suche der Einstellungen. Die globale Suche durchsucht keine Finanzdaten.

## 10. Datenschutz

- **Speicherort:** nur die lokale Datenbank der App. Keine iCloud-Synchronisation (die App hat keine).
- **Sicherung (FM10b):** Finanzdaten sind nur in einer verschlüsselten Sicherungsdatei enthalten. Ist die Verschlüsselung aus, lässt die Sicherung sie weg und nennt das in der Abdeckungsansicht (`BackupCoverageView`). Der Sicherungsordner kann in iCloud Drive liegen; eine Klartextdatei mit Kontoständen dort wäre das größte vermeidbare Leck. Dasselbe gilt für die Sicherheitskopien vor einer Wiederherstellung: Auch sie enthalten Finanzdaten nur, wenn sie verschlüsselt geschrieben werden. Beim Wiederherstellen gilt: Enthält die Datei keine Finanzdaten (unverschlüsselt geschrieben, Schalter aus oder älter als das Modul), bleiben die Finanzdaten des Geräts unberührt, nach dem Muster der privaten Notizen; enthält sie welche, ersetzt sie die des Geräts, und die Vergleichsansicht nennt das vorher. Beim ersten Einschalten des Moduls fragt die App einmal, ob die Verschlüsselung eingeschaltet werden soll (Zusatz 1); die Antwort ist freiwillig.
- **Sperre (FM9b):** eigener Schalter „Finanzen mit Face ID schützen“, beim Einschalten des Moduls an. Entsperrt wird über die vorhandene Besitzerprüfung; die Sitzung endet, wenn die App in den Hintergrund geht. Solange gesperrt ist, zeigen die Zeile in „Aufgaben“ und der App-Umschalter keine Beträge. Die Sperre verbirgt Inhalte in der App; sie verschlüsselt die Datenbank nicht zusätzlich. Das entspricht dem Schutz der gesperrten Notizen.
- **KI:** fest aus, ohne Schalter. Kein Werkzeug des Assistenten, keine KI-Planung, keine Vorschläge und keine Übersetzung sehen Finanzdaten. Ausnahme, offen benannt: Eine über FM11b angelegte Aufgabe („Fitnessstudio kündigen“) trägt den Namen des Postens im Titel, nie einen Betrag, und wird wie jede Aufgabe behandelt.
- **Widget, Watch, Mitteilungen, Siri:** keine Finanzdaten.
- **Protokolle:** Beträge und Titel werden nicht ins Systemprotokoll geschrieben.
- **Rechner:** rechnen ohne gespeicherte Daten; gespeicherte Rechnungen fallen unter dieselben Regeln wie alle Finanzdaten.

## 11. Betroffene Bereiche im Code

Neu:

- `app/Packages/TagwerkFinance/` (Package mit Tests)
- `app/Tagwerk/Finance/` (Modelle, `FinanceStore`, Seiten, Betragseingabe, Sperre, Demo-Daten)

Geändert (jeweils wenige Zeilen):

| Datei oder Ordner | Änderung |
|---|---|
| `app/project.yml` | Package eintragen und an das Ziel `Tagwerk` binden; Text von `NSFaceIDUsageDescription` verallgemeinern |
| `app/Tagwerk/Info.plist` | derselbe Text |
| `app/test-all.sh` | `TagwerkFinance macos` in `PACKAGE_TEST_PLATFORM` |
| `app/TagwerkUITests/ui-test-durations.txt`, `nightly-only.txt` | Gewichte der neuen UI-Testklassen, Klassen nur für die Nacht |
| `Tagwerk/Persistence/ModelContainerFactory.swift` | neue Modelle im Schema (FM12b) |
| `Tagwerk/Persistence/AppSettings.swift` | Schalter und Schätzwerte |
| `Tagwerk/Tasks/TasksEntrySection.swift`, `TasksDestination.swift`, `TaskListView.swift` | Zeile und Seiten (FM2a) |
| `Tagwerk/Settings/` (`SettingsDestination`, `SettingsSearchIndex`, `SettingsView`, neue Seite) | Einstellungen des Moduls |
| `Tagwerk/Backup/BackupDTOs.swift`, `BackupCoverage.swift`, `BackupService.swift`, `BackupCoverageView.swift` | Sicherung unter der Bedingung aus FM10 |
| `Tagwerk/Notes/NoteLock.swift`, neu `Tagwerk/Common/DeviceOwnerAuthentication.swift` | Die Besitzerprüfung (`DeviceOwnerAuthenticating` und ihre Umsetzungen) zieht unverändert in eine eigene Datei; `NoteLock` behält sein Verhalten. Finanzen bekommen eine eigene Sitzung (`Finance/FinanceLock.swift`). |
| `Tagwerk/App/TagwerkApp.swift` | die Sitzung der Finanzen endet, wenn die App in den Hintergrund geht |
| `Tagwerk/InfoPlist.xcstrings` | englische Fassung des Berechtigungstexts |
| `Tagwerk/App/AppEnvironment.swift`, `DemoData.swift`, `UITestScreen.swift` | Store, Beispieldaten, Testseiten |
| `Tagwerk/App/AppEnvironment.swift` (Haken `taskList.onCompletedItem`), `App/RootView.swift` | Aufgaben aus Finanzen (FM11b). Der Verweis liegt beim Posten (`cancelTaskKey`) und in den Einstellungen (`financeBalanceTaskKey`); `Persistence/LocalTask.swift` bleibt unverändert, wie bei den Freunden. |
| `Localizable.xcstrings` (App) | Deutsch und Englisch |
| `TagwerkTests/`, `TagwerkUITests/` | Tests und Audits |

Nicht geändert: `TagwerkCore` (auch `AppRoute` und `BackupRules.schemaVersion`), `Persistence/LocalTask.swift`, Widget-, Share- und Watch-Ziele, `NotificationBudget`, `Tagwerk/AI/`, `Tagwerk/Intents/`, `Tagwerk/Search/`.

## 12. Tests

**Rechenkern (`TagwerkFinanceTests`, macOS, ohne Simulator)**

- Jede Formel mit den Referenzwerten aus Abschnitt 8, auf den Cent. Die Werte wurden für diesen Entwurf mit Dezimalarithmetik gerechnet und am 12.12.2026 von der Hauptsitzung unabhängig nachgerechnet (zweiter Rechenweg). Weicht ein Test bei der Umsetzung ab, wird zuerst der Code geprüft; ein Referenzwert wird nur nach einer dritten, unabhängigen Rechnung geändert.
- Sonderfälle: Satz 0, negative Rendite, Laufzeit 1 Monat, Rate deckt die Zinsen nicht, Zahlungsreihe ohne oder mit mehreren Vorzeichenwechseln, Beträge an den Grenzen.
- Eigenschaften statt Einzelwerten: Summe aller Tilgungen = Darlehensbetrag; Restschuld fällt monoton; Kapitalwert beim internen Zinsfuß = 0 (Betrag unter 0,01 €); Endwert steigt mit der Rendite; Rate am Monatsanfang ≥ Rate am Monatsende.
- Fälligkeiten: 31. als Ankertag über Februar und Schaltjahr, Abstand 3, 6, 12, Ende mitten im Zeitraum, Anpassung über den Jahreswechsel, Anker in der Zukunft.
- Prognose: leerer Bestand, nur Einmalposten, Warnmonat, ausgeschalteter Posten, anteiliger erster Monat.
- Rundung: Halbe-Cent-Fälle in beide Richtungen, negative Beträge.

**App (`TagwerkTests`)**

- Store, Umwandlung Cent ↔ `Decimal`, Sicherung und Wiederherstellung mit und ohne Verschlüsselung, Abdeckungstest der Sicherung, Sperrsitzung, Schema-Erweiterung mit einer Datenbank des Vorstands.
- Abgrenzung: Kein Werkzeug des Assistenten und kein Feld des Widget-Schnappschusses nennt einen Finanztyp; ausgeschaltet liefert die Einstiegszeile nichts.

**Oberfläche (`TagwerkUITests`)**

- Über `scripts/ci-remote-test.py <Klasse> --fast yes` auf GitHub Actions (Klassen im Umsetzungsplan), nach den Regeln in `AGENTS.md`; kein eigener Aufruf von `app/test-all.sh`, kein `--repeat` außer zum Messen eines Wackeltests.
- Abläufe: einschalten, Konto anlegen, Stand eintragen, Posten anlegen, Prognose öffnen, je Rechner ein Referenzfall bis zum Ergebnis.
- Audits (Kontrast, große Schrift, Trefferflächen) je Seite getrennt gestartet, nach der Erfahrung mit Zeitüberschreitungen bei zusammengelegten Audit-Läufen. Die Sperre ist im UI-Testmodus über einen Ersatz der Besitzerprüfung bedienbar, wie in `NoteLockTests`.
- Das Gewicht jeder neuen Testklasse steht ab ihrem ersten Commit in `app/TagwerkUITests/ui-test-durations.txt`; AX5/dunkel-Klassen stehen in `nightly-only.txt`.

## 13. Strangschnitt

Verbindlich ist der Umsetzungsplan `docs/superpowers/plans/2026-12-12-finance-module.md`; diese Tabelle fasst ihn zusammen. Höchstens zwei Umsetzungs-Agenten zugleich. Nach jedem Strang ist etwas benutzbar oder wenigstens vollständig getestet.

| Strang | Branch | Inhalt | Hängt ab von | Entscheidungen |
|---|---|---|---|---|
| **S1 Rechenkern** | `feat/finance-core` | Package `TagwerkFinance` mit allen Formeln aus Abschnitt 8 und Tests; Einträge in `project.yml` und `test-all.sh`; Prüfung der Steuerwerte am Gesetz | – | FM6b, FM7b, FM8b, FM12b |
| **S2a Daten, Sperre, Sicherung** | `feat/finance-data` | Modelle, Schema, Einstellungsfelder, `FinanceStore`, `FinanceLock`, Sicherung nur verschlüsselt; nichts Sichtbares | – (parallel zu S1) | FM9b, FM10b, FM12b |
| **S2b Gerüst und Konten** | `feat/finance-accounts` | Schalter und Einstellungsseite, Blatt beim ersten Einschalten mit Nachfrage zur Verschlüsselung, Zeile in „Aufgaben“, Sperrseite, Übersicht mit Konten und Ständen, Betragseingabe, Demo-Daten, UI-Tests | S1, S2a | FM2a, FM3c, FM9b, FM10b |
| **S3 Rechner** | `feat/finance-calculators` | fünf Rechner mit Tilgungsplan, Zahlungsreihe, Steuerabzug, gespeicherten Rechnungen; UI-Tests und Audits | S2b | FM7b, FM8b |
| **S4 Posten und Prognose** | `feat/finance-forecast` | wiederkehrende und geplante Posten, Prognose mit Diagramm und Tabelle, „Frei bis Monatsende“, Sparziele, Vorschlag für die variablen Ausgaben | S2b | FM5b, FM6b, FM3c |
| **S5 Aufgaben** | `feat/finance-tasks` | „Kündigen bis“ und „Kontostände eintragen“ als lokale Aufgaben auf Wunsch | S4 | FM11b |

S1 und S2a können parallel laufen, ebenso S3 und S4.

**Nicht in dieser Runde** (jeweils eine eigene Runde mit eigener Entscheidung des Besitzers):

| Thema | Grund |
|---|---|
| S6 Stufe 2: Einzelbuchungen, Kategorien, Budgets, Dateiimport (FM1c, FM4b) | Erst nach einigen Wochen Nutzung von Stufe 1 und nur, wenn der Besitzer Einzelbuchungen vermisst. Die Frage nach Banken und Exportformaten entfällt bis dahin. |
| Seite „Module“ oder einklappbarer Kopf von „Aufgaben“ (FM2b) | Betrifft alle Einstiege am Kopf von „Aufgaben“, nicht nur die Finanzen; vom Besitzer als spätere Runde bestätigt. |
| Entnahmeplan, Leasing gegen Kauf | Nicht Teil von FM7b. |
| Fortschreibung des Depots in der Prognose | Wäre Schätzung auf Schätzung. |

## 14. Risiken und offene Punkte

| Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|
| Ein Rechenfehler führt zu einer falschen Geldentscheidung | das Hauptrisiko des Moduls; Schaden trägt der Besitzer | Referenzwerte (zweifach unabhängig gerechnet), Eigenschaftstests, Formeln in der App nachlesbar („So wird gerechnet“), Hinweis am Ergebnis |
| Prognose wird als Zusage gelesen | wahrscheinlich | Band, Alter der Kontostände an der Zahl, Wörter „etwa“ und „geschätzt“, keine Nachkommastellen im Diagramm |
| Kontostände veralten, die Prognose startet falsch | wahrscheinlich nach einigen Wochen | Alter sichtbar; ab 35 Tagen ein Hinweis in der Übersicht; Aufgabe auf Wunsch (FM11b) |
| Variable Ausgaben werden zu niedrig geschätzt | wahrscheinlich; ohne Einzelbuchungen fehlt die Kontrolle | Vergleich „geschätzt gegen eingetreten“: Aus zwei aufeinanderfolgenden Kontoständen und den fälligen Posten lässt sich der tatsächliche Rest je Monat ableiten und als Vorschlag für V anzeigen. Teil von S4 (Formel in Abschnitt 8.3). |
| Kopf von „Aufgaben“ wird mit sechs Einstiegen zu lang | sicher, sobald alles eingeschaltet ist; bei großer Schrift rutscht die Aufgabenliste unter den Falz | vom Besitzer als spätere eigene Runde bestätigt (FM2b, Abschnitt 13); das Modul verschärft das Problem, löst es aber nicht aus. Die Zeile erscheint nur bei eingeschaltetem Modul. |
| Umfang wächst schleichend zum Haushaltsbuch | wahrscheinlich | Stufe 2 nur als eigene Runde mit eigener Entscheidung |
| Steuerwerte veralten | sicher, irgendwann | Werte änderbar und datiert, Standard aus, enge Abgrenzung (8.10) |
| Sicherung ohne Verschlüsselung enthält keine Finanzdaten, der Besitzer bemerkt es erst beim Wiederherstellen | möglich | einmalige Nachfrage beim ersten Einschalten des Moduls (Zusatz 1), Zeile in der Abdeckungsansicht, Hinweis in den Einstellungen des Moduls; Wiederherstellen nennt, was fehlte |
| Schema-Erweiterung | gering (nur neue Modelle, neue Felder mit Startwert) | Test mit einer Datenbank des Vorstands; Sicherung vor dem ersten Start auf dem Gerät |
| Zweite Sperrsitzung neben den Notizen verwirrt | gering | gleiche Wörter und gleiches Verhalten wie bei Notizen; eine Entsperrung öffnet nicht beides |
| UI-Audits (Diagramm, lange Beträge bei großer Schrift) | mittel | Beträge brechen unter die Bezeichnung um; Diagramm mit Tabelle; Farben aus `TextGreen`, `TextOrange`, `TextRed` |
| Mehr CI-Zeit bei fünf macOS-Jobs | gering für S1 (macOS-Paket-Test), mittel für die UI-Tests | eine Testklasse, Audits getrennt, Gewicht eintragen |
| `Decimal` und nicht ganzzahlige Potenzen | gering | Regel in 8.1; Tests auf den Cent bei großen Beträgen |

Unsicher geblieben; wo und wann es geklärt wird:

1. Ob SwiftData die neuen Modelle ohne Besonderheiten speichert: Die Modelle nutzen nur Typen, die es in vorhandenen Modellen schon gibt (`Int`, `String`, `Bool`, `UUID`, `Date`, `Data`, jeweils auch optional). Ein Test in S2a schreibt und liest jedes Modell.
2. Ob die genannten Skripte ein neues Package wirklich ohne Änderung erfassen: im Quelltext nachgelesen (Abschnitt 6), nicht ausgeführt. Der erste Lauf von S1 auf GitHub Actions zeigt es.
3. Die Gesetzesgrundlagen zu 8.10 sind über Sekundärquellen bestätigt, nicht am Gesetzestext. Prüfpflicht in S1 (Zusatz 2).
4. Ob eine Sicherheitskopie ohne Finanzdaten bei einer Wiederherstellung mit Finanzdaten ein spürbarer Verlust ist (nur wenn die Verschlüsselung auf dem Gerät aus ist und die Datei mit Passwort geöffnet wird): Die Vergleichsansicht warnt; eine andere Regel wäre eine neue Entscheidung des Besitzers.

Entfallen: die Fragen zur FinTS-Registrierung und zu den Exportformaten der Banken (keine Bankanbindung; Stufe 2 nicht in dieser Runde).
