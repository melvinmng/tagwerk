# Deterministischer Tagesplaner mit Anspruchsstufen (DT) – Design

**Stand:** 12.12.2026 · **Status:** Freigegeben am 12.12.2026, alle Empfehlungen (DT1a, DT2b, DT3a–DT13a) angenommen (Abschnitt 16) · **Code-Stand der Analyse:** `79eaaee1`
**Mockups:** `docs/superpowers/mockups/2026-12-12-tagesplaner-*.html` · **Umsetzungsplan:** `docs/superpowers/plans/2026-12-12-deterministischer-tagesplaner.md`

Dieses Dokument beschreibt nur einen Vorschlag. Es wurde nichts umgesetzt, kein Test gestartet und keine bestehende Datei geändert.

## 0. Kurzfassung

- Ein neuer Knopf „Tag planen“ berechnet für den angezeigten Tag einen Vorschlag aus festen Regeln, ohne KI und ohne Netz. Ohne diesen Knopf geschieht nichts.
- Der Vorschlag durchläuft drei getrennte Zustände: **Vorschau** (nichts im Kalender) → **Anwenden** (Blöcke werden geschrieben) → **Rückgängig** (die geschriebenen Blöcke werden entfernt).
- Jede Aufgabe kann einen **Anspruch** tragen (niedrig, mittel, hoch; ohne Angabe = unbekannt). Eine manuelle Angabe hat Vorrang vor allem anderen.
- Zeiten sind hart (Arbeitszeit, Mittagspause, Termine mit Puffer, bestehende Blöcke, Fristen mit Uhrzeit, Dauer). Abwechslung ist weich: Zwei anspruchsvolle Aufgaben hintereinander bleiben erlaubt und kosten nur Punkte.
- Die Prüfung eines Plans liegt im Code (`PlanValidator`), und zwar dieselbe für den Regelplaner und den bestehenden KI-Planer.
- Sämtliche Zahlen der Kostenfunktion (Gewichte, Fokuslänge, Schwellen) sind **Setzungen**. Sie sind weder aus der Literatur abgeleitet noch empirisch geprüft; dieses Dokument belegt ihre Wirkung nur an gerechneten Beispielen.

## 1. Ziele und Nicht-Ziele

### Ziele

1. Optionaler Tagesplaner ohne KI auf dem bestehenden Planungsmodell (`PlanInput`, `PlanInputDay`, Zeitblöcke im Plan-Kalender).
2. Planung ausschließlich nach ausdrücklichem Tippen auf den Knopf; im Code abgesichert und durch Tests belegt (Abschnitt 6).
3. Vorschau, Anwenden und Rückgängig als klar getrennte Schritte (Abschnitt 7).
4. Manuelles Bearbeiten nach dem Anwenden ohne jede automatische Neuplanung (Abschnitt 8).
5. Anspruch je Aufgabe mit sichtbarer Quelle (manuell, abgeleitet, KI); sinnvolles Verhalten bei unbekanntem Anspruch (Abschnitt 4).
6. Gleiches Ergebnis bei gleicher Eingabe, unabhängig von Reihenfolge der Eingabeliste, Gebietsschema und Zeitpunkt des Aufrufs (Abschnitt 5.8).
7. Gemeinsame Prüfung im Code für Regelplaner und KI-Planer (Abschnitt 9).
8. Begründung je Platzierung und je Nicht-Platzierung für die Oberfläche (Abschnitt 5.9).

### Nicht-Ziele (Version 1)

- Keine Wochen- oder Monatsplanung nach Regeln; der Planer arbeitet auf genau einem Tag.
- Kein Verschieben, Kürzen oder Löschen bestehender Termine oder bestehender Tagwerk-Blöcke durch den Planer (Entscheidung DT9).
- Kein Aufteilen einer Aufgabe in mehrere Blöcke am selben Tag (Entscheidung DT5).
- Keine Tageszeit-Vorlieben („Anspruchsvolles morgens“), keine Lernfunktion, keine Auswertung, ob die Abwechslung dem Nutzer tatsächlich hilft.
- Keine Planung aus Widget, Kurzbefehl, Hintergrundaktualisierung oder Assistent (Entscheidung DT12).
- Keine Warnungen für Anordnungen, die der Nutzer selbst von Hand herstellt.

## 2. Begriffe

| Begriff | Bedeutung in diesem Dokument |
|---|---|
| Anspruch | Geistige Anstrengung, die eine Aufgabe verlangt, als Selbsteinschätzung in drei Stufen: niedrig, mittel, hoch. Ordinal und subjektiv; kein Messwert. Im Code `CognitiveLoad`. |
| unbekannt | Es liegt keine Einstufung vor (kein gespeicherter und kein abgeleiteter Wert). |
| Quelle | Herkunft der Einstufung: manuell (vom Nutzer an der Aufgabe gesetzt), abgeleitet (aus einer Nutzerregel, zum Beispiel Standard der Liste), KI (geschätzt, nur nach Opt-in). |
| Dauer | Länge des Blocks in Minuten. In der App heißt das bisher „Aufwand“ oder „Schätzung“ (siehe W3). |
| Block | Kalendereintrag im Plan-Kalender, der über `tagwerk://task/<Quelle>/<ID>` an eine Aufgabe gebunden ist. |
| gesperrter Termin | Kalendereintrag, den Tagwerk nicht ändern darf: schreibgeschützter Kalender oder Einladung eines anderen Organisators. |
| Lücke | Freie Zeit innerhalb der Arbeitszeit nach Abzug von Terminen (mit Puffer), Fahrzeit, Mittagspause und bestehenden Blöcken (mit Puffer). |
| Rang | Feste Reihenfolge der Kandidaten nach Dringlichkeit (Abschnitt 5.3). |
| Belastungsstrecke | Folge unmittelbar aufeinanderfolgender Blöcke ohne Entlastung (Abschnitt 5.5). |
| Fokuslänge F | Einstellung: Wie viele Minuten anspruchsvoller Arbeit am Stück ohne Entlastung erwünscht sind. |
| Erholung E | Einstellung: Länge der Pause, die der Planer nach einer Belastungsstrecke freilässt (0 = aus). |
| Überlauf | Kandidaten, die der Planer nicht platzieren konnte, jeweils mit Grund. |

## 3. Ist-Analyse

Alle Angaben beziehen sich auf den Stand `79eaaee1`. Pfade ohne Präfix liegen unter `app/`. `Core/` steht für `app/Packages/TagwerkCore/Sources/TagwerkCore/`.

### 3.1 Befunde

