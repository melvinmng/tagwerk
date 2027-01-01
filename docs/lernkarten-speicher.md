# Eigene Lernkarten im App-Speicher

## Einstieg für die Oberfläche

Die App stellt `environment.recall` als `@MainActor @Observable RecallStore` bereit. Alle Aufrufe laufen synchron auf dem gemeinsamen Hauptkontext. Die Sammlung enthält ausschließlich eigene Karten. Mitgelieferte Ratschläge bleiben getrennt. Tagesstart und Widget öffnen dieselbe Übung wie die Stapelübersicht.

```swift
var revision: Int { get }
func library(forWidget: Bool = false) throws -> RecallLibrary
func dueCards(on day: PlanDay, deckID: UUID? = nil) throws -> [RecallCard]
func target(for source: RecallSource) throws -> RecallTarget?

func createDeck(name: String) throws -> UUID
func renameDeck(_ expected: RecallDeck, name: String) throws
func deleteDeck(_ expected: RecallDeck, cards: [RecallCard]) throws

func createCard(deckID: UUID, front: String, back: String, source: RecallSource? = nil) throws -> UUID
func editCard(_ expected: RecallCard, deckID: UUID, front: String, back: String, source: RecallSource?) throws
func deleteCard(_ expected: RecallCard) throws
func review(_ expected: RecallCard, event: RecallReview) throws -> RecallSchedule

func importArchive(_ data: Data, as format: RecallExchange.Format) throws
func exportArchive(as format: RecallExchange.Format) throws -> Data
func importSides(_ data: Data, as format: RecallStudyText, deckName: String) throws -> UUID
func exportSides(deckID: UUID, as format: RecallStudyText) throws -> Data
```

- `library()` liefert einen Wert mit `decks`, `cards` und `card(id:)`. Direkt aus der beobachteten Ansicht lesen. Eigene Schreibvorgänge, eine Wiederherstellung und eingespielte Cloud-Daten erhöhen `revision`. Die Quellenprüfung beobachtet zusätzlich Notizen, Sperrsitzung und Buchbestand. Bei geschlossener Sperre offene Ansichten und Entwürfe mit geschützten Inhalten verwerfen. Ein früherer Rückgabewert lässt sich nachträglich nicht entziehen.
- Für den lokalen Tag `PlanDay(date: now, calendar: calendar)` mit gregorianischem Kalender in der gewünschten Zeitzone übergeben. Ungesehene und bis einschließlich dieses Tages fällige Karten erscheinen in Einfügereihenfolge. Ohne Stapel-ID gilt die Auswahl für alle sichtbaren Karten.
- Bei Bearbeitung und Löschung den angezeigten Ausgangswert übergeben. Für die Stapellöschung zusätzlich alle zu diesem Zeitpunkt angezeigten Karten des Stapels in der Reihenfolge von `library.cards.filter { $0.deckID == deck.id }` übergeben. Die Löschung umfasst auch deren Verlauf. Verschieben mit `editCard` behält Identität und Verlauf. `source: nil` entfernt einen für den Export freigegebenen Verweis.
- Pro bewusster Bewertung einmal `RecallReview(day: day, rating: .easy)` erzeugen. Weitere Werte sind `.again` und `.hard`. Einen erneuten Zustellversuch mit derselben Ereignis-ID ausführen. Ein Doppeltipp mit demselben Ausgangswert scheitert an `RecallStore.Failure.changed`, eine bereits verwendete ID bei aktuellem Kartenstand an `RecallLibraryError.duplicateReview`. Nach erneutem Laden erlaubt ein neues Ereignis bewusstes Üben am selben Tag.
- Bei `.changed` den Stand neu lesen und vor einem erneuten Schreibversuch bestätigen lassen. Bei `.sourceUnavailable` Zugriff erneut prüfen. Validierungsfehler aus `RecallLibraryError`, `RecallSchedule.ScheduleError` und `RecallExchangeError` bleiben unterscheidbar. Bei Speicher- oder Lesefehlern keinen leeren Ersatzbestand anlegen. Fehlermeldungen ohne Eingabetexte oder Quellinhalte ausgeben.
- Vollständige [Austauschdateien](lernkarten-austausch.md) in `.json`, `.csv` und `.markdown` werden nach Prüfung als Ganzes angehängt. Eine ID-Kollision bricht den gesamten Import ab. Die Profile `.anki` und `.remNote` erzeugen jeweils einen neuen Stapel ohne Verlauf. Alle Exporte dieser API sind Klartext und brauchen eine ausdrückliche Freigabe. Ein unzulässiger Verweis bricht den betroffenen Export vollständig ab.

