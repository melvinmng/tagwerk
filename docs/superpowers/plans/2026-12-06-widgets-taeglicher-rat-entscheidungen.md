# Rat des Tages (#364) und Planen-Widgets (#363): Entscheidungsliste

Stand: 6. Dezember 2026. Mockups: `docs/superpowers/mockups/2026-12-06-widgets-taeglicher-rat-mockups.html`.
Umsetzungsplan: `docs/superpowers/plans/2026-12-06-widgets-taeglicher-rat.md`. Nichts davon ist gebaut.

## Entschieden (Nutzer, 6. Dezember 2026)

Alle Empfehlungen sind angenommen:

| Kürzel | Entschieden |
|---|---|
| WR1 | **WR1c**: Abschnitt im Tagesstart und Zeile in „Planen“ |
| WR2 | **WR2b**: Vorder- und Rückseite |
| WR3 | **WR3a**: feste Reihenfolge 1–30 nach Kalendertag, danach von vorn |
| WR4 | **WR4b**: dazu die Liste „Alle Karten“ |
| WR5 | **WR5b**: eigenes Widget „Rat des Tages“ (klein, mittel, Sperrbildschirm rechteckig) |
| WR6 | **WR6b**: „Tagesplan“ groß und rund auf dem Sperrbildschirm, dazu „Ungeplant“ klein |
| WR7 | **WR7b**: feste Ziele je Widget (`plan/today`, `plan/unplanned`, `advice/today`) |
| WR8 | **WR8a**: keine Tasten in Widgets |
| WR9 | **WR9a**: nur Schalter, keine Mitteilung |

Antworten auf die offenen Fragen:

- **Startdatum:** Karte 1 fällt auf ein festes Datum, eine Konstante in `TagwerkCore`: Montag, 7. Dezember 2026. Tage davor laufen rückwärts weiter (6. Dezember 2026 ist Karte 30). Das Rat-Widget braucht aus der App nur noch den Hauptschalter. Damit ist Annahme 2 unten ersetzt; das Beispiel der Mockups („6. Dezember = Karte 7“) gilt mit diesem Anker für den 13. Dezember.
- **Englisch:** Die englische Fassung aller 30 Karten (alle Felder) und der 4 Teilnamen entsteht in derselben Runde, als eigener Strang des Plans mit Qualitätskriterien. Die Kartentexte liegen als eine JSON-Datei je Sprache im Paket `TagwerkCore`, nicht im String-Katalog (Begründung im Plan, Abschnitt „Wo die Kartentexte liegen“).
- **Name:** „Rat des Tages“; englisch vorgeschlagen „Daily advice“ (im Plan Annahme A1, noch zu bestätigen).
- **Urheberrecht:** vom Nutzer geklärt; die Kartentexte dürfen im öffentlichen Repo liegen.

Beim Planen aus dem Quelltext neu festgestellt (Einzelheiten im Plan):

- Die Ablage „Ungeplant“ gibt es nur in der Wochen- und Monatsansicht, nicht in der Tagesansicht. `plan/unplanned` öffnet deshalb die Wochenansicht mit aufgezogener Ablage (Plan, Annahme A8).
- Das Bild WR9a zeigt einen Hauptschalter und zwei Ortsschalter. Der Plan baut es so (Annahme A2, noch zu bestätigen); mit nur einem Schalter entfielen zwei Zeilen.

Die folgenden Abschnitte sind der Stand vor den Entscheidungen und bleiben als Begründung stehen.

## Entscheidungen