| Nr. | Befund | Beleg |
|---|---|---|
| B1 | Aufgaben haben kein Feld für den Anspruch. Vorhanden sind unter anderem `priority`, `estimateMinutes`, `due`, `labels`, `container`. | `Core/TaskItem.swift:67–122` |
| B2 | `BlockPlanner` ist kein Planungsalgorithmus. Er schreibt, verschiebt und löscht Blöcke im Plan-Kalender und setzt die Tageszuweisung. | `Tagwerk/Planning/BlockPlanner.swift:39–50`, `:64–68`, `:89–92` |
| B3 | Es gibt bereits zwei regelbasierte Platzierungen ohne KI: „In den nächsten freien Block“ (`placeInFreeBlocks` → `LeftoverPlacement.place`, Reihenfolge früheste Fälligkeit, dann Priorität, erste passende Lücke) und die P1-Ergänzung im KI-Lauf (`ensureFittingP1`). Die erste schreibt sofort in den Kalender, ohne Vorschau, mit einem Gruppen-Rückgängig. | `Tagwerk/Planning/PlanningModel.swift:1722–1766`, `Core/LeftoverPlacement.swift:39–81`, `Tagwerk/AI/AIPlanner.swift:189–209` |
| B4 | Heute plant nichts von selbst. Alle Auslöser der KI-Planung sind Nutzeraktionen: Knopf in der Planungsleiste, „Mit KI planen“ im Kontextmenü, das Assistent-Werkzeug `plan_period` (mit Bestätigung), „Erneut versuchen“. Die Hintergrundaktualisierung schließt KI ausdrücklich aus. Beim Aktivieren der App wird nur neu geladen. | `Tagwerk/Planning/AIPlanBar.swift:5–6`, `:167–170`; `Tagwerk/Tasks/TaskContextMenu.swift:104–111`; `Tagwerk/AI/AppTools.swift:397–410`; `Tagwerk/AI/AppTools+Definitions.swift:147`; `Tagwerk/Notifications/BackgroundRefresh.swift:6–7`; `Tagwerk/App/TagwerkApp.swift:104–117` |
| B5 | Automatische Kalender- und Datenänderungen, die keine Planung sind, gibt es: `reload()` entfernt Zuweisungen erledigter Aufgaben; ein laufender Block wird beim Abschließen gekürzt; die Tageszuweisung folgt einem Block, der auf einen anderen Tag gezogen wird. | `Tagwerk/Planning/PlanningModel.swift:324–405` (`:327`), `:1445–1447`; `Tagwerk/Focus/EffortTracker.swift:48–60` |
| B6 | Vorschau und Übernahme gibt es für die KI bereits: Vorschläge liegen als `SuggestionBatch` vor, werden einzeln oder gesammelt übernommen oder verworfen und beim Übernehmen gegen frische Daten erneut geprüft. Ein Vorschlag lässt sich verschieben, bleibt dann Vorschlag und gilt als festgehalten. | `Tagwerk/AI/PlanSuggestion.swift:6–44`, `:77–95`, `:115–177`; `Tagwerk/AI/AIPlanner.swift:253–273`, `:297–316`, `:338–373`, `:427–514`, `:517–538`; `Tagwerk/AI/AIPlanner+Revision.swift:18`, `:42` |
| B7 | Das Rückgängig nach „Alle übernehmen“ ist eine Kapsel im Arbeitsspeicher mit 6 Sekunden Laufzeit (unter VoiceOver und im UI-Test bleibt sie stehen). Es gibt keinen dauerhaften Rückgängig-Stand. | `Tagwerk/AI/AIPlanner.swift:276–283`, `:320–332`; `Tagwerk/Planning/PlanView.swift:86–95`; `Tagwerk/Tasks/UndoCenter.swift:13–41`, `:59` |
| B8 | Harte Regeln werden für KI-Antworten bereits im Code geprüft: doppelte Aufgabe, unbekannte Aufgabe, ungültige Dauer oder Zeit, Vergangenheit, freier Tag, außerhalb der Arbeitszeit, Mittagspause, Termin (mit Puffer und Fahrzeit), bestehender Block (mit Puffer), nach Fälligkeit, nach Frist, Summe über der freien Zeit. Dazu eine weiche Lastregel für nicht bevorzugte Aufgaben. | `Core/AIPlanning.swift:657–714`, `:791–862` (`:807–828`, `:832–838`, `:840–856`) |
| B9 | Die P1-Ergänzung läuft nach der Prüfung und wird nicht mehr geprüft. Sie achtet auf freie Lücken, aber nicht auf Fälligkeit oder Frist mit Uhrzeit. Ein solcher Vorschlag würde erst beim Übernehmen an der erneuten Prüfung scheitern. Aus dem Code abgeleitet, nicht im Lauf beobachtet. | `Tagwerk/AI/AIPlanner.swift:131`, `:145`, `:189–209`, `:517–538` |
| B10 | Eigener gegen fremder Termin: Als Block bearbeitbar ist ein Eintrag nur mit Aufgaben-URL, in einem beschreibbaren Kalender und ohne Einladung. Schreibversuche auf schreibgeschützte Einträge und Einladungen lehnt die Kalenderschicht ab. | `Tagwerk/Planning/PlanningModel.swift:831–833`, `:1049–1051`; `Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift:728–729`; `Packages/RemindersKit/Sources/RemindersKit/CalendarStore.swift:145–148`; `Core/TaskLinkURL.swift:3–25` |
| B11 | Der Planungstag kennt bestehende Blöcke nur als Zeitbereiche, ohne Bezug zur Aufgabe. Der Anspruch eines bestehenden Blocks lässt sich daraus nicht ablesen. | `Core/AIPlanning.swift:51`; `Tagwerk/Planning/PlanningModel.swift:2145–2151` |
| B12 | Die Prüfung lässt je Aufgabe und Tag genau einen neuen Block zu; der KI-Auftrag sagt dasselbe. | `Core/AIPlanning.swift:807`; `Tagwerk/AI/AIPlanner.swift:644` |
| B13 | Zwei Stellen sind nicht deterministisch im strengen Sinn: Die Sortierung der Kandidaten endet in einem gebietsschemaabhängigen Titelvergleich ohne eindeutiges letztes Kriterium, und Vorschläge erhalten zufällige Kennungen. | `Core/AIPlanning.swift:381–406` (`:404`); `Tagwerk/AI/AIPlanner.swift:768–834` |
| B14 | Die Auswahl für den KI-Tagesplan reicht weit über den Tag hinaus: Kern (auf dem Tag geplant, überfällig, fällig innerhalb von 3 Tagen, jede P1) und Auffüllen bis zum Doppelten der freien Zeit. | `Core/AIPlanning.swift:240–262`, `:273–428` |
| B15 | Es gibt zwei Lückenberechnungen mit unterschiedlichem Verhalten (eine mit Mindestlänge 15 Minuten, eine ohne). | `Core/TimeGrid.swift:17–34`; `Core/AIPlanning.swift:1107–1127` |
| B16 | Die KI erhält je Aufgabe keine Angabe zum Anspruch; der Auftragstext enthält keine Regel zur Abwechslung. | `Core/AIPlanning.swift:964–1042`; `Tagwerk/AI/AIPlanner.swift:615–671` |
| B17 | Die Planungsleiste zeigt ohne KI-Anmeldung nur einen Hinweis und sonst nichts. Sie sitzt in der Kapazitätskarte des Tages und entfällt an vergangenen und freien Tagen. | `Tagwerk/Planning/AIPlanBar.swift:44–48`; `Tagwerk/Planning/DayView.swift:267–284` |
| B18 | Muster für einen lokalen Wert je Aufgabe über alle Quellen: eigener SwiftData-Datensatz mit eindeutigem Aufgabenschlüssel, Eintrag im Schema, Sicherungs-DTO mit `decodeIfPresent`. Neue Attribute brauchen einen Standardwert oder sind optional. | `Tagwerk/Planning/DayAssignment.swift:6–29`, `:75–84`; `Tagwerk/Planning/PlanStore.swift:141–169`; `Tagwerk/Persistence/ModelContainerFactory.swift:5–20`; `Tagwerk/Backup/BackupDTOs.swift:116`, `:179`, `:2034–2039`, `:2077`; `Tagwerk/Backup/BackupCoverage.swift:7–12` |

### 3.2 Konflikte und Unschärfen gegenüber dem Auftrag

| Nr. | Punkt | Folge für den Entwurf |
|---|---|---|
| W1 | Der Auftrag nennt eine „Heute-Ansicht“. Die App hat die Reiter Planen, Aufgaben, Erfassen, Einstellungen; es gibt keinen Reiter „Heute“ (`Tagwerk/App/RootView.swift:59–83`). | Gemeint ist „Planen › Tag“. Der Knopf plant den angezeigten Tag, also auch morgen. |
| W2 | Der gewünschte Knopf heißt „Tag planen“. Genau so heißt bereits der Knopf, der die KI-Planung startet (`Tagwerk/Planning/AIPlanBar.swift:194–200`). | Zwei Knöpfe mit demselben Namen sind ausgeschlossen. Entscheidung DT4. |
| W3 | „Aufwand“ bedeutet in der App durchgehend Dauer in Minuten (`Tagwerk/Tasks/TaskContextMenu.swift:99`, `Tagwerk/Planning/RecurringEffortStore.swift`). „Kognitiver Aufwand: hoch“ neben „Aufwand: 2 h“ ist missverständlich. | In der Oberfläche heißt das neue Feld „Anspruch“. Entscheidung DT1. |
| W4 | „Bewegliche Termine“ soll der Nutzer danach verschieben können. Das kann er heute schon (`PlanningModel.swift:1049–1069`, `:1437–1454`). Offen ist nur, ob der Planer selbst Bestehendes bewegen darf. | Version 1: Der Planer bewegt nichts Bestehendes. Entscheidung DT9. |
| W5 | „Die KI-Planung muss dieselben Regeln berücksichtigen.“ Ein Sprachmodell lässt sich nicht zwingen. Erzwingbar ist nur die Prüfung des Ergebnisses. | Harte Regeln blockieren im Code; weiche Regeln werden im Code bewertet und angezeigt. Entscheidung DT10. |
| W6 | „Nur per Knopfdruck.“ Der bestehende KI-Planer lässt sich zusätzlich über den Assistenten starten (`AppTools.swift:397–410`, mit Bestätigung). | Die Regel gilt für den neuen Planer. Der bestehende Weg bleibt unverändert; ob er für den Regelplaner geöffnet wird, ist DT12. |
| W7 | „Fokusblöcke“ legt nahe, lange Aufgaben in Blöcke zu zerlegen. Die Prüfung erlaubt einen Block je Aufgabe und Tag (B12). | Version 1 zerlegt nicht; Fokuslänge wirkt auf die Abfolge. Entscheidung DT5. |
| W8 | „Rückgängig“ als eigener Schritt verträgt sich nicht mit einer Kapsel, die nach 6 Sekunden verschwindet (B7). | Dauerhafter Rückgängig-Stand für einen angewendeten Tagesplan. Entscheidung DT8. |
| W9 | „Sport/Erholung einfügen“ erzeugt einen Kalendereintrag ohne Aufgabe. Das Modell kennt bisher nur Blöcke mit Aufgabenbezug (B10). | Kurze Erholung wird als freigelassene Zeit umgesetzt; ein Bewegungsblock ist ein neuer Eintragstyp. Entscheidungen DT6, DT7. |
| W10 | „Determinismus“ steht gegen B13. | Rang endet in `TaskID.key` im Bytevergleich; das Ergebnis des Planers enthält keine Zufallswerte. |
| W11 | Mit B3 gäbe es danach drei regelbasierte Platzierungen mit drei Reihenfolgen. | Version 1 lässt B3 unverändert und benennt die Zusammenführung als Folgearbeit (Abschnitt 15, R9). |

