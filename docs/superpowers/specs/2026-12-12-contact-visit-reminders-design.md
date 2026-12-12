# Freunde und Melde-Ampel: Design-Entwurf

Stand: 12. Dezember 2026. Status: Entwurf zur Entscheidung, nichts ist gebaut.
Mockups und Varianten: `docs/superpowers/mockups/2026-12-12-kontakte-melde-ampel-mockups.html` (Kürzel KA1–KA8).
Name der Funktion: „Freunde“.

## Entscheidungen des Besitzers (12.12.2026)

Alle Empfehlungen übernommen, mit zwei Abweichungen: **ein Telefonat zählt voll** (Gewicht 1 wie ein Treffen) und **kein Widget** (KA7a statt KA7b).

| Kürzel | Entscheidung |
|---|---|
| KA1a | Zeile „Freunde“ am Kopf von „Aufgaben“; Tab-Leiste bleibt unverändert |
| KA2a | Kontaktauswahl von iOS mit Mehrfachauswahl, ohne Kontakt-Berechtigung |
| KA3c | drei Arten mit Gewicht: getroffen 1, telefoniert **1**, geschrieben ¼ |
| KA4b | drei Kreise (14, 28, 84 Tage) mit eigenem Wert pro Person |
| KA5a | Grün / Gelb (Vorwarnzeit) / Rot ab Fälligkeitstag, Grau für „Noch offen“ und „Pausiert“, höchstens drei unter „Jetzt melden“ |
| KA6b | ein Vorschlag pro Tag im Tagesstart mit „Als Aufgabe übernehmen“; keine Mitteilung |
| KA7a | **kein Widget** |
| KA8c | Frage in der Abendroutine und Vorschläge aus vergangenen Kalenderterminen, nur zum Bestätigen |

Offene Fragen aus dem Mockup, beantwortet nach den Empfehlungen: keine Telefonnummer speichern, also keine Tasten „Anrufen“ oder „Nachricht“; Geburtstag nur als Marke in der Liste; keine Wochen-Mitteilung; Freunde bleiben für Assistent und KI-Planung unsichtbar; keine Apple Watch in dieser Runde.

## 1. Ziel

Tagwerk soll helfen, Freundschaften nicht aus Versehen einschlafen zu lassen. Der Besitzer übernimmt ausgewählte Kontakte, hält mit einem Tipp fest, wann er jemanden gesehen hat, und sieht an einer Ampel, bei wem es Zeit wäre, sich zu melden.

Wunsch im Wortlaut: „Kannst du noch hinzufügen, dass ich in der App noch meine Kontakte importieren kann und für meine Freunde notieren kann, wann ich sie zuletzt gesehen habe? Dann soll eine Ampel mir anzeigen, ob es wichtig wäre, mich mal wieder zu melden.“

## 2. Ziele, Nicht-Ziele, Anti-Ziele

**Ziele**

- Ausgewählte Personen aus dem Adressbuch übernehmen, ohne der App das Adressbuch zu öffnen.
- Ein Treffen mit einem Tipp festhalten; Datum, Art und Notiz nachtragen können.
- Eine Ampel pro Person, deren Regel sich in einem Satz erklären lässt.
- Ein Hinweis pro Tag an einem Ort, den der Besitzer ohnehin öffnet, mit dem Weg „als Aufgabe in den Tag“.
- Vollständig bedienbar mit VoiceOver, großer Schrift, hell und dunkel; die Ampel ist nie nur Farbe.

**Nicht-Ziele (diese Runde)**

- Kein Abgleich zurück ins Adressbuch, keine Bearbeitung von Kontakten.
- Keine automatische Erkennung von Anrufen oder Nachrichten (iOS gibt diese Daten Apps nicht).
- Keine Gruppen-Treffen als eigenes Objekt; ein Treffen mit drei Freunden sind drei Einträge.
- Keine Apple-Watch-Oberfläche, kein Sperrbildschirm-Widget.
- Keine Synchronisation zwischen Geräten (die App hat keine).

**Anti-Ziele**