| Kürzel | Frage | Varianten | Empfehlung | Grund |
|---|---|---|---|---|
| WR1 | Ort des Rats in der App | a Zeile in „Planen“ · b Abschnitt im Tagesstart · c beides | **WR1c** | Der Tagesstart ist freiwillig und abschaltbar; erst die Zeile in „Planen“ stellt sicher, dass der Rat täglich auftaucht. |
| WR2 | Aufbau der Karte | a alles auf einer Seite · b Vorder- und Rückseite · c Merksatz und Praxistipp, Rest unter „Mehr“ | **WR2b** | Entspricht dem gelieferten Kartenformat (vorne Titel und Prüffrage, hinten Antwort) und kostet einen Tipp. |
| WR3 | Wechselregel | a feste Reihenfolge 1–30 nach Kalendertag, danach von vorn · b gemischt je Runde · c weiter erst nach dem Ansehen | **WR3a** | Die Karten bauen in vier Teilen aufeinander auf; die Regel ist ohne gespeicherten Fortschritt aus dem Datum berechenbar, auch im Widget. |
| WR4 | Blättern und Merken | a nur die Tageskarte · b dazu „Alle Karten“ · c dazu Favoriten und „Nächste Karte“ | **WR4b** | Macht verpasste Karten erreichbar, ohne neuen Speicher; „Nächste Karte“ widerspräche WR3a. |
| WR5 | Rat als Widget | a kein Widget · b eigenes Widget „Rat des Tages“ (klein, mittel, Sperrbildschirm rechteckig) · c Zeile im Widget „Heute“ | **WR5b** | Braucht den Plan-Schnappschuss nicht und veraltet deshalb nie; „Heute“ hat keinen Platz für eine weitere Zeile. |
| WR6 | Neue Planen-Widgets | a „Tagesplan“ groß und runder Sperrbildschirm-Platz · b dazu „Ungeplant“ klein · c dazu „Woche“ mittel | **WR6b** | Schließt die zwei Lücken bei den Größen und gibt der Schublade „Ungeplant“ einen Einstieg; die Woche verlangt den größten Umbau am Schnappschuss. |
| WR7 | Ziel eines Tipps | a immer „Planen heute“ · b feste Ziele je Widget (`plan/today`, `plan/unplanned`, `advice/today`) · c Tipp auf einen Eintrag öffnet dessen Blatt | **WR7b** | Zwei neue feste Routen im Rahmen der bestehenden Link-Regel; c verlangt Routen mit Parameter. |
| WR8 | Tasten in Widgets | a keine · b Fokus-Aufgaben abhaken · c „Umdrehen“ am Rat-Widget | **WR8a** | #363 verlangt Einstiege, keine Bedienung; b ist ein eigenständiger Ausbau mit neuem Datenfeld und neuem Intent. |
| WR9 | Mitteilung und Einstellungen | a nur Schalter, keine Mitteilung · b eigene tägliche Mitteilung mit Uhrzeit · c Merksatz in der Tagesstart-Erinnerung | **WR9a** | Alle 64 Mitteilungsplätze sind vergeben; Widget und Planen-Zeile decken „taucht jeden Tag auf“ ohne Mitteilung. |

Abhängigkeiten zwischen den Entscheidungen:

- WR5b setzt für seinen Hauptvorteil (nie veraltet) WR3a oder WR3b voraus. Mit WR3c braucht das Widget den Fortschritt aus der App.
- WR4c („Nächste Karte“) ist mit WR3a nicht vereinbar, ohne die Datumsregel aufzugeben.
- WR7b braucht `plan/unplanned` nur mit WR6b oder WR6c, `advice/today` nur mit WR5b, `plan/week` nur mit WR6c.
- WR8c setzt WR5b voraus und ändert dessen Darstellung (Vorderseite statt Merksatz).

## Annahmen

1. Name der Funktion: „Rat des Tages“, englisch „Daily advice“.
2. Der Rat ist nach dem Update eingeschaltet. ~~Der Einschalttag ist das Startdatum und zeigt Karte 1.~~ Ersetzt durch das feste Startdatum 7. Dezember 2026 (siehe „Entschieden“).
3. Die englischen Kartentexte entstehen als eigene Übersetzung der deutschen Zusammenfassungen und liegen als Datei je Sprache im Paket `TagwerkCore`, nicht im String-Katalog.
4. Die Zeile in „Planen“ lässt sich wie die Tagesstart-Karte für den Tag ausblenden und erscheint am nächsten Tag wieder.
5. Der Rat erscheint nur am heutigen Tag; andere Tage in „Planen“ zeigen keine Karte.
6. Die Karte öffnet sich als Blatt über „Planen“, wie Tagesstart und Tagesabschluss.
7. „Ungeplant“ zählt dieselben Aufgaben wie die Schublade in „Planen“.
8. Der Tageswechsel folgt dem Kalendertag in der Gerätezeitzone, wie der Plan.