## 4. Datenmodell

### 4.1 Typen (TagwerkCore)

```swift
/// Self-rated mental demand of a task. `nil` means "not rated".
public enum CognitiveLoad: String, Sendable, Codable, CaseIterable { case low, medium, high }

/// Where a rating comes from. Manual ratings always win.
public enum CognitiveLoadSource: String, Sendable, Codable { case manual, derived, ai }

public struct RatedLoad: Sendable, Hashable, Codable {
    public var level: CognitiveLoad
    public var source: CognitiveLoadSource
}
```

„Unbekannt“ ist kein eigener Fall der Aufzählung, sondern das Fehlen eines Werts. So kann kein gespeicherter Wert „unbekannt“ eine spätere Ableitung überdecken.

### 4.2 Auflösung des Anspruchs

Für jede Aufgabe gilt die erste zutreffende Zeile:

| Rang | Quelle | Bedingung | Anzeige |
|---|---|---|---|
| 1 | manuell | Der Nutzer hat an der Aufgabe eine Stufe gesetzt. | „von dir gesetzt“ |
| 2 | abgeleitet | Für die Liste (das Projekt, das Repository) der Aufgabe ist ein Standard hinterlegt (DT2b). | „Standard der Liste ‹Name›“ |
| 3 | KI | Es liegt eine gespeicherte KI-Schätzung vor und die KI-Einstufung ist eingeschaltet (DT11). | „von der KI geschätzt“ |
| 4 | – | sonst | „keine Angabe“ |

Begründung der Reihenfolge: Ein Listenstandard ist eine bewusste Regel des Nutzers; eine KI-Schätzung ist eine Vermutung. Der Auftrag spricht von der „KI-Klassifikation fehlender Werte“; liegt ein Listenstandard vor, fehlt der Wert nicht.

**Unbekannt ohne KI.** Zwei Wege wurden geprüft:

- *Ableitung aus Dauer oder Priorität* (lang = anspruchsvoll, P1 = anspruchsvoll): verworfen. Dauer und Priorität messen etwas anderes; eine lange Aufgabe kann Routine sein, eine dringende ebenso. Die Ableitung würde Warnungen und Umstellungen erzeugen, die auf keiner Aussage des Nutzers beruhen. Als Variante DT2c aufgeführt.
- *Neutraler Standard*: gewählt. Eine Aufgabe ohne Einstufung zählt weder als Belastung noch als Entlastung (Abschnitt 5.5). Folge: Hat der Nutzer nichts eingestuft, verhält sich der Planer exakt wie bei „Abwechslung aus“ – Rangfolge, erste passende Lücke, keine Warnung. Der Planer behauptet nichts über Aufgaben, über die er nichts weiß.

Damit der Planer nicht dauerhaft im neutralen Fall bleibt, senkt der Entwurf die Hürde der Einstufung: Standard je Liste (DT2b), Schnelleinstufung im Kontextmenü, Hinweis in der Vorschau („3 von 5 Aufgaben ohne Angabe“).

### 4.3 Speicherung

Die Einstufung gilt für Aufgaben aller Quellen (GitHub, Erinnerungen, lokal) und wird nicht in die Quelle zurückgeschrieben. Sie folgt dem Muster aus B18:

```swift
/// Local rating of a task's mental demand, keyed like `DayAssignment`.
@Model final class TaskLoadRecord {
    @Attribute(.unique) var taskKey: String      // TaskID.key
    var levelRaw: String                          // CognitiveLoad.rawValue
    var sourceRaw: String                         // "manual" or "ai"; derived values are never stored
    var updatedAt: Date
}
```

- Gespeichert werden nur manuelle Werte und KI-Schätzungen. Abgeleitete Werte entstehen zur Laufzeit aus dem Listenstandard.
- Ein manueller Wert überschreibt einen KI-Datensatz. „Keine Angabe“ löscht den Datensatz.
- `TaskLoadStore` (Protokoll plus SwiftData-Umsetzung) analog `SwiftDataEstimateStore` (`Tagwerk/Planning/PlanStore.swift:141–169`); Datensätze verschwundener Aufgaben werden wie Zuweisungen bereinigt (`PlanStore.swift:80`).
- Listenstandards und Planer-Einstellungen liegen als JSON in einem neuen optionalen Feld `dayPlannerSettingsData: Data?` in `AppSettings` (Muster `weekScheduleData`, `aiPlanningRulesData`; `Tagwerk/Persistence/AppSettings.swift:29`, `:54`).
- Der angewendete Plan (Abschnitt 7) liegt in `AppliedDayPlanRecord` (Tag, Zeitpunkt, JSON mit geschriebenen Blöcken und vorherigen Tageszuweisungen).

### 4.4 Migration

- Zwei neue Modelle (`TaskLoadRecord`, `AppliedDayPlanRecord`) kommen in die Schemaliste (`Tagwerk/Persistence/ModelContainerFactory.swift:5–20`). Neue Tabellen brauchen keine Datenmigration.
- Das neue Feld in `AppSettings` ist optional und erfüllt damit die Schemaregel (`Tagwerk/Planning/DayAssignment.swift:6`).
- `SuggestionBatch` erhält `origin` (`ai` oder `rules`). Vorhandene gespeicherte Stapel ohne das Feld werden als `ai` gelesen (`decodeIfPresent`), da die Nutzlast JSON ist (`Tagwerk/AI/PlanSuggestion.swift:98–111`).

### 4.5 Sicherung

- `TaskLoadRecord` wird gesichert: neues DTO `TaskLoadBackup`, optionale Sammlung mit `decodeIfPresent`, Eintrag in `modelNames`, Laden und Löschen wie bei `ReminderEstimateBackup` (`Tagwerk/Backup/BackupDTOs.swift:179`, `:2034–2039`, `:2077`, `:2090–2095`, `:2206–2211`).
- `dayPlannerSettingsData` wird als Feld von `AppSettings` mitgesichert (Stellen `BackupDTOs.swift:1581–1583`, `:1732–1734`, `:1857–1859`).
- `AppliedDayPlanRecord` wird nicht gesichert und in `BackupCoverage.excluded` eingetragen, mit derselben Begründung wie `PlanSuggestionRecord` (kurzlebig; `Tagwerk/Backup/BackupCoverage.swift:7–12`).
- Ältere Sicherungen ohne die neuen Sammlungen bleiben lesbar; ältere App-Versionen ignorieren die neuen Schlüssel. Das zweite ist nicht verifiziert und wird im Plan als Test geführt.

## 5. Algorithmus

Reine Funktion in TagwerkCore, ohne Uhr, ohne Zufall, ohne Ein- und Ausgabe:

```swift
public func planDay(_ request: DayPlanRequest) -> DayPlanProposal
```

### 5.1 Eingabe

| Eingabe | Herkunft |
|---|---|
| Tag mit Arbeitszeit, Mittagspause, Terminen, Fahrzeit, Puffer, bestehenden Blöcken | `PlanInputDay` (`Core/AIPlanning.swift:36–147`) |
| heutiger Tag und aktuelle Minute | `PlanInput.today`, `PlanInput.nowMinutes`; wird vom Aufrufer übergeben, nie in der Funktion gelesen |
| Kandidaten | Aufgaben des Tages ohne Block an diesem Tag (DT3a): dem Tag zugewiesen, an dem Tag fällig oder überfällig; nicht erledigt; Rest größer 0 |
| Anspruch je Kandidat | aufgelöst nach Abschnitt 4.2 |
| Anspruch je bestehendem Block | neu: Liste `fixedBlocks` mit Bereich und Anspruch der zugehörigen Aufgabe (behebt B11 für den Planer) |
| Regeln | Abwechslung a ∈ {aus, leicht, stark}, Fokuslänge F, Erholung E, optional Bewegungsblock (Dauer, Zeitfenster) |
| Festgehaltene und abgelehnte Vorschläge | nur bei „Neu berechnen“ in der Vorschau: verschobene Vorschläge zählen als feste Blöcke, abgelehnte Aufgaben scheiden aus |

Zeiten werden wie im bestehenden Code als verstrichene Minuten seit Tagesbeginn gerechnet und erst für die Ausgabe in Uhrzeiten umgerechnet (Sommerzeitwechsel; `Core/AIPlanning.swift:797–798`).

### 5.2 Feste Größen