- Kein CRM: keine Pflichtfelder, keine Statistiken pro Person, keine Punktzahlen, keine Ranglisten.
- Kein schlechtes Gewissen: keine Wand aus Rot, keine Mitteilung, die Versäumnisse aufzählt, keine Serien („Streaks“).
- Keine Daten an Server: Namen, Verlauf und Notizen verlassen das iPhone nicht, auch nicht über die KI-Funktionen.

## 3. Befund: Was die App heute hat

Aus dem Quelltext gelesen (Pfade unter `app/`):

| Bereich | Stand | Folge |
|---|---|---|
| Kontakte | Kein `Contacts`-Framework, kein `NSContactsUsageDescription`. | Der empfohlene Import (KA2a) braucht beides nicht. |
| Navigation | Vier Tabs in `Tagwerk/App/RootView.swift`. Am Kopf von „Aufgaben“ stehen vier Einstiege: „Einkaufsliste“, „Notizen“, „Bible Study“ und „Projektfortschritt“ (`Tasks/TasksEntrySection.swift`); Seiten über `TasksDestination`, die Zuordnung der Seiten in `Tasks/TaskListView.swift`. | Ein fünfter Einstieg folgt demselben Muster; „Freunde“ steht wie im Mockup direkt unter „Notizen“. |
| Persistenz | SwiftData, ein Container, feste Modell-Liste in `Persistence/ModelContainerFactory.swift`. Einstellungen in `AppSettings`. | Zwei neue `@Model`-Klassen, wenige neue Felder in `AppSettings`. |
| Sicherung | `Backup/BackupCoverage.swift` verlangt für jedes Modell eine Entscheidung (gesichert oder begründet ausgenommen). | Beide neuen Modelle werden gesichert. |
| Mitteilungen | 64 Plätze vergeben: 44 + 17 + 1 + 2 Reserve (`TagwerkCore/NotificationBudget.swift`). | Die Empfehlung kommt ohne Mitteilung aus. |
| Widgets | Lesen nur `widget-snapshot.json` aus der App Group. | Ein Freunde-Widget braucht neue Felder. |
| Routen | `TagwerkCore/AppRoute.swift` ist eine feste Liste ohne Parameter. | Eine neue feste Route `friends`. |
| Kalender | EventKit-Vollzugriff vorhanden (`RemindersKit/EventKitGateway.swift`). Vergangene Zeiträume liest schon die Suche über `RemindersKit/EventSearchReader.swift` (`EventSearching.events(in:calendarIDs:)`); Namen von Teilnehmern stehen nicht in `CalendarEvent`. | Vorschläge (KA8c) brauchen keine neue Lesefunktion, nur die Teilnehmernamen als neues Feld von `CalendarEvent`. |
| KI | Aufgaben und Notizen gehen nach Einwilligung an OpenAI (`Tagwerk/AI/`). | Freunde werden den KI-Werkzeugen nicht bereitgestellt. |

## 4. Funktionsumfang nach den Empfehlungen

1. **Ort:** Zeile „Freunde“ am Kopf von „Aufgaben“, mit den dringendsten Namen als Untertitel und der Zahl der fälligen Personen; eigene Seite im Navigationsstapel.
2. **Import:** Kontaktauswahl von iOS mit Mehrfachauswahl (`CNContactPickerViewController`), ohne Berechtigung. Dazu „Person ohne Kontakt anlegen“.
3. **Erfassen:** „Heute gesehen“ als Ein-Tipp-Aktion (Liste, Personenseite, Wischgeste), rücknehmbar über die vorhandene Rückgängig-Kapsel. Blatt „Kontakt festhalten“ mit Art (getroffen, telefoniert, geschrieben), Datum und Notiz.
4. **Rhythmus:** Drei Kreise mit je einem Zeitraum; eigener Wert pro Person möglich.
5. **Ampel:** Drei Stufen plus „Noch offen“ und „Pausiert“; Abschnitt „Jetzt melden“ zeigt höchstens drei Personen.
6. **Erinnern:** Abschnitt „Heute melden bei“ im Tagesstart mit einer Person; „Als Aufgabe übernehmen“ legt eine lokale Aufgabe an. Keine Mitteilung, keine Zeile in „Planen“.
7. **Widget:** keins (KA7a).
8. **Vorschläge:** Abschnitt „Wen hast du heute gesehen?“ in der Abendroutine; Vorschläge aus vergangenen Kalenderterminen zum Bestätigen.
9. **Dazu, ohne eigene Entscheidung:** Geburtstagsmarke (7 Tage vorher), „Später“ (eine Woche), „Pausieren“, Kurzbefehl-Aktion „Freund gesehen“ (ohne fertigen Siri-Satz, siehe Abschnitt 8), Treffer in der globalen Suche, Abschnitt in den Einstellungen.