## Technische Randbedingungen aus dem Quelltext

- **Datenweg der Widgets:** Sie lesen nur `widget-snapshot.json` aus der App Group, kein SwiftData und kein EventKit (`app/TagwerkWidget/SnapshotProvider.swift`). Die Datei enthält drei Tage (`AppEnvironment.swift` Z. 1280) mit Einträgen, Deadline-Zahl, Ernährung und Gewohnheitszähler. Ungeplante Aufgaben, Fokus-Aufgaben, Kapazität und eine ganze Woche fehlen. Neue Felder sind als optionale Felder ohne neue Schemaversion möglich.
- **Veralten:** Fehlt der heutige Tag in der Datei, zeigen Plan-Widgets „Tagwerk öffnen, um den Plan zu laden“. Das betrifft alle Plan-Widgets aus WR6 nach drei Tagen ohne App, nicht aber das Rat-Widget aus WR5b.
- **Zeitachse und Kontingent:** Höchstens 30 Einträge über 24 Stunden, Ende mit `.atEnd`; die App lädt Widgets nur neu, wenn sich der Dateiinhalt geändert hat (`WidgetSnapshotWriter.swift`). Das Rat-Widget braucht einen Eintrag je Tag.
- **Rat-Widget:** Braucht aus der App nur Startdatum und Hauptschalter (App Group). Die Kartentexte können im Paket `TagwerkCore` liegen, von dem die Widget-Erweiterung bereits abhängt.
- **Vorhandene Größen:** „Als Nächstes“ klein, Sperrbildschirm rechteckig und einzeilig; „Heute“ mittel. Es fehlen groß und Sperrbildschirm rund. StandBy zeigt kleine Widgets von sich aus.
- **Links:** `AppRoute` ist eine feste Liste ohne Parameter; Abfrageteile werden absichtlich verworfen, Links navigieren nur und schreiben nie (`TagwerkCore/AppRoute.swift`). Nach Planen führt heute nur `plan/today`.
- **Tasten:** `Button(intent:)` gibt es nur in der Fokus-Live-Activity. Schreibende Kontrollzentrum-Tasten laufen über `LiveActivityIntent` im App-Prozess (`Controls/Shared/ControlIntents.swift`); das Muster ist in einem Home-Screen-Widget noch nicht benutzt.
- **Kopf von „Planen“:** Bis zu drei Karten über der Zeitleiste (Tagesstart oder Fokus, Wochenplanung, Deadlines; `Planning/DayView.swift` Z. 120–122). Eine vierte muss einzeilig und ausblendbar sein.
- **Mitteilungen:** 64 Plätze, vollständig verteilt: 44 Aufgaben und Deadlines, 17 Routinen (12 Abend, 1 Tagesstart, 1 Wochenplanung, 3 Bible Study), 1 Fokus, 2 Reserve (`NotificationBudget.swift`). Die Tagesstart-Erinnerung ist eine wiederholte Mitteilung mit festem Text und kann keinen täglich wechselnden Merksatz tragen (`RoutineNotificationScheduler.swift` Z. 84–87).
- **Sprache:** Quellsprache Deutsch, Englisch durchgehend gepflegt. Für die Karten fehlen 184 englische Texte (30 Karten × 6 Felder, 4 Teilnamen).
- **Projekt:** Neue Widgets sind Einträge im bestehenden `WidgetBundle`, kein neues Ziel und damit kein neuer Signierdurchgang. Mindestversion iOS 27.0.
- **Kartendaten:** Das Feld des Praxistipps heißt `praxis`, nicht `praxistipp`.

## Offen für die Entscheidung (beantwortet am 6. Dezember 2026, siehe „Entschieden“)

- Beginnt Karte 1 am Einschalttag (Annahme 2) oder an einem festen Datum? Mit festem Datum bräuchte das Rat-Widget keinen Wert aus der App.
- Entsteht die englische Fassung in derselben Runde, oder zeigt die englische App zunächst die deutschen Karten?

## Nicht geprüft

Verhalten am Gerät, StandBy und Widget-Galerie. Es wurde nichts gebaut oder ausgeführt; die Mockups wurden nur als HTML gerendert.
