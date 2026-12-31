# NEU-06 · Lokales Entscheidungsprotokoll

## Einstieg und Verhalten

Unter „Plugins“ → „Module verwalten“ → „Reflexion und Glaube“ lässt sich „Entscheidungen“ einschalten. Die Auswahl ist auch bei der Ersteinrichtung verfügbar. Auf neuen und bestehenden Installationen ist das Modul zunächst aus. Ausschalten schließt die Sitzung und entfernt den Einstieg. Gespeicherte Karten bleiben erhalten.

Die Karte enthält eine Frage, mindestens zwei unterschiedliche Optionen, eine gewählte Option, Annahmen, eine überprüfbare Prognose und deren Wahrscheinlichkeit. Die Eingabe beginnt bei 50 Prozent und lässt sich in Fünferschritten von 0 bis 100 ändern. Das Prüfdatum ist ein lokaler Kalendertag, voreingestellt auf heute plus 30 Tage. „Heute prüfen“ setzt es auf heute. Eine Prüfung ist auch vor dem Termin möglich.

Die Chronik zeigt alle Karten nach Erstellungszeit absteigend. Die Wiedervorlagen zeigen zusätzlich alle offenen Karten bis einschließlich heute, älteste Fälligkeit zuerst. Die ursprüngliche Prognose bleibt unverändert. Eine einmalige Prüfung erfasst ausdrücklich Ja oder Nein, das tatsächliche Ergebnis und die Lernerfahrung. Löschen erfordert Bestätigung und entfernt auch die Beobachtung aus der Kalibrierung.

Ab zehn abgeschlossenen Prüfungen gruppiert `DecisionCalibration` die Prognosen nach 0–9, 10–19 bis 90–100 Prozent. Die Schwelle gilt für die gesamte Stichprobe. Pro belegtem Bereich werden Treffer, Fallzahl, mittlere Prognose und beobachteter Anteil angezeigt. Kleine Fallzahlen begrenzen die Aussagekraft.

## Schutz und Verknüpfungen

- `DecisionLock` verwendet dieselbe Geräteprüfung wie Notizen und Finanzen mit einer eigenen Sitzung. Ein- und Ausschalten des Schutzes erfordern jeweils eine Prüfung. Bei fehlendem Gerätecode bleibt ein bereits geschützter Bereich gesperrt. Die Sperre verhindert den Zugriff über die Oberfläche und den Store. Sie bietet keine zusätzliche Verschlüsselung des SwiftData-Inhalts.
- Eine inaktive Szene entfernt die Ansicht samt Eingaben aus dem sichtbaren und zugänglichen Bereich. Hintergrund, Gerätesperre, Verlassen der Seite und „Jetzt sperren“ schließen die Sitzung. Eine verspätete Antwort öffnet sie nicht wieder. Ungespeicherte Entwürfe bleiben bei einer Unterbrechung im Speicher der Seite und gehen beim Beenden des Prozesses verloren.
- `DecisionLinks` speichert Referenzen ohne Titel. Als Projekt sind das lokale Projekt, eine freigegebene Erinnerungsliste und ein ausgewähltes, geladenes GitHub-Projekt möglich. Finanzrechnungen erscheinen nur bei aktivem und freigegebenem Finanzbereich mit Rechenart und Erstellungszeit. Namen, Eingaben und Beträge werden weder übernommen noch angezeigt.
- Aufgaben lassen sich lokal und aus bereits geladenen Quellen wählen. Für Erinnerungen gelten Vollzugriff, Listenauswahl und Ausschluss der Einkaufsliste. GitHub und Jira benötigen das Remote-Modul. GitHub prüft die offene Platzierung im ausgewählten Projekt oder eine bestätigte persönliche Zuordnung. Jira prüft Sitzung und Listenzugehörigkeit. Externe Aufgaben erscheinen nur bei erfolgreichem aktuellem Laden. Eine fehlende oder entzogene Freigabe lässt die Referenz bestehen und ersetzt den Titel durch „Nicht verfügbar“. Das Öffnen einer Karte startet keinen Netzwerkabruf.
- Die Kachel enthält keine Vorschau. Geschützte Karten lösen kein Datenabzeichen in der Modulverwaltung aus. Es gibt keine Weitergabe an Suche, Telemetrie, Widgets oder andere Auswertungen.