| Größe | Wert | Art |
|---|---|---|
| Raster der Startzeiten | 5 Minuten, Lückenanfang wird aufgerundet | Setzung |
| kleinster Block | 15 Minuten | wie Bestand (`Core/AIPlanning.swift:1141`, `:1152`) |
| Dauer d(t) | max(15, min(Tagesanteil, Rest)); ohne Schätzung die Standarddauer | wie Bestand (`Tagwerk/AI/AIPlanner.swift:201`) |
| Abstand zu Terminen und bestehenden Blöcken | Einstellung „Puffer“ | wie Bestand (`Core/AIPlanning.swift:1107–1127`) |
| Abstand zwischen neuen Blöcken | 0 | wie Bestand (`Core/AIPlanning.swift:821–824`) |
| vollständige Suche bis | 7 Kandidaten | Setzung |
| Kandidaten höchstens | 25 | wie Bestand (`Core/AIPlanning.swift:253`) |

Die Dauer wird nie stillschweigend gekürzt. Passt eine Aufgabe in keine Lücke, geht sie in den Überlauf.

### 5.3 Rang

Die Kandidaten werden einmal sortiert. Sortierschlüssel, von links nach rechts:

1. **Klasse:** 0 = Frist mit Uhrzeit am Planungstag, die noch nicht verstrichen ist (Fälligkeit oder zugehörige Frist; wie `isLate`, `Core/AIPlanning.swift:909–918`) · 1 = überfällig · 2 = am Planungstag fällig oder spätester Beginn erreicht (`latestStart`, `Core/AIPlanning.swift:190–191`) · 3 = alle übrigen · 4 = Bewegungsblock (DT7a).
2. **Uhrzeit der Frist** (nur Klasse 0), aufsteigend.
3. **Priorität** P1 bis P5, ohne Priorität zuletzt.
4. **Fälligkeitstag**, aufsteigend, ohne Fälligkeit zuletzt.
5. **`TaskID.key`** im Bytevergleich (eindeutig, unabhängig vom Gebietsschema).

Titel und Quelle gehen bewusst nicht ein (B13).

### 5.4 Harte Bedingungen

Ein Block für Aufgabe t mit Start s und Dauer d(t) ist zulässig, wenn alle Punkte gelten. Die Liste entspricht den Regeln, die `validateBlocks` heute prüft (B8); der Planer hält sie von vornherein ein und lässt sein Ergebnis zusätzlich durch dieselbe Prüfung laufen.

- H1: Der Tag ist kein freier Tag und liegt nicht in der Vergangenheit; s liegt nicht vor „jetzt“.
- H2: Der Block liegt vollständig in der Arbeitszeit.
- H3: Er überschneidet die Mittagspause nicht.
- H4: Er hält den Puffer zu jedem Termin und überschneidet keine Fahrzeit. Das gilt für jeden Termin, gleich ob gesperrt oder eigen.
- H5: Er hält den Puffer zu jedem bestehenden Block und überschneidet keinen anderen neuen Block.
- H6: Er endet spätestens zur Frist L(t), sofern t eine noch erreichbare Frist mit Uhrzeit am Planungstag hat.
- H7: Je Aufgabe höchstens ein neuer Block; die Dauer ist d(t).
- H8: Kein bestehender Termin oder Block wird verändert. Der Planer erzeugt ausschließlich neue Blöcke.

### 5.5 Weiche Regel: Belastungsstrecke

- **Gewicht** g je Block nach Anspruch: hoch 1 · mittel 0,5 · unbekannt 0 · niedrig 0.
- **Entlastung:** Ein Block mit Anspruch niedrig beendet eine Strecke. Ebenso beenden sie ein Termin, die Mittagspause und freie Zeit von mindestens p Minuten zwischen zwei Blöcken, mit p = E, falls Erholung eingeschaltet ist, sonst 15.
- **Durchlässig:** Ein Block ohne Einstufung beendet die Strecke nicht und trägt nichts zur Last bei.
- **Belastungsstrecke:** größtmögliche Folge von Blöcken (neue und bestehende), zwischen denen keine Entlastung liegt.
- **Last einer Strecke** = Summe über ihre Blöcke von Dauer × g.
- **Überschreitung** Ü = Summe über alle Strecken von ⌈ max(0, Last − F) / 15 ⌉, also angefangene Viertelstunden über der Fokuslänge.

Termine gelten als Unterbrechung, obwohl ihr Anspruch unbekannt ist. Begründung: Der Planer kann sie nicht bewegen, und sie stellen einen Wechsel der Tätigkeit dar. Das ist eine Setzung; ein anstrengendes Meeting zwischen zwei anspruchsvollen Aufgaben wird damit unterschätzt (Abschnitt 15, R3).

Zwei anspruchsvolle Aufgaben hintereinander sind damit ohne Kosten, solange ihre gemeinsame Last F nicht übersteigt (Beispiel AT‑07a: 45 + 45 bei F = 90). Darüber kosten sie Punkte, bleiben aber zulässig.

### 5.6 Kosten und Vergleich von Plänen

- **Rangumkehrungen** R = Anzahl der Paare platzierter Aufgaben, bei denen die rangniedrigere früher beginnt.
- **Kosten** K = w(a) · Ü + R, mit w(aus) = 0, w(leicht) = 2, w(stark) = 6.

Lesart: Bei „leicht“ darf das Vermeiden einer überzogenen Viertelstunde höchstens zwei Rangumkehrungen kosten, bei „stark“ höchstens sechs. Bei „aus“ entscheidet allein die Rangfolge.

Zwei Pläne werden lexikographisch verglichen; der kleinere Wert gewinnt:

1. **Überlauf nach Rang:** Vektor mit einem Eintrag je Kandidat in Rangfolge, 0 = platziert, 1 = nicht platziert. Ein Plan, der eine ranghöhere Aufgabe unterbringt, schlägt jeden Plan, der sie auslässt – auch wenn dieser mehr Aufgaben unterbrächte.
2. **Kosten K.**
3. **Startzeiten in Rangfolge:** Start der ranghöchsten Aufgabe, dann der zweiten und so weiter; nicht platziert zählt als „nie“. Bei gleichen Kosten beginnt die wichtigere Aufgabe früher.

Stufe 3 ist eine vollständige Ordnung: Zwei Pläne mit gleichen Startzeiten aller Aufgaben sind derselbe Plan. Ein Gleichstand zwischen verschiedenen Plänen ist damit ausgeschlossen.

### 5.7 Ablauf

1. **Lücken bilden** wie `freeGaps` (`Core/AIPlanning.swift:1107–1127`), Anfang auf das Raster aufrunden, Lücken unter 15 Minuten streichen.
2. **Kandidaten ordnen** nach Abschnitt 5.3.
3. **Dekodierer:** Eine Reihenfolge der Kandidaten wird in einen Plan übersetzt. Für jede Aufgabe in dieser Reihenfolge:
   - Kandidatenstarts sind die Anfänge aller noch freien Lücken, in die d(t) passt und an denen H6 gilt. Für den Bewegungsblock zählt stattdessen der früheste Zeitpunkt im Zeitfenster.
   - In Variante E mit E > 0 kommt je Lücke ein weiterer Start hinzu: Ende des unmittelbar davor liegenden Blocks plus E (aufgerundet), sofern dieser Block weniger als E vor dem Lückenanfang endet.
   - **Variante D (direkt):** frühester Kandidatenstart.
   - **Variante E (entzerrt):** Für Aufgaben mit g > 0 der Kandidatenstart, der Ü am wenigsten erhöht; bei Gleichheit der frühere. Für Aufgaben mit g = 0 der früheste.
   - Gibt es keinen Kandidatenstart, geht die Aufgabe in den Überlauf.
4. **Suche:**
   - Bis 7 Kandidaten: alle Reihenfolgen, je in Variante D und E (bei „aus“ nur D). Höchstens 2 · 7! = 10 080 Dekodierungen.
   - Ab 8 Kandidaten: Verbesserungssuche je Variante, Start bei der Rangfolge. In jedem Durchgang werden alle Züge „Aufgabe von Position i nach Position j“ in aufsteigender Reihenfolge von i, dann j geprüft; der beste echt bessere Zug wird ausgeführt. Ende, wenn kein Zug verbessert, spätestens nach n Durchgängen. Höchstens 2 · n · n · (n − 1) Dekodierungen, bei 25 Kandidaten 30 000.
5. **Ergebnis:** der nach Abschnitt 5.6 kleinste gefundene Plan.
6. **Begründungen und Warnungen** ableiten (Abschnitte 5.9, 5.10).
7. **Selbstprüfung:** Das Ergebnis wird in `DayPlanOutput` überführt und mit `validate(_:input:)` geprüft (`Core/AIPlanning.swift:657–714`). Jeder Verstoß ist ein Programmfehler; die betroffene Platzierung wandert mit dem Grund „Prüfung fehlgeschlagen“ in den Überlauf und wird protokolliert.

