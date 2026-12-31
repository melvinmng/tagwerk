# NEU-06 · Entscheidungsprotokoll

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

## Verschlüsselte Sicherung und privater Abgleich

Der Anschluss ab `e1ef7185` benötigt keine weitere Änderung am lokalen Schema. Die verschlüsselte Sicherung und der private iCloud-Abgleich dürfen gespeicherte Karten auch bei ausgeschaltetem Modul oder geschlossener Sitzung verarbeiten. Dieser interne Zugriff öffnet keine Sitzung. Die Oberfläche bleibt an `DecisionLock` gebunden.

- `DecisionStorage` prüft die gespeicherten Zeilen einschließlich UUID, Version und Fälligkeit. `DecisionBackup` enthält die validierte Karte in Formatversion 1. Der Import erzeugt den Fälligkeitsschlüssel neu. Doppelte UUIDs, beschädigte Daten oder unbekannte Versionen stoppen die Übernahme.
- Lokale Aufgaben, Finanzrechnungen und GitHub-Projekte behalten ihre portablen Referenzen, auch wenn die Quelle fehlt. Die gerätegebundene ID einer Erinnerungsliste entfällt bei der Übertragung einer Karte. Bei einer Prüfung derselben Prognose bleibt die vorhandene lokale Verknüpfung erhalten. Sperrschalter und Sitzungsfreigabe werden nie übertragen.
- Eine Sicherung mit Passwort enthält die Gruppe `entities.decisions` mit Karten, Prüfungen und `decisionsModuleEnabled`. Das gilt auch für verschlüsselte Sicherheitskopien. Klartextdateien lassen die gesamte Gruppe aus. Enthalten sie trotzdem eine solche Gruppe, lehnt Tagwerk den Import ab. Bei fehlender Gruppe bleibt der lokale Stand erhalten. Eine ausdrücklich leere Liste entfernt die Karten.
- Schlägt die Wiederherstellung nach dem Speichern der Karten fehl, stellt eine separate Rücknahme im Speicher die vorherigen Karten samt lokalen Verknüpfungen, Modulwahl und Sperre wieder her. Sie funktioniert auch bei einer Klartext-Sicherheitskopie. Nach erfolgreicher Wiederherstellung bietet eine solche Datei keine nachträgliche Rücknahme der Entscheidungen.
- Der gemeinsame private iCloud-Stand verwendet für jede Karte einen Schlüssel `DecisionRecord/<UUID>`. Sobald Karten vorliegen, schreibt die App Version 5. Zwischenstände mit Karten in Version 3 oder 4 bleiben lesbar. Version 4 benötigt die Kennung für Fokusprofile. Mit Version 5 können ältere Leser keine ihnen unbekannten Karten als lokal gelöscht behandeln. Ohne Karten bestimmen die übrigen Tabellen und die Kennung für Fokusprofile die Version. Alte Stände ohne Moduleinstellung übernehmen die lokale Wahl. Fehlen neben dem Schalter auch zuvor abgeglichene Karten, hält der Abgleich an. Löschungen werden anhand des letzten erfolgreichen Abgleichs erkannt.
- Getrennte Karten lassen sich unabhängig ändern. Gleichzeitige abweichende Prüfungen oder eine Löschung gegen eine Änderung erfordern eine Auswahl. Die Konfliktliste nennt nur den Bereich und den Änderungsstatus. Eine Auswahl gilt ausschließlich für die geprüften Fassungen. Die Sicherungsansicht zeigt weder Inhalte noch Kartenzahlen.
- Eingehende neue oder geänderte Karten erfordern einen Gerätecode und aktivieren den lokalen Schutz. Das gilt auch bei ungeschützter Quelle. Eine bestehende Sperre bleibt bei Löschungen erhalten. Nach einer Übernahme verfallen die Sitzung und ausstehende Geräteprüfungen. Vor der erneuten Anzeige einer ausgewählten Karte prüft die Seite den Stand nach der Freigabe.

## Prüfstand

Unter Linux mit Swift 6.1.3 bestanden zwölf isolierte Tests aus `DecisionCalibrationTests`, `DecisionCardTests` und `DecisionTransferTests`. Sie prüfen unter anderem portable Referenzen, Versionsgrenzen, ältere Abgleichstände, unabhängige Änderungen und konkurrierende Prüfungen oder Löschungen. Der isolierte Lauf verwendete OpenSSL für SHA-256, deutsche Quelltexte für die Lokalisierung und die Modellnamen der Lernkarten. Er prüft keine Apple-Frameworks.

Isoliert unter Linux mit Swift 6.1.3 ausgeführt wurden drei Tests in `DecisionCalibrationTests`, fünf in `DecisionCardTests` und zwei in `DecisionReviewScheduleTests`. Alle zehn bestanden. Die Prüfung umfasst die Schwelle, alle ganzzahligen Prozentwerte, leere Bereiche, ungültige Karten, Schaltjahr, Fälligkeit, JSON-Rundlauf, Aufgabenreferenzen, Wochenzuordnung, Sommer- und Winterzeit sowie die Tagesgrenze bei verschobenen Hinweisen. Die statischen Prüfungen der String-Kataloge und des Testinventars bestanden. Die Farbprüfung meldet bereits im Ausgangsstand die Fußzeile in `BackupSettingsView.swift` bei Zeile 412.

Für die iOS-Prüfung stehen folgende Fälle aus.

1. `ModelStoreLocationTests`, `ModuleControllerTests` und `DecisionStoreTests` für Migration, erneutes Öffnen, Datenfehler, Konflikte, Modulwechsel, verspätete Authentifizierung und Metadaten.
2. `NotificationPlanDecisionTests`, `DecisionNotificationTests` und `DecisionLinkChoicesTests` für das gemeinsame Limit, die Texte in beiden Sprachen, Fokus, Ruhezeit, Neuberechnung, fehlerhafte Quellen, entzogene Freigaben und die lokale Jira-Testsitzung.
3. `DecisionReviewUITests` über den echten Einstieg für Aktivierung, Anlegen, fällige Prüfung, Chronik, Löschen, Hintergrund, abgelehnte Freigabe, Finanz- und Aufgabenverknüpfung, Tagesstart, Wochenrückblick, Erinnerungsschalter und synthetischen Mitteilungstipp über den Delegate. Die Tests prüfen auch deutsche und englische Ansichten bei AX5. `BackupTests`, `DecisionBackupTests`, `CloudSyncTests` und `DecisionCloudTests` für verschlüsselte Dateien, Rücknahme, fehlenden Gerätecode, zwei synthetische Geräte, Konflikte und die Aktualisierung nach lokalen Schreibvorgängen.