## 5. Datenmodell (Skizze)

Lokal in SwiftData, im bestehenden Container. Namen der Typen sind Vorschläge.

**`FriendRecord`** (eine Person)

| Feld | Typ | Bedeutung |
|---|---|---|
| `id` | UUID | Schlüssel |
| `givenName`, `familyName` | String | Name; bei „ohne Kontakt“ nur `givenName` |
| `contactIdentifier` | String? | Kennung des Kontakts zum Zeitpunkt der Auswahl; nur für „erneut auswählen ersetzt statt verdoppelt“ |
| `thumbnail` | Data? | verkleinertes Foto (höchstens 120 × 120 Punkte), sonst Initialen |
| `birthdayMonth`, `birthdayDay` | Int? | Geburtstag ohne Jahr |
| `circle` | String | `close`, `friends`, `acquaintances` |
| `customIntervalDays` | Int? | eigener Rhythmus, überschreibt den Kreis |
| `snoozedUntil` | Tagesschlüssel? | „Später“ |
| `isPaused` | Bool | aus der Ampel genommen |
| `note` | String | ein Freitextfeld |
| `createdAt` | Date | |

Nicht gespeichert: Telefonnummern, E-Mail-Adressen, Adressen, weitere Kontaktfelder.

**`FriendContactRecord`** (ein Eintrag im Verlauf)

| Feld | Typ | Bedeutung |
|---|---|---|
| `id` | UUID | Schlüssel |
| `friendID` | UUID | Person |
| `day` | Tagesschlüssel | Kalendertag als Text „JJJJ-MM-TT“ (`NoteDayKey.string(_:)` in `TagwerkCore/NoteText.swift`), keine Uhrzeit |
| `kind` | String | `met`, `called`, `wrote` |
| `note` | String | optional |
| `source` | String | `manual`, `evening`, `calendar`, `siri`, `task` |
| `eventKey` | String? | Termin, aus dem der Eintrag stammt (gegen Doppelvorschläge) |

**`FriendSuggestionDismissal`** (nur bei KA8c): `eventKey` + `friendID` für abgelehnte Terminvorschläge. Gerätebezogen; in `BackupCoverage` begründet ausgenommen, wie `CalendarAlarmRecord`.

**`AppSettings`** (neue Felder): Zeiträume der drei Kreise in Tagen (Startwerte 14, 28, 84), Schalter „Vorschlag im Tagesstart“, „In der Abendroutine fragen“, „Vorschläge aus dem Kalender“.

**Reine Logik** in `Packages/TagwerkCore` (ohne SwiftData, voll testbar): `FriendLamp` mit Fälligkeit, Stufe, Sortierung und Tagesvorschlag.

## 6. Ampel-Formel

Größen pro Person:

- R = Rhythmus in Tagen (eigener Wert, sonst der des Kreises)
- Einträge k mit Tag dₖ und Gewicht wₖ
- Gewichte (entschieden, KA3c): getroffen w = 1, telefoniert w = 1, geschrieben w = ¼
- heute = aktueller Kalendertag

Rechenschritte:

1. Ruhe eines Eintrags: rₖ = dₖ + aufgerundet(wₖ · R) Tage
2. Fälligkeitstag: F = der späteste aller rₖ; bei „Später“ der spätere von F und dem Später-Tag
3. Resttage: T = F − heute
4. Vorwarnzeit: V = das größere von 2 und gerundet(R ÷ 4) Tagen

