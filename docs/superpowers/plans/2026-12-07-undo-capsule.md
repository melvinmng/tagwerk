# Rückgängig-Kapsel: Reproduktion, Ursachen, Entwurf (UNDO-5, UNDO-6)

- **Stand:** `origin/main` `6ef785fa`, 2026-12-07
- **Auftrag:** klären, warum „Rückgängig“ nach dem Abhaken aus Sicht des Besitzers nicht funktioniert, und die beiden offenen Entwurfsfragen des Audits (`docs/superpowers/reports/2026-12-07-uncheck-tasks-and-bug-audit.md` auf `fix/task-undo`, Teil 1) entscheiden lassen: **UNDO-5** (eine einheitliche Kapsel) und **UNDO-6** (Glas-Struktur).
- **Abgrenzung:** UNDO-1, UNDO-2, UNDO-3a, UNDO-4 und UNDO-7 bearbeitet der Zweig `fix/task-undo`. Dieser Plan ändert keinen App-Code; die Umsetzung folgt nach der Entscheidung des Besitzers.
- **Mockups:** je Option eine Datei in diesem Ordner (`2026-12-07-undo-capsule-undo5-*.html`, `…-undo6-*.html`). Abweichend von der Gewohnheit des Repositorys (`docs/superpowers/mockups/`) liegen sie laut Auftrag hier.

## 1. Reproduktion in der laufenden App

### 1.1 Aufbau

| Punkt | Wert |
|---|---|
| Build | Debug, `xcodebuild build`, Scheme `Tagwerk`, eigener DerivedData-Ordner |
| Simulator | eigener „iPhone 18 Pro“, iOS 27.2 (nach dem Lauf gelöscht) |
| Start | `-TagwerkDemoData`, **ohne** `-TagwerkUITest`: Animationen an, 5-Sekunden-Timer der Kapsel aktiv |
| Daten | Demo-Erinnerungsliste „Demo Aufgaben“ (EventKit) und lokale Aufgaben |
| Bedienung | Tipps über den XCTest-Runner der Geräte-Werkzeuge; Belege als Bildfolgen aus Bildschirmaufnahmen (Abstand 0,4 bis 0,5 s) |
| Sprache | Simulator auf Englisch: „Done“ = „Erledigt“, „Undo“ = „Rückgängig“ |

**Grenzen der Aussage:** Simulator, kein Gerät; synthetische Berührungen statt Finger; keine GitHub-Quelle; VoiceOver nicht geprüft; jeder Fall ein- bis zweimal durchgespielt, keine Serie. Zeiten sind wegen des Bildabstands nur auf etwa 0,5 s genau.

### 1.2 Ergebnisse

Belege: `2026-12-07-undo-capsule-evidence/NN-….jpg`.

| # | Szenario | Kapsel sichtbar | Tipp greift | Aufgabe zurück | Beleg |
|---|---|---|---|---|---|
| 1 | „Aufgaben“: Kreis antippen, „Rückgängig“ (einmalige Erinnerung) | ja | ja | ja | 01 |
| 2 | „Planen“ Tag: Kontextmenü „Erledigt“ | ja, etwa 1 s nach dem Tipp | nicht getippt | – | 02 |
| 3 | „Planen“ Woche: Kontextmenü „Erledigt“, Tipp auf die Stelle der Kapsel etwa 0,8 s später | noch nicht | Tipp trifft die Zeile darunter, der Editor öffnet sich; die Kapsel erscheint danach unter dem Sheet | nein | 03 |
| 4 | „Planen“ Woche: wie 3, Tipp auf „Rückgängig“ per Element (wiederkehrende Erinnerung) | ja, schmal und gestapelt | ja | **nein**: Fälligkeit bleibt beim nächsten Vorkommen | 04 |
| 5 | Editor (aus „Aufgaben“): Schalter „Erledigt“, „Sichern“, „Rückgängig“ | ja | ja | ja, inklusive Tag und Zeitblock | 05 |
| 6 | Zeitblock-Sheet in „Planen“: „Erledigt“ | **nein**: das Sheet bleibt offen, die Kapsel liegt darunter | nicht möglich | nein | 06 |
| 7 | Suche: Kreis antippen, „Rückgängig“ (wiederkehrende Erinnerung) | ja | ja | **nein**: Fälligkeit bleibt 12.12.2027 statt 12.12.2026 | 07 |
| 8 | „Aufgaben“ abhaken, sofort nach „Planen“ wechseln | ja, aber Frist-Ring leer | nicht getippt | – | 08 |
| 9 | Projekt-Board: „Verschieben“ → „Erledigt“ | **nein**, auf dem Board gibt es keine Kapsel | nicht möglich | nein | 09 |