**Aufwand.** Eine Dekodierung kostet höchstens n Aufgaben × Kandidatenstarts × Streckenberechnung, mit höchstens (Termine + Blöcke + n + 1) Kandidatenstarts und einer Streckenberechnung in O(m log m) für m Blöcke. Für übliche Tage (unter 10 Kandidaten, unter 10 Termine) liegt das im Bereich weniger Millisekunden; der schlechteste Fall bei 25 Kandidaten ist nicht gemessen und wird im Plan mit einem Laufzeittest und einer Rückfallregel abgesichert (R5). Die Funktion läuft außerhalb des Hauptthreads.

**Grenze der Aussage.** Bis 7 Kandidaten ist der Plan der beste unter allen Plänen, die der Dekodierer erzeugen kann. Das ist nicht dasselbe wie der beste aller denkbaren Pläne: Starts mitten in einer Lücke erzeugt der Dekodierer nur über die Erholungsregel. Ab 8 Kandidaten ist der Plan ein lokales Optimum der Verbesserungssuche. Beides ist deterministisch.

### 5.8 Determinismus

- Keine Uhr, kein Zufall, kein Gebietsschema, keine Abhängigkeit von der Iterationsreihenfolge eines Wörterbuchs: Jede Menge wird vor der Verwendung über den Rang oder über Startzeiten geordnet.
- Die Eingabeliste darf beliebig gereiht sein; der Rang stellt die Ordnung her. Der Prototyp bestätigt das für alle Beispiele mit je 20 zufälligen Umordnungen.
- Kennungen der Vorschläge in der App bleiben zufällig (B13), gehören aber nicht zum Planergebnis. Verglichen wird im Test das Ergebnis der reinen Funktion.

### 5.9 Begründung je Platzierung

Je Platzierung ein Hauptgrund, erste zutreffende Zeile. „Grundplan“ ist der Plan aus Rangfolge und Variante D.

| Code | Bedingung | Text in der Oberfläche (Beispiel) |
|---|---|---|
| `deadline` | Aufgabe hat eine Frist mit Uhrzeit | „Frist 12:00 – endet 11:40.“ |
| `recovery` | Bewegungsblock | „Bewegung nach deiner Regel (15–17 Uhr).“ |
| `pauseBefore` | Start über die Erholungsregel gewählt | „15 min Erholung nach 60 min Fokus.“ |
| `alternation` | Start weicht vom Grundplan ab; der Grundplan hat denselben Überlauf und ein höheres Ü | „Umgestellt, damit anspruchsvolle Aufgaben nicht direkt aufeinander folgen.“ |
| `madeRoom` | Start weicht vom Grundplan ab; der Grundplan hat einen schlechteren Überlauf | „Nach hinten gestellt, damit ‚Entwurf‘ noch Platz findet.“ |
| `firstFit` | sonst | „Nächste nach Rang, erste passende Lücke.“ Zusatz, wenn frühere Lücken zu kurz waren: „Frühere Lücken sind kürzer als 90 min.“ |

### 5.10 Warnungen und Überlauf

Warnungen blockieren nie.

| Code | Bedingung | Text (Beispiel) |
|---|---|---|
| `strainStretch`, Ursache `noAlternative` | Strecke über F; unter allen untersuchten Plänen mit gleichem Überlauf hat keiner ein kleineres Ü | „2 anspruchsvolle Aufgaben hintereinander (150 min) – keine andere Lücke.“ |
| `strainStretch`, Ursache `rankKept` | Strecke über F; es gäbe einen Plan mit kleinerem Ü, die Rangfolge wog schwerer | „2 anspruchsvolle Aufgaben hintereinander – Reihenfolge nach Rang beibehalten (Abwechslung: leicht).“ |
| `strainStretch`, Ursache `notExhaustive` | wie oben, aber ab 8 Kandidaten | „… – keine bessere Anordnung gefunden.“ |
| `longBlock` | einzelner Block mit Last über F | „Block länger als deine Fokuslänge (120 min, Fokuslänge 90 min).“ |
| `unratedShare` | mindestens die Hälfte der Kandidaten ohne Einstufung | „3 von 5 Aufgaben ohne Anspruch – Abwechslung wirkt nur eingeschränkt.“ |
| `recoveryNotPlaced` | Bewegungsblock im Überlauf | „Bewegung passt heute nicht in dein Zeitfenster.“ |

Bei „Abwechslung aus“ entfallen `strainStretch` und `longBlock`.

Gründe im Überlauf:

| Code | Bedingung | Text (Beispiel) |
|---|---|---|
| `deadlineUnreachable` | Es gibt keine Lücke, in der die Aufgabe vor ihrer Frist endet | „Frist 12:00 nicht zu halten: davor sind höchstens 50 min am Stück frei.“ |
| `noGapLargeEnough` | Schon die leeren Lücken des Tages sind kürzer als d(t) | „Braucht 60 min am Stück; die längste Lücke hat 50 min.“ |
| `takenByHigherRank` | Die Aufgabe hätte Platz, ranghöhere Aufgaben belegen ihn | „Kein Platz mehr: braucht 120 min, längste verbleibende Lücke 20 min.“ |
| `rejectedByUser` | In der Vorschau abgelehnt | „Von dir abgelehnt.“ |
| `failedOnApply` | Beim Anwenden nicht mehr gültig (Abschnitt 7) | „Zeit ist inzwischen belegt.“ |

Der Überlauf nennt außerdem die Summe der nicht platzierten Minuten und bietet je Aufgabe die vorhandenen Handgriffe an (auf einen anderen Tag legen, Dauer ändern). Der Planer führt davon nichts selbst aus.

### 5.11 Gerechnete Beispiele

Die Erwartungswerte aller Abnahmetests im Umsetzungsplan stammen aus einem Prototyp dieses Ablaufs (Anhang des Plans). Zwei Beispiele zur Veranschaulichung, Arbeitszeit 09:00–18:00, Mittag 12:00–13:00, Puffer 10 min, F = 90, E aus:

**Fokusblöcke (AT‑01).** A 60 hoch, B 60 hoch, C 30 niedrig, D 90 hoch, E 30 niedrig; Rang A, B, C, D, E.

| Abwechslung | Plan | Ü | R | K |
|---|---|---|---|---|
| aus | A 09:00 · B 10:00 · C 11:00 · E 11:30 · D 13:00 | 2 (nicht gewertet) | 1 | 1 |
| leicht | A 09:00 · C 10:00 · B 10:30 · E 11:30 · D 13:00 | 0 | 2 | 2 |

Bei „leicht“ hätte die Rangfolge K = 2 · 2 + 1 = 5; die Umstellung kostet eine Rangumkehrung mehr und spart zwei Viertelstunden Überschreitung.

**Keine andere Lücke (Tag der Mockups).** Termine 10:00–10:30 (gesperrt) und 16:00–17:00; Angebot 60 hoch mit Frist 12:00, Konzept 90 hoch, Review 60 hoch, E‑Mails 30 niedrig, Quartalsbericht 120 hoch, Reisekosten 30 ohne Angabe. Ergebnis: E‑Mails 09:00, Angebot 10:40, Konzept 13:00, Review 14:30, Reisekosten 17:10; Quartalsbericht im Überlauf. Konzept und Review stehen hintereinander (150 min), weil Review nur in die Lücke 13:00–15:50 passt; Warnung mit Ursache `noAlternative`. Mit Erholung 15 min begänne Review um 14:45 und die Warnung entfiele.

## 6. Auslöse-Garantie

**Regel:** `planDay` läuft nur, wenn der Nutzer in „Planen › Tag“ auf „Tag planen“ oder in einer offenen Vorschau auf „Neu berechnen“ tippt.

### 6.1 Absicherung im Code

- Ein einziger Einstieg in der App: `DayPlanner.propose(day:trigger:)`. Der Parameter `trigger` ist ein Wert eines Typs `UserTap`, dessen Initialisierer `fileprivate` in der Datei der Planungsleiste liegt. Anderer Code kann den Einstieg nicht aufrufen, ohne dass der Compiler es meldet.
- `DayPlanner` beobachtet nichts: kein `onAppear`, kein `onChange`, kein `task`, keine Benachrichtigung, kein Timer. Er hat keine Abhängigkeit zu `BackgroundRefresh`, Intents, Widgets oder `AppTools`.
- `PlanningModel.reload()` bleibt lesend und ruft den Planer nicht auf (heutiger Stand: `Tagwerk/Planning/PlanningModel.swift:324–405`).
- Ändern sich Daten, während eine Vorschau offen ist, wird nicht neu gerechnet. Die Vorschau zeigt höchstens einen Hinweis mit dem Knopf „Neu berechnen“.

### 6.2 Absicherung durch Tests