Stufen:

| Stufe | Bedingung | Form und Zeichen | Text |
|---|---|---|---|
| Grün | T > V | Kreis mit Haken | „Alles gut“ |
| Gelb | 0 < T ≤ V | Quadrat mit Uhr | „Bald melden“ |
| Rot | T ≤ 0 | Dreieck mit Ausrufezeichen | „Melde dich“ |
| Grau | kein Eintrag | gestrichelter Kreis | „Noch offen“ |
| Grau | pausiert | Pause-Zeichen | „Pausiert“ |

Eigenschaften der Regel:

- Ein schwächerer Kontakt kann eine laufende Frist nie verkürzen, weil stets der späteste Wert gilt.
- „Zuletzt gesehen“ in der Oberfläche nennt immer das letzte Treffen (`met`), unabhängig von der Ampel.
- Beispiel, R = 14: Treffen am 21. Nov. → F = 5. Dez. Am 12. Dez. ist T = −7, also Rot. Eine Nachricht am 12. Dez. gibt r = 12. Dez. + 4 Tage = 16. Dez., also Gelb (V = 4). Ein Treffen am 12. Dez. gibt F = 26. Dez., also Grün.

Sortierung der Liste: zuerst Rot nach größtem Rückstand im Verhältnis zum Rhythmus (−T ÷ R), dann Gelb nach kleinstem T, dann Grün nach F, dann „Noch offen“, zuletzt „Pausiert“. Eine Person mit Geburtstag in den nächsten 7 Tagen steht in ihrem Abschnitt oben.

Tagesvorschlag (KA6b): die erste Person der Sortierung, sofern Rot; sonst keiner. Mit „Später“ rückt die nächste nach, höchstens ein Vorschlag pro Tag.

Deckel: „Jetzt melden“ zeigt höchstens drei Personen, der Rest liegt hinter „weitere zeigen“. Die Zahl in der Zeile „Freunde“ zählt alle roten Personen.

Der Rhythmus R, die Gewichte und die Vorwarnzeit sind Setzungen dieses Entwurfs, keine gemessenen Werte. Ob sie zum Alltag des Besitzers passen, zeigt erst die Nutzung; die Werte der Kreise sind deshalb einstellbar.

## 7. Berechtigungen und Datenschutz

- **Kontakte:** Bei KA2a keine Berechtigung, kein Eintrag in der Info.plist. Die Auswahl läuft in einer Ansicht des Systems außerhalb des App-Prozesses; die App erhält nur die bestätigten Kontakte. Bei KA2b oder KA2c wären `NSContactsUsageDescription` (in `project.yml` und `Info.plist`), ein Schritt in der Einrichtung und die Zustände abgelehnt, eingeschränkt und voll nötig. Das Contacts-Framework verlangt keine zusätzliche Signier-Fähigkeit; das kostenlose Personal Team genügt.
- **Kalender:** Die Vorschläge (KA8c) nutzen den vorhandenen Vollzugriff und nur die in den Einstellungen gewählten Kalender. Der Abgleich läuft auf dem Gerät.
- **Speicherort:** SwiftData-Datenbank der App; Teil der verschlüsselten Sicherung.
- **KI:** Freunde, Verlauf und Notizen werden weder der Tagesplanung noch den Assistenten-Werkzeugen (`AppTools`, Suche des Assistenten) bereitgestellt. Ausnahme, die offen benannt wird: Eine über „Als Aufgabe übernehmen“ angelegte Aufgabe trägt den Vornamen im Titel und wird wie jede Aufgabe an die KI-Planung gegeben, wenn diese eingeschaltet ist. Der Hinweistext unter der Taste sagt das.
- **Widget:** entfällt (KA7a); keine Freundesdaten in der App Group.
- **Mitteilungen:** In der Empfehlung keine. Falls KA6c gewählt wird: Text ohne Namen.
- **Löschen:** Eine Person zu löschen entfernt auch ihren Verlauf. „Alle Freunde löschen“ steht in den Einstellungen der Funktion.

## 8. Betroffene Bereiche im Code