Vom Auftrag genannt, aber nicht durchgespielt: Abend-Sheet, Reste-Sheet, Fokus-Timer. Für sie gilt die Code-Lage aus 2.2 (kein `UndoCapsule` in diesen Dateien); das ist Code-Befund, keine Beobachtung.

## 2. Ursachen

### 2.1 Was gezeigt ist

**U1 · Bei wiederkehrenden Erinnerungen tut „Rückgängig“ nichts (Fälle 4 und 7, zwei von zwei).**
Beobachtet: Nach dem Abhaken bleibt dieselbe Zeile offen, die Fälligkeit springt auf das nächste Vorkommen; nach „Rückgängig“ verschwindet die Kapsel, die Fälligkeit bleibt.
Code dazu: `TaskListModel.undoComplete()` schreibt nur `isCompleted = false` (`TaskListModel.swift:287-295`). `EventKitGateway.save` setzt `isCompleted` nur, wenn sich der Wert unterscheidet (`EventKitGateway.swift:141`). Die Erinnerung ist nach dem Vorrücken bereits offen, der Schreibvorgang ändert also nichts.
Das korrigiert die Annahme von UNDO-3 im Audit: In der offenen Liste entstand **kein Duplikat**; die Suche zeigte weiter „1 offen“. Ob EventKit zusätzlich eine erledigte Kopie des Vorkommens anlegt, ist nicht geprüft.

**U2 · Auf mehreren Flächen gibt es keine Kapsel, während die Frist darunter abläuft (Fälle 6 und 9).**
Die Kapsel hängt an drei Ansichten (`PlanView`, `TaskListView`, `SearchSheet`). Zeitblock-Sheet und Board zeigen sie nicht; die Kapsel der Tab-Ansicht liegt unter dem Sheet beziehungsweise existiert auf der gepushten Seite nicht.

**U3 · Zwischen Tipp und Kapsel liegt etwa eine Sekunde; ein früher Tipp trifft den Inhalt darunter (Fälle 2 und 3).**
`lastCompleted` wird erst nach dem abgewarteten Schreibvorgang gesetzt (`TaskListModel.swift:252-261`). In Fall 3 öffnete der Tipp den Editor der Zeile, die Kapsel lief ungesehen ab.

**U4 · Mehrere Instanzen an einem Zustand laufen auseinander (Fall 8).**
Die Kapsel in „Planen“ war beim Abhaken in „Aufgaben“ schon gemountet; nach dem Tab-Wechsel zeigt sie einen leeren Ring, nimmt aber noch Tipps an. Jede Instanz hat einen eigenen Timer und eine eigene Ansage (`UndoCapsule.swift:35-49`).

**U5 · Die Kapsel sieht je Fläche anders aus (Fälle 1, 2, 4).**
In „Aufgaben“ und der Suche volle Breite (Rand unten), in „Planen“ ein Overlay; bei „Nebenkosten ablesen“ wechselte sie in „Planen“ in die schmale, gestapelte Form, die für Bedienungshilfen-Größen gedacht ist. Auslöser ist `ViewThatFits` (`UndoCapsule.swift:25-28`); warum es im Overlay früher umschaltet als im Rand unten, ist nicht untersucht.

### 2.2 Was nicht gezeigt ist