| Test | Aussage |
|---|---|
| Zähler im Planer | Nach `reload()`, nach dem Aktivieren der App, nach dem Anlegen, Ändern und Abschließen einer Aufgabe, nach neuem Termin, nach Änderung der Einstellungen und nach `moveBlock` ist der Zähler 0 und der Vorschlagsspeicher leer. Nach einem Tippen ist er 1. |
| Quelltextwächter | Liest die App-Quellen (Muster `TagwerkTests/ConsentFollowUpTextTests.swift:19–48`) und verlangt, dass `propose(day:` genau an den erlaubten Stellen vorkommt und in keiner Datei unter `AI/AppTools*`, `BackgroundRefresh.swift`, Intents oder Widgets. |
| UI-Test | App öffnen, Tag anzeigen, 3 Sekunden warten: kein Vorschlag, kein Vorschau-Kopf. Nach dem Tippen: Vorschau sichtbar. |
| Offline-Test | Ein KI-Antwortgeber, der jeden Aufruf als Fehler zählt, bleibt über Vorschau, Anwenden und Rückgängig bei 0 Aufrufen. |

Der Quelltextwächter ist eine Stichprobe auf Textebene und kein Beweis; er fängt die naheliegenden Fehler ab (neuer Aufruf in einem `onAppear`).

## 7. Zustandsmodell

| Zustand | Im Kalender | Gespeichert | Sichtbar |
|---|---|---|---|
| Z0 Kein Vorschlag | nichts vom Planer | – | Knopf „Tag planen“ |
| Z1 Vorschau | nichts vom Planer | `SuggestionBatch` mit `origin = rules` | gestrichelte Vorschlagsblöcke, Gründe, Warnungen, Überlauf; „Anwenden“, „Verwerfen“ |
| Z2 Angewendet | Blöcke des Plans | `AppliedDayPlanRecord` | normale Blöcke; Zeile „Plan angewendet … Rückgängig“ |

| Übergang | Auslöser | Wirkung |
|---|---|---|
| Z0 → Z1 | Tippen „Tag planen“ | `planDay`; Ergebnis als Stapel gespeichert; ein vorhandener Stapel desselben Tages wird ersetzt (`Tagwerk/AI/PlanSuggestion.swift:140`). |
| Z1 → Z1 | einzelne Platzierung ablehnen | Vorschlag entfällt, Aufgabe steht mit „Von dir abgelehnt“ im Überlauf. Die übrigen Vorschläge bleiben, wie sie sind. |
| Z1 → Z1 | Vorschlag verschieben | bestehende Funktion (`Tagwerk/AI/AIPlanner+Revision.swift:18`); der Vorschlag gilt als festgehalten. |
| Z1 → Z1 | Tippen „Neu berechnen“ | `planDay` mit festgehaltenen und abgelehnten Vorschlägen. Der Knopf erscheint nur nach Ablehnen, Verschieben oder geänderten Daten. |
| Z1 → Z0 | Tippen „Verwerfen“ | Stapel gelöscht. Nichts wurde geschrieben. |
| Z1 → Z2 | Tippen „Anwenden“ | Jede Platzierung wird gegen frische Daten geprüft (bestehend: `Tagwerk/AI/AIPlanner.swift:517–538`) und dann geschrieben. Was nicht mehr gültig ist, wird nicht geschrieben und im Ergebnis genannt. Der Rückgängig-Stand wird gespeichert. |
| Z2 → Z0 | Tippen „Rückgängig“ | Blöcke des Plans, die seit dem Anwenden unverändert sind, werden gelöscht; vorherige Tageszuweisungen werden wiederhergestellt (`Tagwerk/Planning/PlanStore.swift:37–47`). Manuell geänderte Blöcke bleiben und werden genannt (DT8a). |
| Z2 → Z0 | Tagesende, neuer angewendeter Plan für denselben Tag, oder alle Blöcke des Plans sind gelöscht | Rückgängig-Stand wird entfernt. Der Kalender bleibt unverändert. |

Anwenden ist nicht „alles oder nichts“: Scheitert eine Platzierung an der erneuten Prüfung, werden die übrigen trotzdem geschrieben. Das entspricht dem bestehenden Verhalten der KI-Übernahme (`Tagwerk/AI/AIPlanner.swift:427–514`) und wird im Ergebnis ausgewiesen („4 von 5 angewendet“).

Warnungen der Vorschau werden aus dem jeweils aktuellen Stand der Vorschläge berechnet (`PlanValidator.assess`, Abschnitt 9). Das ist eine Bewertung und keine Planung: Lehnt der Nutzer einen Vorschlag ab oder verschiebt er einen, ändern sich nur die Warnungen, nicht die übrigen Platzierungen. Nach dem Anwenden gibt es keine Warnungen mehr.

Die Vorschau überlebt einen Neustart der App, weil Stapel bereits gespeichert werden (`Tagwerk/AI/PlanSuggestion.swift:98–111`). Sie bleibt dabei Vorschau; nichts wird beim Start angewendet oder neu gerechnet.

## 8. Manuelles Bearbeiten nach dem Anwenden

- Nach dem Anwenden sind die Blöcke gewöhnliche Tagwerk-Blöcke. Verschieben, Dauer ändern und Löschen laufen über die vorhandenen Funktionen (`Tagwerk/Planning/PlanningModel.swift:1437–1454`, `:1457`, `:1473`), die danach nur neu laden.
- Keine dieser Funktionen ruft den Planer auf. Es gibt keine Warnung und keine Rückfrage, wenn der Nutzer zwei anspruchsvolle Blöcke nebeneinanderlegt.
- Die Rückgängig-Zeile nennt, wie viele Blöcke von Hand geändert wurden, und sagt ausdrücklich, dass nichts neu berechnet wird. Ein von Hand verschobener Block trägt bis zum Tagesende eine kleine Markierung.
- Eigene Termine verschiebt der Nutzer wie bisher (`PlanningModel.swift:1049–1069`). Gesperrte Termine lassen sich nicht ziehen (`:1049–1051`) und werden vom Planer nie angefasst (H8).
- Will der Nutzer nach eigenen Änderungen einen neuen Vorschlag, tippt er erneut auf „Tag planen“. Bestehende Blöcke, auch die des vorigen Plans, gelten dann als fest (DT9a); geplant werden nur Aufgaben ohne Block.

## 9. Gemeinsamer `PlanValidator`

```swift
public struct PlanAssessment: Sendable {
    public var accepted: [PlanBlock]        // blocks that pass every hard rule
    public var violations: [PlanViolation]  // hard: the placement is not offered
    public var warnings: [PlanWarning]      // soft: shown, never blocking
    public var cost: PlanCost               // excess quarter hours, rank inversions, total
}

public enum PlanValidator {
    public static func assess(_ output: DayPlanOutput, input: PlanInput,
                              loads: LoadContext, rules: DayPlannerRules) -> PlanAssessment
}
```

- Der harte Teil ist die bestehende Prüfung (`validate(_:input:)`, `Core/AIPlanning.swift:657–714`); sie wird nicht dupliziert, sondern aufgerufen.
- Der weiche Teil ist die Streckenberechnung aus Abschnitt 5.5 über die akzeptierten und die bestehenden Blöcke.
- Regelplaner und KI-Planer rufen dieselbe Funktion auf. Die Kosten beider Ergebnisse sind damit vergleichbar.

| Verstoß | Regelplaner | KI-Planer |
|---|---|---|
| Überschneidung mit Termin (mit Puffer), Fahrzeit, Mittagspause | blockiert | blockiert |
| Überschneidung mit bestehendem oder anderem neuen Block | blockiert | blockiert |
| außerhalb der Arbeitszeit, freier Tag, Vergangenheit | blockiert | blockiert |
| Ende nach Fälligkeit oder Frist | blockiert | blockiert |
| unbekannte Aufgabe, zweiter Block derselben Aufgabe, ungültige Dauer oder Zeit | blockiert | blockiert |
| Summe der Blöcke über der freien Zeit | blockiert | blockiert |
| Belastungsstrecke über F | Warnung, Kosten | Warnung, Kosten |
| einzelner Block länger als F | Warnung | Warnung |
| Rangumkehrung | nur Kosten | nur Kosten |
| Bewegungsblock nicht platziert | Warnung | entfällt (die KI plant ihn nicht) |

Die bestehende weiche Lastregel der Prüfung (`Core/AIPlanning.swift:840–856`) bleibt, wie sie ist. Mit Kandidaten nach DT3a greift sie beim Regelplaner nicht, weil Aufgaben des Tages dort als bevorzugt gelten (`:843–847`); mit DT3b könnte sie Platzierungen des Regelplaners streichen.

## 10. KI

### 10.1 Bestehender KI-Planer