Neu:

- `app/Tagwerk/Friends/` (Modelle, Store, Listen- und Personenseite, Blatt, Kontaktauswahl als `UIViewControllerRepresentable`)
- `app/Packages/TagwerkCore/Sources/TagwerkCore/FriendLamp.swift` mit Tests

Geändert:

| Datei oder Ordner | Änderung |
|---|---|
| `Tagwerk/Persistence/ModelContainerFactory.swift` | neue Modelle im Schema |
| `Tagwerk/Persistence/AppSettings.swift` | Kreise und Schalter |
| `Tagwerk/Tasks/TasksEntrySection.swift`, `TasksDestination.swift`, `TaskListView.swift` | Zeile und Seiten (KA1a) |
| `Tagwerk/Routines/MorningSheet.swift` | Abschnitt „Heute melden bei“ (KA6b) |
| `Tagwerk/Routines/EveningSheet.swift` | Abschnitt „Wen hast du heute gesehen?“ (KA8b) |
| `Tagwerk/Persistence/LocalTask.swift`, `Tasks/` | Aufgabe mit Verweis auf die Person; Abhaken fragt nach dem Eintrag |
| `Tagwerk/Backup/BackupDTOs.swift`, `BackupCoverage.swift`, `BackupService.swift` | Sicherung und Wiederherstellung |
| `Tagwerk/Search/`, `Packages/TagwerkCore/.../Search/SearchResults.swift` | Personen als Treffer (neuer Abschnitt der Suche) |
| `Tagwerk/Settings/` (`SettingsDestination`, `SettingsSearchIndex`, neue Seite) | Einstellungen der Funktion |
| `Tagwerk/Intents/TagwerkIntents.swift`, `IntentServices.swift` | Aktion „Freund gesehen“ für die Kurzbefehle-App. Die zehn App-Kurzbefehle, die iOS je App zulässt, sind vergeben (`TagwerkIntents.swift`, Kommentar an `SetFocusIntent`); einen fertigen Siri-Satz gibt es deshalb nicht, `SiriPhraseCatalog.swift` und `AppShortcuts.xcstrings` bleiben unverändert. |
| `Packages/TagwerkCore/.../AppRoute.swift` | Route `friends` |
| `Packages/TagwerkCore/.../CalendarEvent.swift`, `Packages/RemindersKit/.../EventKitGateway.swift` | Teilnehmernamen als Feld von `CalendarEvent` (KA8c); gelesen wird über den vorhandenen `EventSearchReader` |
| `Localizable.xcstrings` (App) | Deutsch und Englisch |
| `TagwerkTests/`, `TagwerkUITests/`, Demo-Daten des UI-Testmodus | Tests, Audits, Beispielpersonen |

Nicht geändert bei den Empfehlungen: `project.yml` (keine neue Berechtigung, kein neues Ziel), `TagwerkShare`, `NotificationBudget`, Watch-Ziele.

## 9. Stränge für die Umsetzung

Reihenfolge so, dass nach jedem Strang etwas Benutzbares steht. Laut Arbeitsregel höchstens zwei Umsetzungs-Agenten zugleich; S1 muss vor allen anderen fertig sein.

| Strang | Inhalt | Hängt ab von | Entscheidungen |
|---|---|---|---|
| **S1 Kern** | `FriendLamp` in TagwerkCore mit Tests; beide Modelle, Store, Schema; Sicherung | – | KA3, KA4, KA5 |
| **S2 Liste und Erfassen** | Zeile in „Aufgaben“, Liste, Personenseite, Blatt, „Heute gesehen“ mit Rückgängig, Kontaktauswahl, „ohne Kontakt“, Einstellungen, Demo-Daten, UI-Tests und Audits | S1 | KA1, KA2 |
| **S3 Tagesstart und Aufgabe** | Abschnitt im Tagesstart, „Als Aufgabe übernehmen“, Rückfrage beim Abhaken, „Später“, „Pausieren“, Geburtstagsmarke | S2 | KA6 |
| **S4 Abendroutine, Suche, Siri** | Abschnitt in der Abendroutine, Treffer in der Suche, Kurzbefehl | S2 | KA8 |
| **S5 Kalendervorschläge** | Lesen vergangener Termine, Namensabgleich, Vorschlagskarte, Ablehnungen | S2 | KA8 |