- **UNDO-6 als Ursache verlorener Tipps ist nicht bestätigt.** Alle fünf Tipps auf „Rückgängig“ wurden registriert (Fälle 1 zweimal, 4, 5, 7). Das schließt ein Problem am Gerät nicht aus, stützt die Hypothese aber nicht. UNDO-6 bleibt eine Bereinigung der Struktur, kein belegter Fehler.
- **UNDO-1** (Tag geht verloren) trat in Fall 5 nicht auf; die Aufgabe hatte dort Fälligkeit und Zeitblock. Der reine Fall „nur Tageszuordnung“ gehört zu `fix/task-undo` und wurde hier nicht nachgestellt.
- Welche dieser Ursachen der Besitzer erlebt, lässt sich aus der Aussage „funktioniert wirklich nicht“ nicht ableiten. Nach Beleglage sind U1 und U2 die Fälle, in denen „Rückgängig“ nachweislich wirkungslos oder unerreichbar ist; U3 erklärt Fehlgriffe.

## 3. UNDO-5: eine einheitliche Kapsel

| | A · oberste Fläche | B · eigenes Fenster | C · je Ansicht |
|---|---|---|---|
| Mockup | `…-undo5-a-oberste-flaeche.html` | `…-undo5-b-eigenes-fenster.html` | `…-undo5-c-je-ansicht.html` |
| Zustand und Timer | einer, im `UndoCenter` | einer, im `UndoCenter` | Timer im Modell, Zustand je Ansicht gelesen |
| Instanzen | eine sichtbare (oberster Host) | eine | mehrere, einzeln stummgeschaltet |
| Sheets, die offen bleiben | Kapsel im Sheet | Kapsel über dem Sheet, verdeckt dessen Fuß | eigene Kapsel je Sheet |
| Gepushte Seiten (Board) | geerbt von der Tab-Ebene | geerbt | eigener Code je Seite |
| Neue Fläche später | eine Zeile | nichts | eigener Code, leicht zu vergessen |
| Risiko | mittel (Host-Stapel) | hoch (`UIWindow`, Abstände zu Tastatur und Leisten von Hand, VoiceOver über Fenster) | niedrig im Umbau, Ursache U4 bleibt |

**Empfehlung: A.** Sie beseitigt U2 und U4 an der Wurzel, bleibt in SwiftUI und hält die Kapsel im sichtbaren Bereich der jeweiligen Fläche. B löst dasselbe mit deutlich mehr Risiko; C lässt die Struktur bestehen, die die Fehler erzeugt hat.

Verhalten in A:

1. Eine Meldung zur Zeit; eine neue ersetzt die alte, deren Ablauf wirkt nicht mehr.
2. Ein Timer im `UndoCenter`; der Ring rechnet aus der Ablaufzeit, zeigt also nach Sheet- oder Tab-Wechsel die echte Restzeit.
3. Tab-Ebene: Overlay über der Tab-Leiste mit `UndoCapsuleMetrics` (Fokus- und Bible-Leiste berücksichtigt), in allen Tabs und auf gepushten Seiten gleich.
4. Sheets: Rand unten im Sheet. Schließt das Sheet vor Ablauf, übernimmt die Fläche darunter.
5. Eine VoiceOver-Ansage aus dem `UndoCenter`; mit VoiceOver und im UI-Testmodus weiterhin keine Frist.

## 4. UNDO-6: Glas-Struktur

Heute: nicht interaktives `.glassEffect` um eine Taste mit `.buttonStyle(.glass)`, ohne `GlassEffectContainer` (`UndoCapsule.swift:32, 84`).

| | G1 · eine Glasfläche | G2 · Glas-Container | G3 · ganze Kapsel ist Taste |
|---|---|---|---|
| Mockup | `…-undo6-g1-eine-glasflaeche.html` | `…-undo6-g2-glas-container.html` | `…-undo6-g3-ganze-kapsel.html` |
| Struktur | Glas nur an der Kapsel, Taste getönt (kein Glas) | beide Glas, im `GlassEffectContainer` | ein `Button`, `.glassEffect(.regular.interactive())` |
| Aussehen gegenüber 1A | gleich bis auf die Taste (getönt statt Glas) | wie heute, falls die Taste nicht mit der Kapsel verschmilzt (ungeprüft) | Taste verliert ihren Umriss |
| Tippfläche | Taste, mindestens 44 pt hoch | Taste | gesamte Kapsel |
| Risiko | gering | Darstellung am Gerät unklar | versehentliches Rückgängig; „Auf GitHub öffnen“ per Tipp auf den Titel |