## Tagesstart, Wochenrückblick und Mitteilungen

Im heutigen Tagesstart stehen alle offenen Karten mit Prüfdatum bis einschließlich heute. Der Wochenrückblick zeigt offene Karten der gewählten Woche und Prüfungen nach ihrem tatsächlichen Abschlussdatum. In der laufenden Woche erscheinen zusätzlich überfällige Karten. Antippen führt zur Karte. Eine Prüfung oder Löschung aktualisiert die Ausgangsansicht.

`DecisionStore.preview(for:calendar:)` gibt nur Frage, Kennung, Prüftag und Prüfstatus für die jeweilige Ansicht frei. Bei aktivem Geräteschutz erhalten beide Ansichten immer denselben neutralen Einstieg, auch ohne Karten und während einer entsperrten Sitzung. Weder Titel noch Anzahl oder Termin gelangen dort in die Ansicht oder die VoiceOver-Ausgabe. Bei deaktiviertem Modul entfällt der Einstieg.

„An Wiedervorlagen erinnern“ in der Chronik ist eine gesonderte lokale Zustimmung. Die iOS-Freigabe erfolgt bei Bedarf über eine eigene Aktion. Das Abschalten des Moduls setzt den Schalter zurück. Der Tagesstart und der Wochenrückblick setzen ihre eigenen bisherigen Freigaben voraus.

- `pendingReviews()` liest auch bei geschlossener Sitzung nur die Metadaten offener Karten. Der Scheduler erhält die Kalendertage ohne UUIDs. Er fasst Karten desselben Tages zu einem Hinweis um 9 Uhr Ortszeit zusammen. Ruhezeiten und Fokus dürfen ihn nur innerhalb dieses Tages verschieben. Später erfasste Karten bleiben in den fälligen Wiedervorlagen.
- `NotificationPlan` ordnet die Hinweise mit Aufgaben und Terminen nach Auslieferungszeit. Gemeinsam stehen 44 Plätze im rollierenden Plan zur Verfügung. Ein vorübergehender Lesefehler erhält vorhandene Hinweise samt Budgetverbrauch. Abschalten, Abschluss und Löschen lösen eine Neuberechnung aus. Bei entzogener iOS-Freigabe entfernt der Scheduler anstehende Prüfungshinweise.
- Die Mitteilung lautet „Tagwerk“ und „Eine Wiedervorlage ist fällig.“ Die Anforderungskennung besteht aus `tagwerk.review.` und dem Kalendertag. Die Nutzdaten enthalten nur das Routenziel `review=1`. Ein Tippen öffnet die geschützte Modulseite oder führt bei deaktiviertem Modul zur Modulverwaltung. Es ändert keine Freigabe.

## Speicherung und Anschlussstellen

Ausgangsstand ist `accbfbbe`. Die automatische additive Migration von `TagwerkSchemaV1` ergänzt `DecisionRecord` sowie `AppSettings.decisionsModuleEnabled` und `AppSettings.decisionLockEnabled`. Gegenüber `a9908741` kommt `AppSettings.decisionReviewNotifications` hinzu. Alle drei Schalter sind standardmäßig aus. Die Sitzungsfreigabe existiert nur im Speicher. Kartenformat 1 behält `localTaskID` als UUID. Das zusätzliche optionale `sourceTaskID` enthält Quelle und Kennung einer externen Aufgabe. Beide Referenzen zugleich sind ungültig.