## Oberfläche und weitere Einstiege

Das Modul `AppModule.recall` ist standardmäßig ausgeschaltet. Die Auswahl im Onboarding oder unter „Module verwalten“ schaltet die Kachel „Lernkarten“ in „Plugins“ frei. Ausschalten beendet den Einstieg und erhält die Sammlung.

- Für den Einstieg über `tagwerk://recall/study` löst die App das Ziel erst nach der Einrichtung auf. Die Freigabe und die Auswahl der Karten sind unter „Tagesstart und Widget“ beschrieben.
- Für den Tagesstart `RecallStudyView()` als Sheet mit derselben App-Umgebung präsentieren. Mit `deckID:` lässt sich die Sitzung auf einen Stapel begrenzen. Die Sitzung läuft ab Öffnen für höchstens 120 Sekunden einschließlich Hintergrundzeit. Jede Bewertung speichert sofort. Schließen und Zeitablauf bewerten keine weiteren Karten.
- „Als Lernkarte sichern“ im Mehr-Menü einer Notiz verwendet die erste Klartextzeile als Vorderseite und den Rest als Rückseite. Bei einer einzigen Zeile bleibt die Frage zum Ausfüllen frei. Die Aktion übernimmt keine Anhänge. Gesperrte und private Notizen sind auch bei offener Sitzung ausgeschlossen. Ändert sich der Notiztext während der Bearbeitung, verliert der Vorschlag seine Gültigkeit.
- Die Buchzusammenfassung bietet die Aktion auch ohne Anmeldung an. Die Vorderseite enthält das Kapitel. Die Rückseite übernimmt die bereits angezeigte Zusammenfassung, sonst die markierte Passage oder den lokal gelesenen Seitenbereich. Die Aktion startet keine Modellanfrage. Der Schalter im Editor bestimmt, ob der Verweis die erste Seite des Abschnitts mitführt.
- Beide Einstiege öffnen `RecallCardEditor(source:proposedSides:permitsProposal:)`. Die Quellprüfung gilt beim Öffnen, nach dem Lesen und unmittelbar vor dem Speichern. Beide Seiten lassen sich ändern. Der Stapel ist wählbar oder direkt im Editor anlegbar. Der Quellenverweis bleibt beim Erstellen gebunden.
- Die Dateivorschau prüft die vollständige Sammlung auf Kollisionen. Als Textbeispiel beim Import kommt nur eine Karte ohne Quellenverweis infrage. Nach der Bestätigung liest die App die Datei erneut und prüft sie gegen den Fingerabdruck der Vorschau. Beim Export erfolgt die Freigabe vor der Ordnerwahl. Danach erzeugt die App die Daten unter den aktuellen Zugriffsrechten erneut, vergleicht den Fingerabdruck und schreibt unter einem neuen Namen ohne Überschreibrecht.

## Tagesstart und Widget

Bei aktivem Modul bietet der heutige Tagesstart die Übung an, sobald mindestens eine zugängliche Karte neu oder fällig ist. Die Übung lässt den Tagesstart offen. Sie braucht keine Widget-Freigabe.