**Empfehlung: G1.** Da verlorene Tipps nicht reproduziert wurden, ist das Ziel eine eindeutige, vom Glas-Rendering unabhängige Tippfläche bei gleichem Erscheinungsbild. Zusätzlich in jeder Option: volle Breite, gestapelte Form nur bei `dynamicTypeSize.isAccessibilitySize` statt über `ViewThatFits` (behebt U5).

## 5. Entscheidungen

**Vom Besitzer entschieden (2026-12-07):** E1 = **A** (oberste Fläche), E2 = **G1** (eine Glasfläche), E6 = **sofort anzeigen**. E4 (nur Aufgaben zuerst) und E5 (5 s) gelten wie empfohlen. E3 wird in `fix/task-undo` umgesetzt. Erlebte Fälle des Besitzers: geplante Aufgabe in „Planen“ (UNDO-1) und wiederkehrende Aufgaben (U1), beide in `fix/task-undo`.

Ursprüngliche Optionen:

| # | Frage | Empfehlung |
|---|---|---|
| E1 | UNDO-5: A, B oder C | **A** |
| E2 | UNDO-6: G1, G2 oder G3 | **G1** |
| E3 | Wiederkehrende Erinnerungen (U1, neu): (a) „Rückgängig“ stellt die vorige Fälligkeit wieder her, (b) keine Rückgängig-Taste, die Kapsel nennt nur das nächste Vorkommen | **(a)**, nach Prüfung, was EventKit beim Abhaken als erledigte Kopie anlegt; gehört in den Schreibpfad von `fix/task-undo` oder einen Folge-Zweig |
| E4 | Umfang: nur Aufgaben-Kapseln („Erledigt“, „Vergeben“) oder gleich alle Kapseln von „Planen“ (Verschoben, Dupliziert, Vorschläge) | zuerst nur Aufgaben; die übrigen in einem zweiten Schritt über dasselbe `UndoCenter` |
| E5 | Frist | 5 s beibehalten; der zentrale Timer macht sie verlässlich |
| E6 | Lücke von etwa 1 s vor der Kapsel (U3) | vorerst belassen; A ändert daran nichts. Eine sofortige Kapsel vor dem Schreiben wäre ein eigener Entwurf (Fehlerfall nach dem Tipp) |

## 6. Umsetzungsplan (E1 = A, E2 = G1, E4 = nur Aufgaben, E6 = sofort)

Basis: `main` **nach** dem Merge von `fix/task-undo`. Falls dort ein Undo-Token in `TaskListModel` eingeführt wurde (Audit UNDO-4), wird es verwendet statt eines zweiten.

### Schritt 1 · `UndoCenter`

Neu `app/Tagwerk/Tasks/UndoCenter.swift`, `@MainActor @Observable`, in `AppEnvironment` als `undo`.

- `struct Notice: Identifiable, Equatable`: `id: UUID`, `caption`, `title`, `symbol`, `actionTitle`, `actionSymbol`, `actionHint`, `announcement`, `expiresAt: Date?`.
- `show(_:duration:action:onExpire:)`: ersetzt die Meldung, bricht den alten Timer ab, postet die Ansage einmal, startet einen Timer (nicht bei VoiceOver, nicht im UI-Testmodus; beides als injizierbare Werte).
- `perform()`: beendet den Timer, leert die Meldung, ruft die Aktion.
- `dismiss(_ id:)`: leert nur, wenn die Meldung noch dieselbe ist.
- Host-Stapel: `register(_ host: UUID)`, `unregister(_:)`, `topHost`.
- Uhr und Schlaf injizierbar für Tests.

### Schritt 2 · Kapsel (G1)

`app/Tagwerk/Tasks/UndoCapsule.swift`:

