# „Warte auf“: Plan für delegierte und von Rückmeldungen abhängige Aufgaben

Stand: 12. Dezember 2026. Status: entschieden (12.12.2026: alle Empfehlungen WA1a–WA13a angenommen), nichts ist gebaut. Code-Stand der Befunde: `79eaaee1`; seither ist Freunde S2 (#435) gemerged.
Mockups: `docs/superpowers/mockups/2026-12-12-warte-auf-mockups.html` (Kürzel WA1–WA13 wie in Abschnitt 7). Umsetzungsplan: `docs/superpowers/plans/2026-12-12-warte-auf.md`.
Alle Pfade ohne Präfix liegen unter `app/`.

## 0. Kurzfassung

- **Empfehlung:** ein Warte-Vermerk als Tagwerk-eigener Seitenspeicher für alle drei Quellen (Alternative A), sichtbar als zwei Abschnitte in der bestehenden Aufgabenliste („Nachfassen“ oben, „Warte auf“ unten, einklappbar). Kein neuer Tab, kein neues Filtersegment, keine Schreibzugriffe auf Erinnerungen oder GitHub.
- **Eine Regel für alle Stellen:** Eine Aufgabe *ruht*, solange sie einen Vermerk trägt und weder ihr Nachfassdatum noch ihre eigene Fälligkeit erreicht ist. Ruhende Aufgaben verschwinden aus „Heute“, „Überfällig“, „Ungeplant“, der KI-Planung und den Fokus-Vorschlägen; alles andere verhält sich wie eine normale Aufgabe mit Kennzeichen.
- **Preis der Empfehlung:** Der Vermerk ist nur in Tagwerk auf diesem iPhone sichtbar. Die Erinnerungen-App und github.com zeigen die Aufgabe unverändert, Alarme der Erinnerungen-App klingeln weiter.

Begriffe, wie sie dieser Plan verwendet:

| Begriff | Bedeutung |
|---|---|
| Warte-Vermerk | Tagwerk-eigener Datensatz zu einer Aufgabe: optionale Person, optionales Nachfassdatum, optionale Notiz „worauf“ |
| wartend | die Aufgabe trägt einen Vermerk |
| ruhend | wartend **und** Nachfassdatum fehlt oder liegt nach heute **und** Fälligkeit fehlt oder liegt nach heute |
| Wiedervorlage fällig | wartend und Nachfassdatum ≤ heute |
| losgelöst | Vermerk, dessen Aufgabe in den Listen einer vollständig geladenen Quelle nicht mehr vorkommt |

## 1. Ist-Stand

Aus dem Quelltext gelesen, nicht aus der Dokumentation übernommen.

| Bereich | Befund | Folge für „Warte auf“ |
|---|---|---|
| Gemeinsames Modell | `Packages/TagwerkCore/Sources/TagwerkCore/TaskItem.swift`: `TaskItem` kennt Titel, Notiz, Fälligkeit, Priorität, Aufwand, Container, `version`, Labels und Assignees (nur GitHub), `statuses` (GitHub-Project-Status je Board), `recurrence`. Kein Warte-, Delegations- oder Wiedervorlagefeld. `TaskEdit.swift` hat entsprechend kein solches Feld. | Entweder Modell und alle drei Provider erweitern oder daneben speichern. |
| Provider | `TaskProvider.swift`: `apply(edit, expectedVersion)`, `task(id:)`, `isListed`/`unlistedReason` (`.handedOver`, `.noProject`, `.doneInSelection`), `addComment` nur GitHub. | Ein Seitenspeicher braucht keine Provider-Änderung. `task(id:)` kann später einzelne Issues nachladen. |
| Aufgabenliste | `Tagwerk/Tasks/TaskListModel.swift:6`: `TaskFilter` = Alle / Erinnerungen / GitHub / Lokal, reiner Quellenfilter; `sections` (Zeile 162) gruppiert nach Fälligkeit (`TaskSections.swift`: Überfällig … Ohne Datum). `TaskListView.swift:37` zeigt den segmentierten Filter nur bei mehr als zwei Filtern; am Kopf stehen vier Einstiegszeilen (Einkaufsliste, Projektfortschritt, Notizen, Bible Study; `TasksEntrySection.swift`), eine fünfte („Freunde“, Entscheidung KA1a) ist mit #435 gemerged. | Ein fünftes Segment mischt Quelle und Zustand; eine weitere Kopfzeile schiebt die Aufgaben weiter nach unten. |
| Zeile und Menü | `TaskRow.swift` (Unterzeile: Fälligkeit · Liste · Status · Erinnerungs-Marke), `TaskContextMenu.swift` (Abschnitte „Einplanen · nur in Tagwerk“, „Fälligkeit · ändert die Quelle“, „Status · ändert GitHub“). Wischen: links Erledigt/Heute, rechts Verschieben/Löschen. | Kennzeichen passt in die Unterzeile; ein Abschnitt „Warte auf · nur in Tagwerk“ folgt dem vorhandenen Muster. |
| Rückgängig | `Tasks/UndoCenter.swift`: genau eine Kapsel (`Notice` mit Beschriftung, Aktion, Ablauf). „Vergeben“ nutzt sie über `HandedOverNotice.swift`. | Setzen und Beenden des Vermerks bekommen dieselbe Kapsel. |
| „Heute“ | Es gibt keinen Heute-Tab (`App/RootView.swift:58–83`: Planen, Aufgaben, Erfassen, Einstellungen). „Heute“ entsteht an fünf Stellen: Abschnitte „Überfällig“/„Heute“ in Aufgaben; Tagesseite in Planen (`Planning/PlanningModel.swift:2103` `openToday`, Zeile 396 `overdue`, „Von heute übrig“, `DayView.swift:406` `TaskSections`); Schublade und Widget „Ungeplant“ (Zeile 391, `UnplannedRule.swift`, `snapshotUnplanned` Zeile 563); Uhr (`WatchSnapshot.swift:126`: überfällig + heute); Fokus-Vorschläge des Tagesstarts (`RoutineSchedule.swift:331`). | Alle lesen `taskList.items`. Eine zentrale Regel muss an jeder dieser Stellen greifen, sonst taucht eine „ausgeblendete“ Aufgabe an anderer Stelle wieder auf. |
| Weitere Leser von `taskList.items` | Mitteilungen (`Notifications/NotificationScheduler.swift:161`, Plan in `NotificationPlan.swift`), KI-Planung (`AI/AIPlanner.swift:730`), Assistent (`AI/AppTools.swift:169`, `summary` Zeile 420), Suche (`App/AppEnvironment.swift:1084`), Notiz-Vorschläge (`Routines/NoteSuggestionContext.swift:37`). | Je Leser ist zu entscheiden, ob ruhende Aufgaben zählen (Abschnitt 4.4). |
| Seitenspeicher-Muster | `Planning/DayAssignment.swift` (`@Attribute(.unique) var taskKey`, „never written to the source“), `Planning/EventTaskLink.swift`, `Reminders/ReminderOverrideRecord.swift`, `Planning/DeadlineMarks.swift` (merkt sich Titel und Fremdkennung, meldet verwaiste Marken statt sie still zu löschen). Aufräumen: `PlanStore.prune(keeping:)`, nur für vollständig geladene Quellen (`PlanningModel.swift:2302`), mit Wiederherstellung nach „Rückgängig“. | Das Muster ist erprobt und deckt genau den Fall „Daten, die die Quelle nicht hat“. |
| Schema und Sicherung | `Persistence/ModelContainerFactory.swift` (feste Modell-Liste), Schemaregel „optional oder Default“ (`LocalTask.swift`), `Backup/BackupCoverage.swift` + `BackupDTOs.swift` (jedes Modell gesichert oder begründet ausgenommen, Vollständigkeitstest). | Ein neues Modell braucht einen `BackupEntity`-Wert. |
| Lokale Aufgaben | `Persistence/LocalTask.swift`, `LocalTaskProvider.swift` (SwiftData, `revision` als Version). Frei erweiterbar. | Eigene Felder wären möglich, bringen gegenüber dem Seitenspeicher aber nichts (beides liegt im selben Store). |
| Erinnerungen | `Packages/RemindersKit/Sources/RemindersKit/ReminderRecord.swift`: Tagwerk liest und schreibt Titel, Notiz, Fälligkeit, Priorität, Liste, Wiederholung, Alarme. Die URL wird nicht abgebildet (`ReminderMapping.swift:37`), Tags und Markierung bietet die öffentliche EventKit-API nicht. Kennung ist `calendarItemIdentifier` (`EventKitGateway.swift:357`), also gerätegebunden. | Kein sauberes natives Feld für „wartet“, Person oder Nachfassdatum. |
| GitHub | Sichtbar ist ein Issue nur, wenn es offen, mir zugewiesen und in mindestens einem Projekt nicht „Done“ ist (`GitHubKit/GitHubMapping.swift:115`). Entferne ich mich als Assignee, verlässt es die Listen (`GitHubTaskProvider.swift:375`, Kapsel „Vergeben“), geplanter Tag und künftige Blöcke werden gelöscht (`PlanningModel.swift:968`). „Blockiert“ kennt nur der Projektfortschritt (`TagwerkCore/ProjectProgress.swift:146`: natives „Blocked by“ oder Status „Blocked“), nicht die Aufgabenliste. Offline ist GitHub nur lesbar (`TaskWriteError.offline`). | Delegieren per Assignee-Wechsel lässt das Issue heute spurlos verschwinden: genau die Lücke, die „Warte auf“ schließen soll. |
| Personen | `Friends/FriendRecords.swift`: `FriendRecord` (Name, optional `contactIdentifier`, keine Telefonnummern oder Adressen). Entscheidung vom 12.12.: Freunde bleiben für Assistent und KI unsichtbar (`docs/superpowers/specs/2026-12-12-contact-visit-reminders-design.md`). | Freunde eignen sich als Vorschlagsquelle (Speicher und Oberfläche vorhanden, #435); Namen dürfen nicht an die KI gehen. |
| Mitteilungen | 64 Plätze, davon 44 für Aufgaben und Deadlines (`TagwerkCore/NotificationBudget.swift`). | Eine Wiedervorlage-Mitteilung muss sich dieses Kontingent teilen. |

Nicht geprüft und daher als Annahme markiert: ob EventKit die Zuweisung geteilter Erinnerungen lesbar macht. Die öffentliche API hat dafür nach meinem Kenntnisstand kein Feld; der Plan verlässt sich nicht darauf.

## 2. Alternativen

### A · Tagwerk-eigener Warte-Vermerk für alle Quellen (Empfehlung)

Ein neues SwiftData-Modell `WaitingMark`, geschlüsselt über `TaskID.key` wie `DayAssignment`. Keine Quelle wird geschrieben. Die Liste und alle „Heute“-Stellen lesen den Vermerk über eine gemeinsame reine Regel.

- **Vorteile:** ein Verhalten für Lokal, Erinnerungen und GitHub; funktioniert offline und im Nur-lesen-Zustand von GitHub; keine Konflikte mit `version`, weil nichts an der Quelle geändert wird; „Rückgängig“ ist vollständig, weil nur lokale Daten betroffen sind; nichts wird für andere Personen sichtbar, also sicher gegen ungewollte Außenwirkung; folgt einem viermal erprobten Muster samt Sicherung.
- **Nachteile:** außerhalb von Tagwerk unsichtbar (Erinnerungen-App, Mac, github.com); kein Geräteabgleich; Vermerke an Erinnerungen überleben einen Gerätewechsel nicht zugeordnet (Kennung gerätegebunden); Alarme, die in der Erinnerungen-App liegen, lassen sich nicht pausieren.

### B · Quellennative Abbildung

Lokal über Felder an `LocalTask`; Erinnerungen über eine eigene Liste „Warte auf“ oder einen Marker in der Notiz, Nachfassdatum als Fälligkeit; GitHub über ein Label oder den Project-Status „Blocked“.

- **Vorteile:** auf anderen Geräten und für das Team sichtbar; Erinnerungen synchronisieren über iCloud.
- **Nachteile:**
  - Drei Implementierungen mit drei Fehlerbildern; Person und Nachfassdatum haben in keiner Fremdquelle ein eigenes Feld.
  - Erinnerungen: Umziehen in eine Liste verliert die Herkunftsliste; ein Notiz-Marker verändert Nutzertext; das Nachfassdatum als Fälligkeit überschreibt die echte Frist.
  - GitHub: ein Label muss im Repository existieren (Schreibrecht nötig), „Blocked“ gibt es nicht in jedem Projekt, Statuswechsel lösen Projekt-Automationen aus und sind für das Team sichtbar. Das ist keine Nachricht, aber eine Außenwirkung, die der Auftrag ausschließen will.
  - Jede Zustandsänderung ist ein Quellenschreibzugriff: offline nicht möglich, konfliktanfällig (`expectedVersion`), „Rückgängig“ nur als zweiter Schreibzugriff.
  - Der wichtigste Fall, ein an andere vergebenes Issue, bleibt ungelöst: es ist danach gar nicht mehr in den Listen.

### C · Hybrid: A als Wahrheit, dazu ausdrücklich ausgelöste Quellenaktionen

Wie A; zusätzlich bietet das Sheet je Quelle optionale, vom Nutzer einzeln bestätigte Schritte an, zum Beispiel „Status in ‚Tagwerk‘ auf Blocked setzen“ (nur wenn das Projekt eine solche Stufe hat).

- **Vorteile:** behält alle Vorteile von A; macht den Zustand dort sichtbar, wo es der Nutzer will.
- **Nachteile:** zweite Wahrheit (Vermerk und Status können auseinanderlaufen, etwa wenn jemand den Status auf GitHub zurücksetzt); zusätzliche Fehlerpfade; für Erinnerungen gibt es keine unschädliche Entsprechung.

### Bewertung

| Kriterium | A | B | C |
|---|---|---|---|
| Einheitlich über alle Quellen | ja | nein | ja |
| Offline und bei GitHub-Cache nutzbar | ja | nein | ja (ohne Zusatzschritt) |
| Außerhalb von Tagwerk sichtbar | nein | teilweise | nur auf Wunsch, nur GitHub |
| Risiko ungewollter Außenwirkung | keines | vorhanden | gering, je Schritt bestätigt |
| Aufwand | klein bis mittel | groß | mittel |
| Vollständiges „Rückgängig“ | ja | nein | ja für den Vermerk |

**Empfehlung: A für das MVP.** C ist die natürliche zweite Stufe, sobald klar ist, ob die fehlende Sichtbarkeit auf GitHub im Alltag stört. B wird nicht empfohlen: Die Abbildung ist je Quelle verlustbehaftet und löst den Delegationsfall bei GitHub nicht.

## 3. MVP und Nicht-Ziele

**MVP**

1. Vermerk setzen, ändern und beenden für lokale Aufgaben, Erinnerungen und GitHub-Issues (auch im Offline-Cache).
2. Felder: Person (optional), Nachfassdatum (optional, Tag ohne Uhrzeit, Schnellwahl), Notiz „worauf“ (optional).
3. Aufgabenliste: Abschnitt „Nachfassen“ für fällige Wiedervorlagen oben, Abschnitt „Warte auf“ für ruhende Aufgaben unten (einklappbar, Zustand wird gemerkt). Der Quellenfilter wirkt auf beide.
4. Ruhende Aufgaben sind aus allen „Heute“-Stellen ausgeblendet (Liste in 4.4).
5. Aktionen: „Antwort erhalten“, „Nachfassen verschieben“, „Zurück in den Ablauf“, „Vermerk bearbeiten“; jeweils mit Kapsel „Rückgängig“.
6. Tagesseite in Planen: Abschnitt „Nachfassen“ für heute fällige Wiedervorlagen und eine Zeile „n wartende Aufgaben ruhen“.
7. Eine lokale Mitteilung am Nachfasstag (abschaltbar).
8. Losgelöste Vermerke bleiben als Hinweiszeile sichtbar, bis man sie entfernt.
9. Sicherung und Wiederherstellung des Vermerks.

**Nicht-Ziele dieser Runde**

- Kein Versand nach außen: keine Mail, keine iMessage, kein GitHub-Kommentar, keine Erwähnung, keine Zuweisung, kein Label- oder Statuswechsel.
- Keine Schreibzugriffe auf Erinnerungen oder GitHub durch den Vermerk selbst.
- Keine wiederkehrenden Aufgaben (der Eintrag wird dort nicht angeboten).
- Keine Uhrzeit am Nachfassdatum, keine Wiederholung des Nachfassens.
- Keine Auswertung („wie lange gewartet“, Rangliste je Person), kein Eintrag in die Freunde-Historie.
- Keine Uhr-Oberfläche, kein eigenes Widget, keine Siri-Aktion, keine Schreibwerkzeuge für den Assistenten.
- Kein Nachladen des Zustands vergebener Issues (Stufe 2).
- Kein Geräteabgleich (die App hat keinen).

**Stufe 2, bewusst vorgemerkt**

- Vergebene Issues weiterverfolgen: Kapsel „Vergeben“ bekommt „Nachhalten …“; losgelöste GitHub-Vermerke laden ihren Zustand einzeln über `GitHubTaskProvider.task(id:)` nach („geschlossen von …“).
- Optionaler GitHub-Schritt „Status auf Blocked“ (Alternative C).
- Suche nach Person und Warte-Notiz; Gruppierung nach Person.
- Schalter „Wartet auf …“ schon beim Anlegen (`NewTaskSheet`).

## 4. Auswirkungen

### 4.1 Datenmodell

Neues Modell (Skizze), eingetragen in `ModelContainerFactory.schema`:

```swift
/// A waiting mark of a task (Tagwerk only; never written to the source).
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class WaitingMark {
    /// `TaskID.key`: "local:<uuid>", "reminders:<calendarItemIdentifier>", "github:<issue node id>".
    @Attribute(.unique) var taskKey: String
    /// Display name of the person; empty when nobody is named.
    var personName: String = ""
    /// `FriendRecord.id` when the person was picked from "Freunde"; the name stays when the friend is deleted.
    var friendID: UUID?
    /// What the user is waiting for.
    var note: String = ""
    /// Follow-up day; all three `nil` means no follow-up date.
    var followUpYear: Int?
    var followUpMonth: Int?
    var followUpDay: Int?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// Snapshot for a mark whose task left the lists.
    var title: String = ""
    var containerName: String = ""
    var urlString: String?
    /// Set when the task was first missing from a completely loaded source.
    var detachedSince: Date?
}
```

Dazu `WaitingStore` (wie `PlanStore`/`EventLinkStore`: lesen, setzen, entfernen, aufräumen) und in `TagwerkCore` die reine Regel:

- ruhend ⇔ Vermerk vorhanden ∧ (Nachfassdatum fehlt ∨ Nachfassdatum > heute) ∧ (Fälligkeit fehlt ∨ Fälligkeitstag > heute)
- Wiedervorlage fällig ⇔ Vermerk vorhanden ∧ Nachfassdatum ≤ heute

Verglichen wird tagesgenau im Kalender `Calendar.tagwerk`; eine Fälligkeit „heute 15:00“ holt die Aufgabe schon ab Tagesbeginn zurück.

Neue Einstellungen in `AppSettings` (mit Default): Abschnitt aufgeklappt (aus), Mitteilung zur Wiedervorlage (an), Vorauswahl in Tagen (3).

**Schlüssel und Lebenszyklus**

| Ereignis | Verhalten des Vermerks |
|---|---|
| Aufgabe in Tagwerk erledigt oder gelöscht | Vermerk wird mit entfernt. „Rückgängig“ der Erledigung stellt ihn wieder her (gleiches Verfahren wie `droppedAssignments`). |
| Aufgabe verschwindet außerhalb von Tagwerk (in Erinnerungen erledigt/gelöscht, Issue geschlossen) | Beim nächsten vollständigen Laden der Quelle wird der Vermerk losgelöst: Hinweiszeile aus dem gespeicherten Titel, einzige Aktion „Vermerk entfernen“ (GitHub zusätzlich „Auf GitHub öffnen“). Kein stilles Löschen. |
| Issue an andere vergeben (ich bin kein Assignee mehr) | Wie oben, Text „Vergeben · nicht mehr in deinen Listen“. Der Vermerk mit Nachfassdatum bleibt nutzbar, der Zustand des Issues ist im MVP nicht aktuell (Stufe 2). |
| Quelle nicht geladen, offline, abgemeldet | Vermerke der Quelle bleiben unangetastet; nichts wird losgelöst (gleiche Vorsicht wie `pruneAssignments`). |
| Aufgabe taucht wieder auf (z. B. wieder zugewiesen) | `detachedSince` wird gelöscht, die Zeile ist wieder normal. |
| Titel, Liste oder URL ändern sich | Der Schnappschuss wird bei jedem Laden aus der Aufgabe aufgefrischt. |
| Freund wird gelöscht | `personName` bleibt, `friendID` zeigt ins Leere und wird ignoriert. |
| Aufgabe wird ruhend (Vermerk gesetzt oder Nachfassen in die Zukunft verschoben) | Der geplante Tag ab heute wird entfernt; über künftige Zeitblöcke entscheidet der Nutzer im Sheet (WA7). |

**Konflikte mit `version`:** Der Vermerk schreibt nie in die Quelle, also gibt es für Setzen, Ändern und Beenden keinen Versionsvergleich und keinen Konfliktdialog. Aktionen, die zusätzlich die Quelle ändern („Erledigt“ aus dem Antwort-Dialog, Fälligkeit verschieben), laufen unverändert über `TaskListModel` mit `expectedVersion` und den vorhandenen Meldungen.

**Sicherung:** `WaitingMarkBackup: BackupEntity` in `BackupDTOs.swift`, als optionale Liste in `BackupEntities` (ältere Dateien lassen die Vermerke des Geräts unberührt, wie bei den Fokus-Daten). Wiederherstellung auf einem anderen Gerät: Schlüssel von lokalen Aufgaben und GitHub passen; Vermerke an Erinnerungen werden dort als losgelöst angezeigt, weil `calendarItemIdentifier` gerätegebunden ist. Das entspricht dem heutigen Verhalten von `DayAssignment`, mit dem Unterschied, dass der Titel sichtbar bleibt.

**Abgleich:** keiner. Vermerke leben auf diesem iPhone.

### 4.2 UX

**Einstieg (kein neuer Tab, kein neues Segment)**

- Kontextmenü (`TaskContextMenu`): neuer Abschnitt „Warte auf · nur in Tagwerk“ nach „Fälligkeit“. Für normale Aufgaben ein Eintrag „Warte auf …“; für wartende die vier Aktionen. Nicht für wiederkehrende Aufgaben.
- Mehrfachauswahl („Auswählen“ → Aktionen): „Warte auf …“ für alle gewählten Aufgaben mit einem Sheet.
- Editor: Abschnitt „Warte auf“ mit Zustand und denselben Aktionen. Die Änderung wird wie die Planung (`PlannedEdit`) und die Erinnerungen (`TaskEditorModel.swift:239`) erst mit „Sichern“ übernommen, nach dem erfolgreichen Schreiben der Quelle; „Abbrechen“ verwirft sie. Der Abschnitt „Geplant“ ist bei ruhenden Aufgaben ausgeblendet (Hinweis „Wartet. Einplanen nach ‚Zurück in den Ablauf‘.“).
- Wischen: In den beiden neuen Abschnitten ersetzt „Zurück“ (Zurück in den Ablauf) das „Heute“ links und „Nachfassen“ (verschieben) das „Verschieben“ rechts. In den übrigen Abschnitten bleibt Wischen unverändert.
- Suche (`SearchTaskMenu`): Eintrag „Warte auf …“ analog; wartende Aufgaben bleiben auffindbar und tragen das Kennzeichen.

**Aufgabenliste**

- Abschnitt **„Nachfassen“** ganz oben, nur wenn etwas fällig ist. Zeilen: Titel, darunter Sanduhr + Person + „Nachfassen heute“ bzw. „seit Fr.“ in Warnfarbe. Die Hervorhebung ist nie nur Farbe (Symbol und Text).
- Abschnitt **„Warte auf (n)“** am Ende, nach „Ohne Datum“. Kopfzeile ist ein Knopf zum Auf- und Zuklappen; sortiert nach Nachfassdatum, ohne Datum zuletzt. Zeilen: Person · „Nachfassen Mi., 16. Dez.“ · „seit 5 Tagen“; eine eigene Fälligkeit steht dahinter.
- Jede Aufgabe steht in genau einem Abschnitt (nötig für Auswahl und `scrollTo`): Wiedervorlage fällig → „Nachfassen“; sonst ruhend → „Warte auf“; sonst (eigene Fälligkeit erreicht) → normaler Datumsabschnitt mit Kennzeichen „wartet auf …“.
- Ohne wartende Aufgaben gibt es keinen der beiden Abschnitte und keinen Platzhalter.

**Sheet „Warte auf …“**

- Person: Textfeld mit Vorschlägen (zuletzt verwendete Namen, Freunde, bei Issues die übrigen Assignees als Login). Leer ist erlaubt.
- Nachfassdatum: Schnellwahl „Morgen“, „In 3 Tagen“, „In 1 Woche“, „In 2 Wochen“, „Datum …“, „Ohne“. Der Wochentag steht dabei. Liegt die Fälligkeit vor dem gewählten Tag, erscheint der Hinweis „Fällig Fr., 18. Dez.: Die Aufgabe kommt spätestens dann zurück.“
- Worauf: einzeilige Notiz.
- Fußzeile: „Nur in Tagwerk. Die Erinnerungen-App/GitHub zeigt die Aufgabe unverändert. Es wird nichts gesendet.“ (Text je Quelle.)
- Hat die Aufgabe einen geplanten Tag oder künftige Zeitblöcke, steht das im Sheet („Geplant für heute wird entfernt“, Schalter „2 künftige Zeitblöcke löschen“).

**Nachfassdatum und Fälligkeit** sind getrennte Dinge: Die Fälligkeit gehört der Quelle und bleibt unverändert, das Nachfassdatum gehört Tagwerk. Die Unterzeile zeigt beides, das Nachfassdatum mit Sanduhr.

**Aktionen an einer wartenden Aufgabe**

| Aktion | Wirkung | Kapsel |
|---|---|---|
| Antwort erhalten | Vermerk endet; Dialog an der Zeile fragt den nächsten Schritt: „Heute einplanen“, „Morgen einplanen“, „Erledigt“, „Ohne Einplanung“ | „Zurück im Ablauf“ bzw. „Erledigt“, jeweils „Rückgängig“ |
| Nachfassen verschieben | neues Nachfassdatum per Schnellwahl; die Aufgabe ruht wieder | „Nachfassen Mi., 16. Dez.“, „Rückgängig“ |
| Zurück in den Ablauf | Vermerk endet ohne Rückfrage; die Aufgabe steht wieder in ihrem Datumsabschnitt und in „Ungeplant“ | „Zurück im Ablauf“, „Rückgängig“ |
| Vermerk bearbeiten … | Sheet mit den gespeicherten Werten | keine |
| Erledigt (Kreis, Wischen) | wie bisher; der Vermerk geht mit | „Erledigt“, „Rückgängig“ stellt Aufgabe und Vermerk wieder her |

**Wiedervorlage:** Es gibt keinen Zustandswechsel, der geschrieben werden müsste. Am Nachfasstag ergibt die Regel „nicht mehr ruhend“, die Aufgabe steht dann in „Nachfassen“ (Aufgaben und Tagesseite) und zählt wieder für „Ungeplant“, KI-Planung und Fokus-Vorschläge.

**Tagesseite in Planen (heute):** neuer Abschnitt „Nachfassen“ in `TaskSections` vor „Heute offen, nicht zugeordnet“, mit den fälligen Wiedervorlagen ohne geplanten Tag und ohne Block heute. Der Zeilenknopf „Heute“ legt den Tag fest wie bei den anderen Abschnitten. Die Zeilen zählen nicht zur Auslastung, solange sie nicht eingeplant sind (WA13). Am Ende der Abschnitte steht bei ruhenden Aufgaben die Zeile „3 wartende Aufgaben ruhen · Anzeigen“; sie wechselt in den Tab Aufgaben und klappt „Warte auf“ auf.

**Rückgängig:** Alle Vermerk-Aktionen sind rein lokal und daher vollständig umkehrbar, mit einer Ausnahme: gelöschte Zeitblöcke kommen nicht zurück (wie beim Vergeben). Die Kapsel ist die vorhandene (`UndoCenter`), es bleibt bei einer Kapsel zur Zeit.

**Bedienungshilfen:** Die Zeile bleibt ein Element; das Label ergänzt „wartet auf Anna Weber, nachfassen Mittwoch, 16. Dezember“. Die Aktionen sind zusätzlich als benannte Aktionen der Zeile erreichbar. Kopfzeile „Warte auf“ ist ein Knopf mit Wert „eingeklappt/aufgeklappt“. Große Schrift: Person und Datum brechen in eine zweite Unterzeile um.

### 4.3 Verhalten an den übrigen Stellen

| Stelle | Datei | Ruhende Aufgabe | Wartend, nicht ruhend |
|---|---|---|---|
| Datumsabschnitte in Aufgaben | `Tasks/TaskListModel.swift` (`sections`) | nicht enthalten, steht in „Warte auf“ | „Nachfassen“ oder Datumsabschnitt mit Kennzeichen |
| Tagesseite: „Heute offen“, „Überfällig“, „Von heute übrig“ | `Planning/PlanningModel.swift` | nicht enthalten | wie jede Aufgabe; zusätzlich Abschnitt „Nachfassen“ |
| Schublade „Ungeplant“ | `PlanningModel.unplanned` | nicht enthalten | enthalten |
| Widget „Ungeplant“ | `snapshotUnplanned`, `UnplannedRule.swift` | nicht gezählt | gezählt |
| Deadline-Karten | `importantDeadlines(tasks:)` | **bleibt** (eine Frist ist eine Frist) | bleibt |
| Uhr „Als Nächstes“ | `WatchSnapshot.make` | kommt nach der Regel nicht vor (weder überfällig noch heute fällig) | wie bisher; Wiedervorlagen ohne Fälligkeit erscheinen dort im MVP nicht |
| Fokus-Vorschläge im Tagesstart | `RoutineSchedule.swift` (`FocusRules.candidates`) | nicht enthalten | enthalten |
| Notiz-Vorschläge | `Routines/NoteSuggestionContext.swift` | nicht enthalten | enthalten |
| KI-Planung | `AI/AIPlanner.swift` (`makePlanInput`) | nicht im Planungsinput | wie jede Aufgabe |
| Assistent | `AI/AppTools.swift` | in „unplanned“ nicht enthalten; in „all“ mit `waiting: true` und Nachfassdatum, **ohne** Person und Notiz | ebenso gekennzeichnet |
| Suche | `Search/` | auffindbar über den Titel, Zeile mit Kennzeichen | ebenso |
| Mitteilungen zur Fälligkeit | `TagwerkCore/NotificationPlan.swift` | unverändert (Schutz der Frist) | unverändert |
| Mitteilung zur Wiedervorlage | neu, im selben Plan und Kontingent | eine Mitteilung am Nachfasstag zur Stunde der Erinnerungen ohne Uhrzeit, Ruhezeiten und Fokus gelten; Tipp öffnet die Aufgabe | entfällt, sobald der Tag vorbei ist |
| Projektfortschritt, Board | `Projects/` | keine Kopplung; „blockiert“ bleibt Sache von GitHub | keine |
| Aktivitätsprotokoll, Wochenrückblick | `TagwerkCore/TaskActivity.swift` | kein Eintrag im MVP | keiner |

Umsetzungshinweis: `TaskListModel` bekommt neben `items` eine abgeleitete Sicht ohne ruhende Aufgaben. Die Leser der Tabelle stellen einzeln um; `pruneAssignments`, die Deadline-Karten, die Suche und die Mitteilungen zur Fälligkeit lesen weiter alle offenen Aufgaben. So ist jede Abweichung eine sichtbare Zeile im Code und kein stiller Filter an der Wurzel.

## 5. Grenzen je Quelle

| Aspekt | Lokal | Apple Erinnerungen | GitHub |
|---|---|---|---|
| Vermerk setzen, ändern, beenden | ja | ja | ja, auch offline im Cache und bei nur lesbarem Projekt |
| Schlüssel | UUID der Aufgabe, stabil, wird mit gesichert | `calendarItemIdentifier`, gerätegebunden; kann sich ändern, wenn die Erinnerung in ein anderes Konto wandert | Issue-Node-ID, geräteübergreifend stabil |
| Sichtbar außerhalb von Tagwerk | entfällt | nein: Erinnerungen-App, Mac, iPad und Uhr zeigen die Erinnerung unverändert als offen und fällig | nein: kein Label, kein Status, kein Kommentar, keine Erwähnung |
| Sichtbar auf anderem Gerät mit Tagwerk | nein (kein Abgleich) | nein | nein |
| Mitteilungen der Quelle | entfällt (Tagwerk plant selbst) | Alarme, die in der Erinnerungen-App liegen, klingeln weiter; Tagwerk kann sie nicht pausieren, ohne die Erinnerung zu ändern | GitHub-Benachrichtigungen bleiben unberührt |
| Zuständige Person | Freitext oder Freund | Freitext oder Freund; die Zuweisung geteilter Erinnerungen ist nicht lesbar (Annahme, siehe Abschnitt 1) | Vorschlag aus den Assignees; es wird niemand zugewiesen oder erwähnt |
| Nachfassdatum | nur Tagwerk | nur Tagwerk; die Fälligkeit der Erinnerung bleibt | nur Tagwerk; das Datumsfeld des Projekts bleibt |
| Aufgabe außerhalb erledigt oder gelöscht | kommt nicht vor | wird beim nächsten Laden erkannt (EventKit meldet Änderungen); Vermerk wird losgelöst mit „erledigt oder gelöscht“, die Ursache ist nicht unterscheidbar | Issue fehlt in der nächsten Liste; Vermerk wird losgelöst. Grund (geschlossen, vergeben, aus Projekt entfernt, in Auswahl erledigt) ist im MVP nur bekannt, wenn die Änderung in Tagwerk geschah |
| An andere vergeben | entfällt | entfällt | Issue verlässt die Listen; Vermerk bleibt als Zeile mit Link, Zustand nicht aktuell (Stufe 2) |
| Wiederkehrend | nicht angeboten | nicht angeboten (die Serie rückt weiter, teils mit neuer Kennung) | entfällt |
| Offline | immer verfügbar | immer verfügbar | Liste aus dem Cache; Vermerk-Aktionen gehen, Quellenaktionen („Erledigt“) nicht |
| Abgemeldet oder kein Zugriff | entfällt | Vermerke ruhen unsichtbar mit der Quelle und kommen mit dem Zugriff zurück | ebenso bis zur neuen Anmeldung |
| Sicherung auf anderes Gerät | Vermerk passt | Vermerk erscheint losgelöst (Titel bleibt lesbar) | Vermerk passt nach der Anmeldung |
| Native Entsprechung, bewusst ungenutzt | entfällt | keine geeignete (keine eigenen Felder; Tags und Markierung nicht über EventKit) | Status „Blocked“, Abhängigkeit „Blocked by“, Labels |
| Konflikt mit `version` | keiner | keiner | keiner (nur Quellenaktionen prüfen wie bisher) |

## 6. Abnahmekriterien

Regel und Speicher

1. Für jede Kombination aus Nachfassdatum (fehlt, gestern, heute, morgen) und Fälligkeit (fehlt, gestern, heute mit und ohne Uhrzeit, morgen) liefert die Regel den in 4.1 definierten Zustand; ein Unit-Test deckt die vollständige Tabelle ab.
2. Vermerk setzen, ändern und entfernen ruft für keine Quelle `apply`, `create`, `delete` oder `addComment` auf (Test mit zählendem Fake-Provider).
3. Je Aufgabe existiert höchstens ein Vermerk; ein zweites Setzen ändert den vorhandenen.
4. Der Vollständigkeitstest der Sicherung besteht; ein Vermerk mit allen Feldern übersteht Sichern und Wiederherstellen unverändert; eine Sicherungsdatei ohne Vermerk-Liste lässt vorhandene Vermerke stehen.

Aufgabenliste

5. Eine ruhende Aufgabe steht in keinem Datumsabschnitt und genau einmal in „Warte auf“; mit Quellenfilter „Lokal“ zeigt „Warte auf“ nur lokale Aufgaben.
6. Mit Nachfassdatum heute oder früher steht die Aufgabe genau einmal in „Nachfassen“ und nicht in „Warte auf“.
7. Eine wartende Aufgabe ohne erreichtes Nachfassdatum, deren Fälligkeit heute ist, steht in „Heute“ mit dem Kennzeichen „wartet auf …“.
8. Ohne Vermerke enthält die Liste weder „Nachfassen“ noch „Warte auf“.
9. Der Klappzustand von „Warte auf“ bleibt über einen Neustart erhalten.
10. Das Kontextmenü einer wiederkehrenden Aufgabe enthält keinen Eintrag „Warte auf …“.

Aktionen

11. „Zurück in den Ablauf“ entfernt den Vermerk; die Aufgabe steht danach in ihrem Datumsabschnitt und, ohne geplanten Tag, in „Ungeplant“. „Rückgängig“ stellt Person, Datum und Notiz wieder her.
12. „Antwort erhalten“ → „Heute einplanen“ entfernt den Vermerk und plant die Aufgabe für heute; „Rückgängig“ stellt Vermerk und vorherigen Planungszustand wieder her.
13. „Nachfassen verschieben“ auf einen späteren Tag lässt die Aufgabe aus „Nachfassen“ nach „Warte auf“ wechseln und entfernt einen für heute geplanten Tag.
14. Erledigen einer wartenden Aufgabe und „Rückgängig“ stellen Aufgabe und Vermerk wieder her.
15. Setzen des Vermerks auf ein GitHub-Issue gelingt, während GitHub offline ist; es erscheint kein Fehlerhinweis.

Heute und Planung

16. Eine ruhende Aufgabe erscheint auf der heutigen Tagesseite weder in „Heute offen“ noch in „Überfällig“ noch in „Von heute übrig“, fehlt in der Schublade „Ungeplant“ und zählt nicht im Widget „Ungeplant“.
17. Die heutige Tagesseite zeigt bei k ruhenden Aufgaben die Zeile „k wartende Aufgaben ruhen“; bei k = 0 fehlt sie. Der Tipp öffnet Aufgaben mit aufgeklapptem „Warte auf“.
18. Eine fällige Wiedervorlage ohne Fälligkeit steht auf der heutigen Tagesseite im Abschnitt „Nachfassen“ und verändert die Auslastung nicht, solange sie nicht eingeplant ist.
19. Der Planungsinput der KI enthält keine ruhende Aufgabe; die Werkzeugantwort des Assistenten enthält für wartende Aufgaben weder Personennamen noch Warte-Notiz.
20. Die Fokus-Vorschläge des Tagesstarts enthalten keine ruhende Aufgabe.

Mitteilungen

21. Für einen Vermerk mit Nachfassdatum in der Zukunft ist genau eine Mitteilung geplant; sie entfällt nach Beenden des Vermerks, nach Verschieben wird sie auf den neuen Tag gelegt, bei ausgeschaltetem Schalter gibt es keine.
22. Mitteilungen zur Fälligkeit einer wartenden Aufgabe sind dieselben wie ohne Vermerk.
23. Aufgaben-, Deadline- und Wiedervorlage-Mitteilungen überschreiten zusammen nie `NotificationBudget.tasksAndDeadlines`.

Verschwundene Aufgaben

24. Wird eine Erinnerung mit Vermerk außerhalb von Tagwerk erledigt, zeigt „Warte auf“ nach dem nächsten vollständigen Laden eine Hinweiszeile mit dem gespeicherten Titel und der Aktion „Vermerk entfernen“.
25. Wird ein Issue mit Vermerk in Tagwerk an eine andere Person vergeben, bleibt der Vermerk als Zeile „Vergeben · nicht mehr in deinen Listen“ mit „Auf GitHub öffnen“ erhalten.
26. Liefert eine Quelle nur den Offline-Cache, einen Fehler oder keinen Zugriff, wird keiner ihrer Vermerke losgelöst oder entfernt.

Qualität

27. Die neuen Abschnitte, das Sheet und die Dialoge bestehen die vorhandenen Bedienungshilfen-Audits (hell, dunkel, große Schrift); jede Hervorhebung hat Symbol oder Text zusätzlich zur Farbe.
28. Getestet wird nach `AGENTS.md` über `scripts/ci-remote-test.py` (neue Klasse für die UI-Tests, `--fast yes` für Paket- und Unit-Tests).

## 7. Entscheidungen

**Entschieden am 12.12.2026 vom Besitzer: WA1a, WA2a, WA3a, WA4a, WA5a, WA6a, WA7a, WA8a, WA9a, WA10a, WA11a, WA12a, WA13a.** Nicht neu verhandeln. Nachtrag 12.12.2026: Die Vorauswahl des Nachfassdatums (WA4a, Standard „in 3 Tagen“) ist in den Einstellungen anpassbar.

### Entscheidungsvorlage (Stand vor der Freigabe)

Antwortformat: die Kürzel, zum Beispiel „WA1a, WA2a, WA5b“. Variante a ist jeweils die Empfehlung.

| Kürzel | Frage | Varianten |
|---|---|---|
| WA1 | Wo liegt der Vermerk? | **a** Tagwerk-Seitenspeicher für alle Quellen · b quellennativ · c wie a, zusätzlich bestätigte GitHub-Schritte (als Stufe 2) |
| WA2 | Wie zeigt die Aufgabenliste das Warten? | **a** Abschnitte „Nachfassen“ oben und „Warte auf“ unten, einklappbar · b fünftes Filtersegment „Warte auf“ · c Kopfzeile „Warte auf“ mit eigener Seite |
| WA3 | Was holt eine wartende Aufgabe zurück? | **a** Nachfassdatum **oder** eigene Fälligkeit erreicht · b nur das Nachfassdatum |
| WA4 | Nachfassdatum | **a** optional, vorausgewählt „in 3 Tagen“ · b Pflicht · c optional ohne Vorauswahl |
| WA5 | Beenden des Wartens | **a** „Antwort erhalten“ fragt den nächsten Schritt, „Zurück in den Ablauf“ wirkt sofort · b beide sofort, „Antwort erhalten“ plant für heute ein · c nur eine Aktion „Warten beenden“ |
| WA6 | Zuständige Person | **a** Freitext mit Vorschlägen (zuletzt verwendet, Freunde, Assignees) · b nur Freitext · c zusätzlich die Kontaktauswahl von iOS |
| WA7 | Geplanter Tag und Zeitblöcke beim Setzen | **a** Tag wird entfernt, künftige Blöcke per Schalter im Sheet (vorausgewählt: löschen) · b Tag wird entfernt, Blöcke bleiben · c nichts wird geändert |
| WA8 | Mitteilung zur Wiedervorlage | **a** eine Mitteilung am Nachfasstag, abschaltbar, aus dem vorhandenen Kontingent · b keine |
| WA9 | Vermerk, dessen Aufgabe verschwunden oder vergeben ist | **a** bleibt als Hinweiszeile, bis man ihn entfernt · b wird still gelöscht |
| WA10 | KI und Assistent | **a** ruhende Aufgaben nicht in der KI-Planung; Assistent sieht nur „wartet“ und Datum · b Assistent sieht auch Person und Notiz · c Assistent sieht den Vermerk gar nicht |
| WA11 | Wiederkehrende Aufgaben | **a** im MVP nicht angeboten · b Vermerk je Vorkommen |
| WA12 | GitHub-Status „Blocked“ | **a** keine Kopplung · b Schalter im Sheet „Status auf Blocked setzen“ (Stufe 2) · c Issues mit „Blocked“ automatisch als wartend zeigen |
| WA13 | Zählt eine fällige Wiedervorlage in der Tagesauslastung? | **a** nein, erst nach „Heute“ · b ja, mit einer Pauschale von 10 Minuten |

Begründungen, wo die Empfehlung nicht selbsterklärend ist:

- **WA2a statt b:** Der Filter ist heute eine reine Quellenachse. Ein Zustand als fünftes Segment verhindert die Kombination „GitHub und wartend“, bricht `creationTarget` und `filter.sources`, und „Erinnerungen“ ist bei 390 Punkten Breite schon knapp. Gegen c spricht die Höhe des Kopfbereichs (vier Einstiegszeilen, mit „Freunde“ fünf).
- **WA3a:** Sonst läuft eine Frist unbemerkt ab, während man wartet. Nachteil: Eine überfällige wartende Aufgabe steht dauerhaft in „Überfällig“, bis die Fälligkeit verschoben wird. Das ist gewollt ehrlich.
- **WA5a:** Zwei Knöpfe mit identischer Wirkung wären ein Entwurfsfehler. So unterscheiden sie sich: der eine führt zum nächsten Schritt, der andere ist der neutrale Ausstieg.
- **WA7a:** Ein Zeitblock für eine ruhende Aufgabe reserviert Arbeitszeit, die nicht gebraucht wird. Löschen ist nicht umkehrbar, deshalb der sichtbare Schalter statt eines stillen Löschens wie beim Vergeben.
- **WA9a:** Ein Nachhalte-Werkzeug, das Einträge still verliert, ist nicht vertrauenswürdig. Der Preis ist eine Zeile, die man einmal wegtippen muss.
- **WA10a:** Gleiche Linie wie bei den Freunden: Namen Dritter gehen nicht an OpenAI.

## 8. Risiken

| Risiko | Wirkung | Gegenmaßnahme |
|---|---|---|
| Ein Leser von `taskList.items` wird übersehen | Eine „ausgeblendete“ Aufgabe taucht doch auf (z. B. in einem künftigen Widget) | Tabelle 4.3 als Prüfliste; je Leser ein Test; abgeleitete Sicht mit sprechendem Namen statt verstreuter Filter |
| Aufgaben ohne Nachfassdatum und ohne Fälligkeit geraten in Vergessenheit | Der Abschnitt wird zum Friedhof | Vorauswahl „in 3 Tagen“ (WA4a); „seit n Tagen“ in der Zeile; Zähler in der Kopfzeile auch eingeklappt |
| Alarme der Erinnerungen-App klingeln trotz „ausgeblendet“ | Wahrgenommener Widerspruch | Hinweis im Sheet; keine technische Abhilfe ohne Schreibzugriff |
| Kennung einer Erinnerung ändert sich | Vermerk wird losgelöst, die Erinnerung erscheint als normale Aufgabe | Hinweiszeile statt Datenverlust; später Wiederfinden über die externe Kennung wie bei `DeadlineMarks` |
| Vergebenes Issue wird inzwischen geschlossen | Die Zeile behauptet weiter „wartet“ | Text „Stand beim Vergeben“; Stufe 2 lädt den Zustand einzeln nach |
| Tageswechsel ohne App-Start | Widget „Ungeplant“ zählt eine frisch fällige Wiedervorlage erst nach der nächsten Aktualisierung | gleiche Grenze wie bei allen datumsabhängigen Zahlen; die Hintergrundaktualisierung schreibt den Snapshot neu |
| Personennamen auf dem Sperrbildschirm (Mitteilung) | Privatsphäre | Text der Mitteilung ohne Person als Option der Umsetzung; Schalter (WA8) |
| Erwartung „Das Team sieht, dass ich warte“ | Enttäuschung bei GitHub | klarer Fußtext im Sheet; WA12b als Stufe 2 |
| Kontingent der Mitteilungen | Viele Wiedervorlagen verdrängen späte Fristen | gemeinsame Sortierung nach Zeitpunkt wie heute; Nachfüllen ist vorhanden |
| Zwei neue Abschnitte verlängern eine ohnehin lange Liste | Unruhe | „Nachfassen“ nur bei Bedarf, „Warte auf“ eingeklappt; kein Platzhalter im Leerzustand |
| Annahme zu EventKit (Zuweisung, Tags) trifft nicht mehr zu | Eine native Abbildung für Erinnerungen wäre doch möglich | vor Stufe 2 an der aktuellen API prüfen; das MVP hängt nicht davon ab |

**Was dieser Plan zeigt, annimmt und offen lässt:** Gezeigt ist, an welchen Stellen der Code Aufgaben für „Heute“ liest und dass ein Seitenspeicher ohne Provider-Änderung auskommt. Angenommen ist, dass die fehlende Sichtbarkeit außerhalb von Tagwerk akzeptabel ist. Ungeprüft ist, ob Nutzer die Trennung von Nachfassdatum und Fälligkeit im Alltag verstehen; das lässt sich erst am Gerät beurteilen.