Für das Home-Bildschirm-Widget ist auf jedem Gerät eine eigene Freigabe unter „Lernkarten“ oder „Module verwalten“ erforderlich. Ältere Installationen starten ohne Freigabe. Die App Group erhält nur `recall.widget.allowed` und `recall.widget.counts.v1` mit sieben lokalen Kalendertagen und je einer Anzahl. SwiftData, Sicherungsformat und privater Abgleich bleiben unverändert. Es werden keine Seiten, Titel, IDs oder Einzelbewertungen übertragen. `library(forWidget: true)` prüft die Quellen wie beim Klartextexport. Private und gesperrte Notizen bleiben auch während einer Entsperrung ausgeschlossen.

Der feste Link `tagwerk://recall/study` prüft Einrichtung, Modul, Freigabe und Fälligkeit erneut. Ohne Freigabe führt er zu den Moduleinstellungen, bei leerer Auswahl zur Sammlung. Die Widget-Sitzung behält den strengeren Quellenfilter. Änderungen an Karten oder Quellen, Vorder- und Hintergrundwechsel und wesentliche Uhrzeitänderungen aktualisieren die Vorschau. Die Timeline wechselt um lokale Mitternacht und zeigt nach sieben Tagen ohne Aktualisierung keine Zahl mehr.

Beim Widerruf, Ausschalten des Moduls oder Neustart der Einrichtung entfernt die App Freigabe und Zahlen sofort. Lesefehler leeren die Zahlen. WidgetKit entscheidet, wann es eine schon gerenderte Ansicht ersetzt. Die tatsächliche Verzögerung, Gerätewechsel, VoiceOver und die Darstellung bei größter Schrift sind auf iOS zu prüfen.

## Quellen

`try RecallSource(kind: .note, id: note.id)` und `try book.recallSource(page: 17)` erzeugen Verweise. Bei Büchern ist die Seite optional und zählt ab 1. `ReadingBook.recallID` verwendet die ersten 16 Bytes von SHA-256 über die UTF-8-Darstellung der bestehenden PDF-Hash-ID. Eine Umbenennung und erneutes Einlesen derselben PDF ändern diese Zuordnung nicht.

Vor dem Öffnen `try environment.recall.target(for: source)` aufrufen. Das Ergebnis ist `.note(UUID)`, `.book(id: String, page: Int?)` oder `nil`. Die bestehende Sperrprüfung der Zielansicht bleibt erforderlich. Die Auflösung liest keine Notiztexte oder PDF-Seitentexte in die Karte ein. Sie prüft Papierkorb, Ordner, aktuelle Sperrsitzung und bei Büchern eindeutige Metadaten, lokale Verfügbarkeit, PDF-Schutz, Kopiererlaubnis und Seitenzahl. Markierte und private Notizen sind auch bei offener Sitzung vom Klartextexport ausgeschlossen. Solche Verweise lassen sich nicht entfernen oder durch andere Quellen ersetzen. Für Notizen müssen das Notizmodul und gegebenenfalls das zugehörige Journal-, Bible-Study- oder Einkaufsmodul aktiv sein. Bei Büchern muss das Büchermodul aktiv sein.

Für eine Notiz muss die UUID genau einen Datensatz mit bekannter Notizart bezeichnen. Die gesamte Ordnerkette muss eindeutig, vollständig und frei von Zyklen sein. Unbekannte Ordnerrollen sperren den Zugriff. Bei solchen Unstimmigkeiten liefert `target(for:)` den Wert `nil`, die Karte bleibt ausgeblendet und der betroffene Klartextexport bricht ab. Lesefehler aus SwiftData werden weitergegeben.

Import, Abgleich und verschlüsselte Sicherung erhalten Verweise unabhängig vom lokalen Quellenbestand. Solange eine Quelle fehlt oder gesperrt ist, blendet der Store die Karte auch bei Fälligkeit aus und verhindert das Löschen des gesamten Stapels über eine unvollständige Ansicht. Nach dem Entsperren, Wiederherstellen der Notiz oder erneuten Laden derselben PDF wird der Verweis wieder geprüft. Bei dauerhaft verlorener Quelle bleibt die Karte im geschützten Bestand.

## Migration und Wiederherstellung