- Eingaben: `Notice`, `onAction`. `.task`-Timer und `onAppear`-Ansage entfallen.
- Ring: beim Erscheinen Anteil aus `expiresAt`, dann linear bis 0 über die Restzeit; bei „Bewegung reduzieren“ ohne Animation.
- Taste: eigener `ButtonStyle` (getönter Kapsel-Hintergrund, `contentShape(.capsule)`, Mindesthöhe 44 pt), kein `.buttonStyle(.glass)`.
- Layout: `frame(maxWidth: .infinity)`; `HStack` oder `VStack` nach `dynamicTypeSize.isAccessibilitySize`.
- `HandedOverCapsule` entfällt als Ansicht; „Vergeben“ wird eine Meldung des `UndoCenter` (8 s, „Auf GitHub öffnen“).

### Schritt 3 · Host

Neu `UndoCapsuleHost` (Modifier `undoCapsuleHost(_ placement:)`) in derselben Datei oder daneben:

- registriert sich bei `onAppear`, meldet sich bei `onDisappear` ab; zeigt die Kapsel nur, wenn `undo.topHost` der eigene ist.
- `.tabLevel`: `.overlay(alignment: .bottom)` mit `UndoCapsuleMetrics.bottomInset(...)`; `.sheet`: `.safeAreaInset(edge: .bottom)`.
- Übergang und `.animation(.spring(duration: 0.35), value: notice?.id)` wie bisher.

Anbringen:

| Ort | Platzierung |
|---|---|
| `RootView` am `TabView` | `.tabLevel` |
| `SearchSheet` | `.sheet` |
| `EntrySheet` (alle Aufrufer über `EventEntrySheet` und die Sheets in `RootView`) | `.sheet` |
| `EveningSheet`, `LeftoverSheet`, `FocusTimerView` | `.sheet` |

Vor dem Anbringen alle Aufrufer von `taskList.complete`, `setStatus` und `didSave` durchgehen (`grep -rn "\.complete(\|didSave(\|setStatus(" app/Tagwerk`) und jede Fläche, die danach offen bleibt, als Host aufnehmen.

### Schritt 4 · Verdrahtung und Rückbau

- `TaskListModel`: an den drei Stellen, die `lastCompleted` setzen (`complete`, `setStatus`, `didSave`), und bei `lastHandedOver` einen Hook aufrufen (`onCompletionNotice`, `onHandedOverNotice`). `lastCompleted` bleibt als fachlicher Zustand für `undoComplete()`.
- `AppEnvironment`: Hooks auf `undo.show(...)` legen. Aktion für „Erledigt“: `taskList.undoComplete()`, danach `planning.reload()` und `activeSearch?.refresh()`. Ablauf: `taskList.dismissUndo()`, wenn die Meldung noch dieselbe ist.
- Entfernen: `completeUndo`, das `HandedOverCapsule`-Overlay und die zugehörigen `.animation` in `PlanView`; `undoBar` und `HandedOverCapsule` in `TaskListView` (dabei `AnyView` in Zeile 112 durch `@ViewBuilder` ersetzen); `undoBar` in `SearchSheet`.
- Die übrigen Kapseln von `PlanView` (Verworfen, Dupliziert, Verschoben, Übernommen) und die von Erfassen, Einkauf und Gewicht bleiben in diesem Schritt unverändert, nutzen aber die neue Kapsel-Ansicht über einen kleinen Adapter mit lokalem Timer. Zeigt eine dieser Kapseln, während das `UndoCenter` eine Meldung hat, gewinnt die jüngere; die Regel wird im Adapter umgesetzt und getestet.

### Schritt 4a · Sofortige Kapsel (E6)

