# NEU-06 · Lokales Entscheidungsprotokoll

## Einstieg und Verhalten

Unter „Plugins“ → „Module verwalten“ → „Reflexion und Glaube“ lässt sich „Entscheidungen“ einschalten. Die Auswahl ist auch bei der Ersteinrichtung verfügbar. Auf neuen und bestehenden Installationen ist das Modul zunächst aus. Ausschalten schließt die Sitzung und entfernt den Einstieg. Gespeicherte Karten bleiben erhalten.

Die Karte enthält eine Frage, mindestens zwei unterschiedliche Optionen, eine gewählte Option, Annahmen, eine überprüfbare Prognose und deren Wahrscheinlichkeit. Die Eingabe beginnt bei 50 Prozent und lässt sich in Fünferschritten von 0 bis 100 ändern. Das Prüfdatum ist ein lokaler Kalendertag, voreingestellt auf heute plus 30 Tage. „Heute prüfen“ setzt es auf heute. Eine Prüfung ist auch vor dem Termin möglich.

Die Chronik zeigt alle Karten nach Erstellungszeit absteigend. Die Wiedervorlagen zeigen zusätzlich alle offenen Karten bis einschließlich heute, älteste Fälligkeit zuerst. Die ursprüngliche Prognose bleibt unverändert. Eine einmalige Prüfung erfasst ausdrücklich Ja oder Nein, das tatsächliche Ergebnis und die Lernerfahrung. Löschen erfordert Bestätigung und entfernt auch die Beobachtung aus der Kalibrierung.

Ab zehn abgeschlossenen Prüfungen gruppiert `DecisionCalibration` die Prognosen nach 0–9, 10–19 bis 90–100 Prozent. Die Schwelle gilt für die gesamte Stichprobe. Pro belegtem Bereich werden Treffer, Fallzahl, mittlere Prognose und beobachteter Anteil angezeigt. Kleine Fallzahlen begrenzen die Aussagekraft.

## Schutz und Verknüpfungen

- `DecisionLock` verwendet dieselbe Geräteprüfung wie Notizen und Finanzen mit einer eigenen Sitzung. Ein- und Ausschalten des Schutzes erfordern jeweils eine Prüfung. Bei fehlendem Gerätecode bleibt ein bereits geschützter Bereich gesperrt. Die Sperre verhindert den Zugriff über die Oberfläche und den Store. Sie bietet keine zusätzliche Verschlüsselung des SwiftData-Inhalts.
- Eine inaktive Szene entfernt die Ansicht samt Eingaben aus dem sichtbaren und zugänglichen Bereich. Hintergrund, Gerätesperre, Verlassen der Seite und „Jetzt sperren“ schließen die Sitzung. Eine verspätete Antwort öffnet sie nicht wieder. Ungespeicherte Entwürfe bleiben bei einer Unterbrechung im Speicher der Seite und gehen beim Beenden des Prozesses verloren.
- `DecisionLinks` speichert ausschließlich Referenzen auf das lokale Projekt, eine freigegebene Erinnerungsliste oder ein ausgewähltes, bereits geladenes GitHub-Projekt, eine lokale Aufgabe und eine gespeicherte Finanzrechnung. Im ersten Umfang sind Aufgaben auf lokale UUIDs begrenzt. Es erfolgt kein eigener Netzwerkabruf. Bei fehlender Quelle bleibt die Referenz erhalten. Finanzrechnungen erscheinen nur bei aktivem und freigegebenem Finanzbereich mit Rechenart und Erstellungszeit. Namen, Eingaben und Beträge werden weder übernommen noch angezeigt.
- Die Kachel enthält keine Vorschau. Geschützte Karten lösen kein Datenabzeichen in der Modulverwaltung aus. Es gibt keine Weitergabe an Suche, Telemetrie, Widgets oder andere Auswertungen.

## Speicherung und Anschlussstellen

Ausgangsstand ist `accbfbbe`. Im bisherigen lokalen Schema fehlen die Entscheidungstabelle und beide Schalter. Die automatische additive Migration von `TagwerkSchemaV1` ergänzt `DecisionRecord` sowie `AppSettings.decisionsModuleEnabled` und `AppSettings.decisionLockEnabled` mit dem Standardwert `false`. Bestehende Tabellen bleiben erhalten. Die Sitzungsfreigabe existiert nur im Speicher.