S3 und S4 können parallel laufen; S5 folgt nach S4. Vor S2 lohnt eine kurze Prüfung auf dem Gerät, welche Felder die Kontaktauswahl liefert (Vorschaubild, Geburtstag ohne Jahr).

## 10. Risiken und offene Punkte

| Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|
| Die Kontaktauswahl liefert das Vorschaubild oder den Geburtstag nicht zuverlässig | ungeprüft | Prüfung vor S2; Rückfall auf Initialen, Geburtstag von Hand |
| Kopie veraltet (Name, Foto) bei KA2a | sicher, aber selten störend | „Aus Kontakten aktualisieren“ auf der Personenseite öffnet die Auswahl erneut; Abgleich über `contactIdentifier` |
| Ampel verliert Glaubwürdigkeit, wenn Treffen nicht eingetragen werden | das Hauptrisiko der Funktion | Abendroutine und Kalendervorschläge (KA8); „Heute gesehen“ mit einem Tipp |
| Zu viel Rot nach einigen Wochen | wahrscheinlich bei mehr als etwa zehn Personen | Deckel von drei, „Später“, „Pausieren“, Start in Grau; notfalls Kulanz (KA5b) nachrüsten |
| Fehltreffer bei Kalendervorschlägen (häufige Vornamen, Serientermine) | wahrscheinlich | nur Vorschlag, Ganzwort-Abgleich, eindeutiger Vorname nötig, höchstens drei Vorschläge, Ablehnung wird gemerkt, Schalter |
| Namen gelangen über Aufgabentitel an die KI-Planung | tritt ein, sobald „Als Aufgabe übernehmen“ genutzt wird und die KI-Planung an ist | Hinweistext; Entscheidung des Besitzers (Frage 8) |
| Gewichte und Schwellen sind ungeprüfte Setzungen | sicher | Kreise einstellbar; Gewichte nach einigen Wochen Nutzung überprüfen |
| Schema-Erweiterung | gering (nur neue Modelle und neue optionale Felder) | Test mit einer Datenbank des Vorstands, Sicherung vor dem ersten Start auf dem Gerät |
| UI-Audits (Kontrast, große Schrift) | mittel | Ampel nutzt die vorhandenen Textfarben `TextGreen`, `TextOrange`, `TextRed`; Marke bricht bei großer Schrift unter den Namen um; kein reines Gelb |
| Fünfter Tab (falls KA1b) | Umbau an Tab-Leiste, Fokus-Leiste, Rückgängig-Kapsel und vielen UI-Tests | spricht für KA1a |
| Mitteilungsplatz (falls KA6c) | nimmt einen von zwei Reserveplätzen | spricht für KA6b |

Die offenen Fragen des Mockups sind beantwortet (siehe „Entscheidungen des Besitzers“ oben).

## 11. Korrekturen nach der Prüfung am Quelltext (12.12.2026)

Beim Schreiben des Umsetzungsplans (`docs/superpowers/plans/2026-12-12-contact-visit-reminders.md`) wurden vier Angaben berichtigt; die Entscheidungen des Besitzers sind unberührt.

1. Abschnitt 3 und 8, Navigation: Am Kopf von „Aufgaben“ stehen vier Einstiege, nicht zwei; die Seiten ordnet `Tasks/TaskListView.swift` zu.
2. Abschnitt 3 und 8, Kalender: Vergangene Termine liest der vorhandene `EventSearchReader`; neu ist nur das Feld für Teilnehmernamen.
3. Abschnitt 5: `PlanDay` hat keine Eigenschaft `dayKey`; der Tagesschlüssel ist `NoteDayKey.string(_:)`.
4. Abschnitt 4 und 8, Siri: Die zehn App-Kurzbefehle sind vergeben. „Freund gesehen“ wird eine Aktion für die Kurzbefehle-App ohne fertigen Siri-Satz.