- `DecisionRecord` enthält UUID, Formatversion 1, JSON der `DecisionCard` und den abgeleiteten optionalen Schlüssel `pendingDayKey` im Format YYYY-MM-DD. `card()` prüft Version, Identität, Daten und Konsistenz des Schlüssels. Ein Lesefehler führt zu einem Fehlerzustand der Chronik. Keine automatische Löschung oder Überschreibung.
- `DecisionStore.cards()` liefert freigegebene Werte. `create`, `complete` und `delete` speichern in eigenen kurzen Kontexten. Abschluss und Löschung prüfen den ursprünglichen Stand. `onChange` meldet erfolgreiche lokale Schreibvorgänge ohne Nutzdaten.
- Für Sicherung und privaten Abgleich kann der nächste Schnitt die versionierten Karten nach ausdrücklicher Freigabe lesen. `DecisionRecord.validatedRecords(for:)` validiert eingehende Karten und doppelte UUIDs vor dem Einfügen. `replace(with:)` aktualisiert eine zuvor zugeordnete Zeile einschließlich des abgeleiteten Schlüssels. Einbindung, Verschlüsselung, Löschmarkierungen und Konfliktentscheidung stehen aus. Die lokale Sperre und Freigabe dürfen nicht übertragen werden. Der bestehende Test `BackupTests.everyModelOfTheSchema_isInTheBackupOrExcludedWithAReason` wird bis zur Einordnung von `DecisionRecord` im Folgeschnitt eine fehlende Abdeckung melden.
- Nach einem erfolgreich gespeicherten Import oder Abgleich einmal `DecisionStore.didCommit()` aufrufen. Die beobachtete Revision aktualisiert Chronik, Vorschauen und bei aktivierter Erinnerung den Plan. Die Benachrichtigungsfreigabe bleibt gerätelokal.

## Prüfstand

Isoliert unter Linux mit Swift 6.1.3 ausgeführt wurden drei Tests in `DecisionCalibrationTests`, fünf in `DecisionCardTests` und zwei in `DecisionReviewScheduleTests`. Alle zehn bestanden. Die Prüfung umfasst die Schwelle, alle ganzzahligen Prozentwerte, leere Bereiche, ungültige Karten, Schaltjahr, Fälligkeit, JSON-Rundlauf, Aufgabenreferenzen, Wochenzuordnung, Sommer- und Winterzeit sowie die Tagesgrenze bei verschobenen Hinweisen. Die statischen Prüfungen der String-Kataloge und des Testinventars bestanden. Die Farbprüfung meldet bereits im Ausgangsstand die Fußzeile in `BackupSettingsView.swift` bei Zeile 412.

Die zentrale iOS-Prüfung steht aus. Dazu gehören die folgenden Fälle.

1. `ModelStoreLocationTests`, `ModuleControllerTests` und `DecisionStoreTests` für Migration, erneutes Öffnen, Datenfehler, Konflikte, Modulwechsel, verspätete Authentifizierung und Metadaten.
2. `NotificationPlanDecisionTests`, `DecisionNotificationTests` und `DecisionLinkChoicesTests` für das gemeinsame Limit, die Texte in beiden Sprachen, Fokus, Ruhezeit, Neuberechnung, fehlerhafte Quellen, entzogene Freigaben und die lokale Jira-Testsitzung.
3. `DecisionReviewUITests` über den echten Einstieg für Aktivierung, Anlegen, fällige Prüfung, Chronik, Löschen, Hintergrund, abgelehnte Freigabe, Finanz- und Aufgabenverknüpfung, Tagesstart, Wochenrückblick, Erinnerungsschalter und synthetischen Mitteilungstipp über den Delegate. Die Tests prüfen auch deutsche und englische Ansichten bei AX5. Das Inventar enthält eine vorläufige Laufzeitschätzung.
4. Am Gerät mit Deutsch und Englisch die VoiceOver-Reihenfolge, Auswahlzustände, Wahrscheinlichkeitsansage, den Kalender, lange Inhalte bei AX5 sowie App-Umschalter und reale Geräteprüfung kontrollieren. Die tatsächliche Zustellung, Kaltstart und Entzug der iOS-Freigabe bleiben Geräteprüfungen. Die Xcode-Textextraktion und ein unabhängiger Review stehen aus.
5. Im nächsten Schnitt Altarchive ohne Karten, verschlüsselten Rundlauf, abgebrochenen Import, fehlende Referenzen, parallele Prüfungen auf zwei Geräten, Löschung und Neuplanung nach dem Import prüfen.