- Beim Abhaken (Kreis, Kontextmenü, Editor-Schalter, Board) zeigt das `UndoCenter` die Meldung sofort, bevor der Schreibvorgang abgewartet wird; die Zeile verschwindet ebenfalls sofort (optimistisch), damit ein früher Tipp nicht mehr die Zeile darunter trifft.
- „Rückgängig“, während der Schreibvorgang noch läuft: die Aktion wartet auf dessen Ende und macht ihn dann rückgängig (keine verlorene Eingabe, kein Doppel-Schreiben in falscher Reihenfolge).
- Schlägt das Abhaken fehl: Meldung entfernen, Zeile wieder einsetzen, Fehler wie bisher über `lastError` anzeigen.
- Tests: `TaskListModelTests` für Erfolg, Fehler und „Rückgängig“ während des Schreibens (Fake-Provider mit steuerbarer Verzögerung).

### Schritt 5 · Tests

Alle Läufe über `scripts/ci-remote-test.py` (AGENTS.md), kein eigenes `xcodebuild test`.

Unit (`app/TagwerkTests`):

- `UndoCenterTests`: neue Meldung ersetzt die alte, deren Ablauf schließt die neue nicht; Ablauf ruft `onExpire` genau einmal; `perform()` beendet den Timer und ruft die Aktion einmal; kein Timer mit VoiceOver und im UI-Testmodus; Host-Stapel (Sheet über Tab, Sheet über Sheet, Abmelden in beliebiger Reihenfolge); genau eine Ansage je Meldung.
- `UndoCapsuleMetricsTests`: bestehende Fälle bleiben; Fall für die Bible-Leiste, falls `fix/task-undo` ihn nicht schon bringt.
- `TaskListModelTests`: Hooks feuern in `complete`, `setStatus` (nur bei abgeschlossenem Issue) und `didSave` (nur beim Wechsel offen → erledigt).

UI (`app/TagwerkUITests`):

- `TaskFlowUITests.testCreateEditCompleteUndo` und der neue Test von `fix/task-undo` (Planen → abhaken → Rückgängig) müssen unverändert grün bleiben.
- Neu: nach dem Abhaken in „Aufgaben“ und einem Wechsel nach „Planen“ existiert genau **eine** Taste „Rückgängig“ (`buttons.matching(...).count == 1`).
- Neu: „Erledigt“ im Zeitblock-Sheet zeigt „Rückgängig“ im Sheet; der Tipp öffnet die Aufgabe wieder.
- Neu: Board (Demo-Quellen des UI-Testmodus): „Verschieben“ → „Erledigt“ zeigt „Rückgängig“; der Tipp bringt die Karte zurück nach „Offen“.
- Neu: Suche: abhaken, „Rückgängig“, Treffer wieder offen.
- Audit-Tests der betroffenen Screens laufen lassen; die getönte Taste auf Glas gegen den Kontrast-Check prüfen (hell und dunkel).
- Gewichte in `ui-test-durations.txt` nachziehen.

Sichtprüfung mit Animationen (UI-Tests sehen Timer und Animationen nicht): Debug-Build mit `-TagwerkDemoData` im eigenen Simulator, Fälle 1 bis 9 aus Abschnitt 1.2 wiederholen. Erwartet: überall eine Kapsel auf der obersten Fläche, Ring mit echter Restzeit nach Tab- und Sheet-Wechsel, keine gestapelte Form bei Standardschrift.

### Schritt 6 · Nicht Teil dieses Plans

- E3 (wiederkehrende Erinnerungen): eigener Schreibpfad. Das `UndoCenter` braucht dafür nichts außer der Aktion; die Wiederherstellung der Fälligkeit gehört in `TaskListModel.undoComplete()` und `RemindersTaskProvider`.
- Zweiter Schritt aus E4 (übrige Kapseln auf das `UndoCenter`): erledigt in `feature/central-undo-local-capsules`. Erfassen, Trinken, Gewicht und Einkauf nutzen `environment.undo.show(...)`; der Adapter `UndoCapsule` mit lokalem Timer ist entfernt. Erfassen meldet seine Meldungen über `CaptureModel.onUndoOffered` / `onUndoWithdrawn` (verdrahtet in `AppEnvironment`), der Einkauf über `ShoppingTranslationModel.undoNoticeID` in `ShoppingListView`. Hosts: `DrinkSheet` und `ShoppingListSheet` (`.sheet`); `WeightDetailView` und die Seiten der Tabs liegen unter dem Host der `RootView`.