Der vorherige SwiftData-Bestand enthält keine eigenen Lernkarten. `TagwerkSchemaV1` erhält über die automatische leichtgewichtige Migration zwei neue Tabellen mit Standardwerten und ohne Beziehungen oder eindeutige Datenbankattribute. Bestehende Tabellen, Speicherort und CloudKit-Konfiguration des lokalen Containers bleiben gleich. Das erste Öffnen liefert eine leere Sammlung. Erneutes Öffnen erzeugt keine Startdaten.

- `RecallDeckRecord` enthält UUID, Formatversion 1, Position und Namen.
- `RecallCardRecord` enthält UUID, Formatversion 1, Position, Stapel-UUID und die JSON-Daten der Seiten, des optionalen Verweises und der geordneten Bewertungen. Der Lernstand wird nach den Regeln von Version 1 rekonstruiert. Gleichzeitige Einfügungen mit gleicher Position werden nach UUID geordnet.
- Die Dateisicherung behält ihre äußere Schemaversion. Nur verschlüsselte manuelle und automatische Sicherungen sowie verschlüsselte Sicherheitskopien enthalten `entities.recall` mit `version: 1`, `decks` und `cards`. Unverschlüsselte Dateien mit diesem Feld werden abgewiesen. Fehlendes Feld erhält den lokalen Bestand, zwei explizit leere Listen löschen ihn. Der Vergleich zeigt getrennte Anzahlen. Bei ausgeschalteter Verschlüsselung weist er vor einer Ersetzung auf die Lücke in der Sicherheitskopie hin.
- Inspektion und Wiederherstellung prüfen vor der Ersetzung Versionen, Identitäten, Stapelzuordnung, Inhalte und Ereignisfolgen. Ein späterer Fehler beim Einspielen der Wecker stellt den vorherigen Kartenstand aus dem Arbeitsspeicher wieder her. Eine unverschlüsselte Sicherheitskopie ermöglicht nach erfolgreicher Ersetzung keine spätere Rückkehr zum alten Lernstand.

## Privater Abgleich

Die App nutzt den bestehenden privaten CloudKit-Datenbestand mit den Schlüsseln `RecallDeckRecord/<UUID>` und `RecallCardRecord/<UUID>`. Der Hauptsnapshot verwendet für Lernstapel mindestens Version 2. Schlafnächte, Versuche, Lernziele und Playbooks erfordern mindestens Version 3, ein geführter Profilkatalog mindestens Version 4 und Entscheidungskarten Version 5. Sobald der Profilkatalog mit einer Tabelle aus Version 3 zusammentrifft, schreibt die App ebenfalls Version 5. Frühere Leser für Version 4 kennen nur einen Teil dieser Tabellen. Ältere Clients halten den Abgleich bis zur Aktualisierung an. Die getrennte Buchdatei und ihr Versionsfeld bleiben unverändert.

Der Abgleich prüft beide Seiten und den zusammengeführten Bestand vor der Veröffentlichung. Änderungen verschiedener Karten können getrennt übernommen werden. Abweichende Versionen derselben Karte einschließlich ihrer Bewertungen erfordern eine Entscheidung. Löschung gegen Änderung eines Stapels umfasst die zugehörigen Karten. Dieselbe Ereignis-ID auf verschiedenen Karten erfordert eine gemeinsame Entscheidung. Ändert sich einer der geprüften Werte, verfällt die alte Auswahl. Die Konfliktanzeige enthält nur Gattungsbezeichnungen und Änderungsarten. Inhalte werden weder als Titel übernommen noch an Telemetrie übergeben.

Die vollständige Sammlung und alle Bewertungen müssen in den Arbeitsspeicher passen. Die synthetischen Testgruppen heißen `RecallStoreTests`, `RecallBackupTests` und `RecallCloudTests`. Die Prüfung der tatsächlichen SwiftData-Migration, PDF-Berechtigungen, Dateiverschlüsselung und des Abgleichs auf Apple-Geräten bleibt Teil der iOS-Abnahme.