1. `PlanInputTask` erhält `load` und `loadSource`. In den Daten für das Modell steht `load` nur, wenn ein Wert bekannt ist (`Core/AIPlanning.swift:964–1042`).
2. Der Auftragstext erhält einen Absatz, der aus den Einstellungen erzeugt wird (Abwechslung, Fokuslänge, Erholung), mit dem ausdrücklichen Zusatz, dass Zeiten und Fristen vorgehen (`Tagwerk/AI/AIPlanner.swift:615–671`).
3. Nach der harten Prüfung bewertet `PlanValidator.assess` das Ergebnis. Warnungen hängen an den Vorschlägen und erscheinen wie beim Regelplaner.
4. Die heute schon vorgesehene eine Wiederholung bei harten Verstößen (`AIPlanner.swift:133–143`) nennt zusätzlich die weichen Warnungen. Von beiden Antworten gilt die mit weniger harten Verstößen, bei Gleichheit die mit den geringeren Kosten (DT10a). Es gibt keinen zusätzlichen Aufruf allein wegen weicher Regeln.
5. Die P1-Ergänzung (`AIPlanner.swift:189–209`) läuft künftig durch dieselbe Prüfung; eine Ergänzung nach der Frist entfällt (behebt B9).
6. Stapel tragen `origin`. Gespräch und „Alle Vorschläge besprechen“ (`Tagwerk/Planning/AIPlanBar.swift:143–146`) gibt es nur für `ai`.

### 10.2 Optionale KI-Einstufung

- Schalter „Fehlenden Anspruch von der KI schätzen lassen“, Standard aus, nur sichtbar mit KI-Anmeldung.
- Auch eingeschaltet wird nichts ohne Tippen gesendet (bestehender Grundsatz: `Tagwerk/Planning/AIPlanBar.swift:5–6`). Zwei Wege (DT11a): ein Knopf „Anspruch schätzen“ in der Vorschau und in den Einstellungen; außerdem liefert ein KI-Planungslauf die Schätzung für die ohnehin gesendeten Aufgaben mit, analog zu den Dauer-Schätzungen (`Tagwerk/AI/AIPlanner.swift:574–586`).
- Gesendet werden dieselben Felder wie beim Planungslauf (Kennung, Titel, Dauer, Priorität, Fälligkeit). Es entsteht keine neue Datenkategorie. Das ist aus `modelJSON()` abgeleitet und im Plan als Prüfpunkt geführt.
- Schätzungen werden mit Quelle KI gespeichert, in der Oberfläche gekennzeichnet und durch jede manuelle Angabe ersetzt. Sie überschreiben nie einen manuellen Wert oder einen Listenstandard.
- Ohne Netz oder ohne Anmeldung ist der Knopf deaktiviert und erklärt warum. Der Regelplaner arbeitet dann mit den vorhandenen Werten weiter; unbekannt bleibt unbekannt.
- Wird der Schalter ausgeschaltet, bleiben gespeicherte Schätzungen liegen, gehen aber nicht mehr in die Auflösung ein (Abschnitt 4.2, Zeile 3).

## 11. Einstellungen

Ort: „Einstellungen › Planung › Tagesplaner“ (bestehender Abschnitt: `Tagwerk/Settings/PlanningSettingsSection.swift:13–33`).

| Einstellung | Werte | Standard (DT13) | Wirkung |
|---|---|---|---|
| Abwechslung | aus · leicht · stark | leicht | Gewicht w in den Kosten (0, 2, 6) |
| Fokuslänge | 45 bis 180 min in Schritten von 15 | 90 min | F |
| Erholung nach einer Fokusstrecke | aus · 10 · 15 · 20 · 30 min | aus | E; freigelassene Zeit, kein Kalendereintrag |
| Bewegungsblock | aus · an | aus | zusätzlicher Vorschlag am Tag |
| – Dauer | 15 bis 90 min | 30 min | |
| – Zeitfenster | von, bis | 15:00–17:00 | frühester Start, spätestes Ende |
| – Wochentage | Auswahl | Mo–Fr | |
| Standard-Anspruch je Liste | je Liste: keine Angabe · niedrig · mittel · hoch | keine Angabe | Quelle „abgeleitet“ |
| Fehlenden Anspruch von der KI schätzen lassen | aus · an | aus | Abschnitt 10.2 |

Unter den Einstellungen steht der Satz: „Der Tagesplaner rechnet nur, wenn du auf ‚Tag planen‘ tippst.“

Der Bewegungsblock wird beim Anwenden als Eintrag im Plan-Kalender mit der Adresse `tagwerk://recovery/<Tag>` geschrieben. Er ist kein Aufgabenblock (`TaskLinkURL.parse` liefert für diese Adresse nichts; `Core/TaskLinkURL.swift:3–25`) und verhält sich damit wie ein eigener Termin: verschiebbar, löschbar, zählt als belegt. Dass die Kapazitätsrechnung ihn wie einen Termin mit Puffer behandelt, ist aus dem Code abgeleitet und nicht verifiziert.

## 12. Oberfläche

Siehe Mockups. Kernpunkte:

- **Tag, vorher (a):** In der Kapazitätskarte stehen zwei Knöpfe nebeneinander: „Tag planen“ (Regeln, ohne KI) und „Mit KI planen“. Darunter ein Satz, dass ohne Tippen nichts geplant wird. Der Regelknopf ist auch ohne KI-Anmeldung da (B17).
- **Vorschau (b):** Kopf „Vorschlag für heute · nach Regeln, ohne KI“. Vorschlagsblöcke gestrichelt wie KI-Vorschläge, aber ohne Funkeln-Symbol. Je Block Anspruch, Grund und die Knöpfe Übernehmen und Ablehnen. Gesperrte Termine mit Schloss. Warnungen als eigene Zeile mit Symbol und Text. Überlauf als Liste mit Grund. Unten „Anwenden (n)“ und „Verwerfen“.
- **Angewendet (c):** Zeile „Plan angewendet 08:31 · 5 Blöcke · Rückgängig“. Von Hand verschobene Blöcke tragen eine Markierung; die Zeile sagt, dass nicht neu gerechnet wird.
- **Editor (d):** Zeile „Anspruch“ unter Priorität und Dauer (`Tagwerk/Editor/TaskEditorView.swift:118–125`), vier Werte, darunter die Quelle.
- **Einstellungen (e):** Abschnitt 11.

## 13. Barrierefreiheit

- **VoiceOver, Vorschlagsblock:** ein Element mit vollständiger Aussage, zum Beispiel „Vorschlag: Konzept schreiben, 13 Uhr bis 14 Uhr 30, Anspruch hoch. Grund: nächste nach Rang, erste passende Lücke.“ Übernehmen, Ablehnen und Verschieben als Aktionen des Elements.
- **VoiceOver, gesperrter Termin:** „gesperrt, wird nicht verschoben“ als Teil der Beschriftung, nicht nur als Symbol.
- **Warnungen** bestehen immer aus Symbol und Text; Farbe allein trägt keine Information. Anspruchsstufen erscheinen als Wort, die Farbe ist Zusatz.
- **Zustandswechsel werden angesagt:** „Vorschlag mit 5 Blöcken, 1 Warnung, 1 Aufgabe nicht eingeplant“, „Plan angewendet, Rückgängig verfügbar“, „Plan zurückgenommen, 1 geänderter Block bleibt“.
- **Keine Zeitgrenze:** Die Rückgängig-Zeile bleibt stehen (DT8a). Das entlastet Nutzer, die für eine 6-Sekunden-Kapsel zu langsam wären.
- **Dynamic Type:** Die Knopfreihe bricht bei großen Schriftgraden untereinander um. Die Auswahl des Anspruchs wechselt bei Bedienungshilfen-Größen von der Segmentleiste auf ein Menü. Gründe und Warnungen umbrechen und werden nicht abgeschnitten. Im Zeitraster zeigt ein kurzer Block nur den Titel; Grund und Knöpfe stehen dann im Detailblatt.
- **Trefferflächen** mindestens 44 pt, auch für Übernehmen und Ablehnen im Block (wie bei KI-Vorschlägen, `Tagwerk/Planning/SuggestionViews.swift:197`).
- **Kontrast:** Es werden die vorhandenen Textfarben für Violett, Orange und Sekundärtext verwendet; neue Farben werden nicht eingeführt. Die neuen Ansichten gehen in das bestehende Audit der UI-Tests.
- **Bewegung reduzieren:** kein Einfliegen der Vorschlagsblöcke; Wechsel ohne Animation.

## 14. Tests

Die Abnahmetests mit Eingaben und exakt erwarteten Ergebnissen stehen im Umsetzungsplan (Abschnitt „Abnahmetests“). Überblick:

- reine Regeln (TagwerkCore): Fokusblöcke, enge Frist, gesperrte Termine, Überlauf, unbekannter Anspruch, Gleichstand, Erholung, bestehender Block, leicht gegen stark, Bewegungsblock, Determinismus, mehr als sieben Aufgaben, Selbstprüfung gegen die harte Prüfung;
- Ablauf in der App: nur per Knopfdruck, Vorschau schreibt nichts, Anwenden und Rückgängig, manuelles Verschieben ohne Neuplanung, ohne Netz, Rückgängig lässt geänderte Blöcke stehen, veraltete Vorschau, einzelne Platzierung ablehnen;
- KI-Planer: gemeinsame Prüfung, Warnungen, P1-Ergänzung;
- Oberfläche: UI-Tests für die fünf Ansichten in hell, dunkel und mit großer Schrift.