- `DecisionRecord` enthält UUID, Formatversion 1, JSON der `DecisionCard` und den abgeleiteten optionalen Schlüssel `pendingDayKey` im Format YYYY-MM-DD. `card()` prüft Version, Identität, Daten und Konsistenz des Schlüssels. Ein Lesefehler führt zu einem Fehlerzustand der Chronik. Keine automatische Löschung oder Überschreibung.
- `DecisionStore.cards()` liefert freigegebene Werte. `create`, `complete` und `delete` speichern in eigenen kurzen Kontexten. Abschluss und Löschung prüfen den ursprünglichen Stand. `onChange` meldet erfolgreiche lokale Schreibvorgänge ohne Nutzdaten.
- Für Sicherung und privaten Abgleich kann der nächste Schnitt die versionierten Karten nach ausdrücklicher Freigabe lesen. `DecisionRecord.validatedRecords(for:)` validiert eingehende Karten und doppelte UUIDs vor dem Einfügen. `replace(with:)` aktualisiert eine zuvor zugeordnete Zeile einschließlich des abgeleiteten Schlüssels. Einbindung, Verschlüsselung, Löschmarkierungen und Konfliktentscheidung stehen aus. Die lokale Sperre und Freigabe dürfen nicht übertragen werden. Der bestehende Test `BackupTests.everyModelOfTheSchema_isInTheBackupOrExcludedWithAReason` wird bis zur Einordnung von `DecisionRecord` im Folgeschnitt eine fehlende Abdeckung melden.
- Für den Scheduler liefert `pendingReviews()` aufsteigend sortierte UUIDs und Kalendertage ohne Kartentexte, auch bei geschlossener Sitzung. Bei deaktiviertem Modul ist die Liste leer. Im Folgeschnitt nach erfolgreichem Schreiben, Umschalten, Wiederherstellung und Abgleich neu planen. Das gemeinsame Budget und Ruhezeiten berücksichtigen, nur neutrale Texte verwenden und beim Öffnen Modul und Sperre erneut prüfen. Benachrichtigungen und Wochenrückblick sind hier unverändert.

## Prüfstand

Isoliert unter Linux mit Swift 6.1.3 ausgeführt wurden drei Tests in `DecisionCalibrationTests` und drei in `DecisionCardTests`. Alle sechs bestanden. Die Prüfung umfasst die Schwelle, alle ganzzahligen Prozentwerte, leere Bereiche, ungültige Karten, Schaltjahr, Fälligkeit, JSON-Rundlauf und abgeschlossene Prüfungen. Die statischen Prüfungen der String-Kataloge und des Testinventars bestanden. Die Farbprüfung meldet bereits im Ausgangsstand die Fußzeile in `BackupSettingsView.swift` bei Zeile 412.

Die zentrale iOS-Prüfung steht aus. Dazu gehören die folgenden Fälle.

1. `ModelStoreLocationTests`, `ModuleControllerTests` und `DecisionStoreTests` für Migration, erneutes Öffnen, Datenfehler, Konflikte, Modulwechsel, verspätete Authentifizierung und Metadaten.
2. `DecisionReviewUITests` über den echten Einstieg für Aktivierung, Anlegen, fällige Prüfung, Chronik, Löschen, Hintergrund, abgelehnte Freigabe, Finanzverknüpfung und englische Darstellung bei AX5. Das Inventar enthält eine vorläufige Laufzeitschätzung.
3. Am Gerät mit Deutsch und Englisch die VoiceOver-Reihenfolge, Auswahlzustände, Wahrscheinlichkeitsansage, den Kalender, lange Inhalte bei AX5 sowie App-Umschalter und reale Geräteprüfung kontrollieren. Die Xcode-Textextraktion und ein unabhängiger Review stehen aus.
4. Im nächsten Schnitt Altarchive ohne Karten, verschlüsselten Rundlauf, abgebrochenen Import, fehlende Referenzen, parallele Prüfungen auf zwei Geräten, Löschung und Erinnerungslimits einschließlich Zeitumstellung prüfen.