## 15. Risiken

| Nr. | Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|---|
| R1 | Der Nutzen der Abwechslungsregel ist nicht belegt. Die Gewichte sind Setzungen; ob Nutzer mit dem Ergebnis besser arbeiten, zeigt dieser Entwurf nicht. | hoch | Standard „leicht“; Wirkung an Beispielen erklärt; Gerätetest mit echten Tagen; Zahlen an einer Stelle im Code. |
| R2 | Kaum jemand stuft Aufgaben ein. Dann rechnet der Planer nur nach Rang, und die Funktion wirkt wie ein „Nächster freier Block“ mit Vorschau. | hoch | Listenstandard, Schnelleinstufung, Hinweis in der Vorschau, optionale KI-Schätzung. |
| R3 | Termine zählen als Entlastung. Ein Tag mit anstrengenden Meetings wird als entspannt bewertet. | mittel | Im Text der Einstellungen benennen; spätere Erweiterung „Anspruch je Kalender“. |
| R4 | Zwei Suchverfahren (bis 7, ab 8 Kandidaten) können bei ähnlichen Tagen unterschiedlich gute Pläne liefern. | mittel | Im Dokument benannt; Warnung nennt die Ursache `notExhaustive`; Test mit 8 Kandidaten gegen die vollständige Suche als Vergleich. |
| R5 | Laufzeit bei 25 Kandidaten ungemessen. | mittel | Laufzeittest; Rechnung außerhalb des Hauptthreads; Rückfall auf höchstens 8 Durchgänge. |
| R6 | Ein Rückgängig-Stand verweist auf Kalendereinträge, die anderswo geändert wurden (anderes Gerät, Kalender-App). | mittel | Rückgängig löscht nur Einträge, die nach Aufgabe, Start und Dauer unverändert sind. Ob die Kennung eines Eintrags jede Änderung übersteht, ist nicht verifiziert; der Abgleich stützt sich deshalb zusätzlich auf Aufgabe und Zeit. |
| R7 | Verwechslung von Regel- und KI-Vorschlag. | mittel | Unterschiedliche Kopfzeile und Symbolik; `origin` am Stapel; nie beide Stapel für denselben Tag zugleich. |
| R8 | Die Übernahmefunktionen liegen im `AIPlanner`. Dass sie ohne KI-Anmeldung arbeiten, ist aus dem Code abgeleitet (kein Modellaufruf im Pfad `AIPlanner.swift:253–316`), aber nicht verifiziert. | mittel | Erster Schritt im Strang S3 ist ein Test dafür; bei Bedarf Auslagerung in einen eigenen Typ. |
| R9 | Drei regelbasierte Platzierungen mit drei Reihenfolgen (W11). | niedrig | Folgearbeit: „In den nächsten freien Block“ und die P1-Ergänzung auf den Rang aus Abschnitt 5.3 umstellen. |
| R10 | Der Begriff „Anspruch“ wird nicht verstanden. | niedrig | Erklärzeile im Editor; DT1. |
| R11 | Sommerzeitwechsel: Verstrichene Minuten und Uhrzeit weichen ab. | niedrig | Rechnung in verstrichenen Minuten wie im Bestand; eigener Test am Umstellungstag. |

## 16. Offene Entscheidungen

Empfohlen ist jeweils die erste Variante (a), sofern nicht anders vermerkt.

| Kürzel | Frage | Empfehlung | Alternativen |
|---|---|---|---|
| DT1 | Wie heißt das Feld in der Oberfläche? | **DT1a „Anspruch“** (niedrig, mittel, hoch). Kurz, kollidiert nicht mit „Aufwand“ = Dauer (W3). | DT1b „Kognitiver Aufwand“ (wörtlich nach Auftrag, aber doppeldeutig) · DT1c „Energie“ (geläufig, aber die Skala kehrt sich gedanklich um) |
| DT2 | Was gilt ohne Einstufung? | **DT2b neutral plus Standard je Liste.** Ohne Angabe weder Last noch Entlastung; Listen können einen Standard tragen. | DT2a nur neutral (weniger Umfang, aber R2 bleibt) · DT2c Schätzung aus Dauer und Priorität (verworfen, Abschnitt 4.2) |
| DT3 | Welche Aufgaben plant der Knopf? | **DT3a Aufgaben des Tages ohne Block** (zugewiesen, fällig, überfällig). Vorhersehbar: geplant wird, was auf dem Tag steht. | DT3b dieselbe Auswahl wie die KI (Kern plus Auffüllen, B14): füllt den Tag mit Aufgaben, die der Nutzer dem Tag nicht zugewiesen hat |
| DT4 | Wie heißen die beiden Knöpfe? | **DT4a „Tag planen“ für die Regeln; der KI-Knopf heißt künftig „Mit KI planen“** (wie im Kontextmenü). | DT4b KI behält „Tag planen“, der neue heißt „Tag ordnen“ · DT4c ein Knopf „Tag planen“ mit Auswahl „Nach Regeln / Mit KI“ (ein Tippen mehr) |
| DT5 | Werden lange Aufgaben am Tag zerlegt? | **DT5a nein.** Ein Block je Aufgabe und Tag, Dauer nach der bestehenden Tagesanteil-Regel. | DT5b Zerlegen in Blöcke der Fokuslänge mit Erholung dazwischen; verlangt eine Lockerung der Prüfregel aus B12 für beide Planer |
| DT6 | Wie wird Erholung umgesetzt? | **DT6a beides, beides abschaltbar:** kurze Erholung als freigelassene Zeit; optionaler Bewegungsblock als eigener Kalendereintrag. | DT6b nur freigelassene Zeit · DT6c in Version 1 weglassen |
| DT7 | Was gilt für den Bewegungsblock an vollen Tagen? | **DT7a nur, wenn Platz bleibt** (niedrigster Rang; sonst Hinweis). Aufgaben und Fristen gehen vor. | DT7b Vorrang vor allen Aufgaben ohne Frist mit Uhrzeit; verdrängt an vollen Tagen Aufgaben (Beispiel AT‑10c) |
| DT8 | Wie lange und wie weit gilt Rückgängig? | **DT8a dauerhaft bis zum Tagesende oder zum nächsten angewendeten Plan; entfernt nur unveränderte Blöcke.** | DT8b nur die Kapsel wie heute (6 s) · DT8c dauerhaft, entfernt auch von Hand geänderte Blöcke |
| DT9 | Darf der Planer bestehende Tagwerk-Blöcke umstellen? | **DT9a nein.** Bestehende Blöcke sind fest; der Planer ergänzt nur. | DT9b nur Blöcke aus einem früheren Planerlauf · DT9c alle Tagwerk-Blöcke des Tages |
| DT10 | Wie geht der KI-Planer mit weichen Regeln um? | **DT10a anzeigen, in die ohnehin vorgesehene Wiederholung aufnehmen, die bessere Antwort wählen.** | DT10b eigener zweiter Aufruf allein wegen weicher Regeln (langsamer, teurer) · DT10c KI-Ergebnis lokal umordnen (das Ergebnis ist dann nicht mehr das der KI) |
| DT11 | Umfang der KI-Einstufung? | **DT11a aus als Standard; auf Knopfdruck und als Beigabe zum KI-Planungslauf.** | DT11b nur als Beigabe zum KI-Planungslauf · DT11c nicht in Version 1 |
| DT12 | Weitere Auslöser? | **DT12a keine.** Nur der Knopf. | DT12b zusätzlich ein Assistent-Werkzeug mit Bestätigung, analog `plan_period` |
| DT13 | Standardwerte? | **DT13a Abwechslung leicht, Fokuslänge 90 min, Erholung aus, Bewegungsblock aus.** Ohne Einstufungen ändert „leicht“ nichts. | DT13b Abwechslung aus (der Nutzer muss die Regel erst einschalten) |

## 17. Nicht verifiziert

- Dass `accept` und `acceptAll` ohne KI-Anmeldung arbeiten (R8).
- Dass die Kennung eines Kalendereintrags jede Änderung übersteht (R6).
- Dass ein Eintrag mit `tagwerk://recovery/…` in Kapazität und Zeitraster wie ein eigener Termin behandelt wird (Abschnitt 11).
- Dass ältere App-Versionen eine Sicherung mit zusätzlichen Sammlungen lesen (Abschnitt 4.5).
- B9 ist aus dem Code abgeleitet und nicht im Lauf beobachtet.
- Laufzeit des Planers auf dem Gerät (R5).
- Sämtliche Aussagen zur Wirkung der Abwechslung auf Menschen. Der Entwurf stützt sich auf keine Literaturquelle; die Regel ist eine vom Nutzer einstellbare Vorliebe.
