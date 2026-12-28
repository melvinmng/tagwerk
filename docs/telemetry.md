# Tagwerk verbessern

Stand 27. Dezember 2026. Die Funktion ist für die Abnahme mit synthetischen Daten eingerichtet. Im regulären Projekt gibt es kein Versandziel. Die beiden Schalter sind ausgeschaltet und gesperrt. Weder die Veröffentlichung der App noch die Erhebung bei Testpersonen ist damit freigegeben.

[Einrichtung und Betrieb](../services/telemetry/README.md) · [Swift-Paket](../app/Packages/TagwerkTelemetry/) · [Datenvertrag](../services/telemetry/telemetry/contract.py) · [Entwurf DE](drafts/telemetry-privacy/de.html) · [Draft EN](drafts/telemetry-privacy/index.html)

Die beiden Entwürfe sind im öffentlichen Quellcode einsehbar. Sie liegen außerhalb von `website/` und gehören damit nicht zur veröffentlichten Datenschutzerklärung. Die App verlinkt weiterhin die geltenden Seiten. Eine Veröffentlichung erfordert eine gesonderte Freigabe und eine eigene Änderung an der Website.

## Entscheidungen in der App

Im ersten Einrichtungsschritt öffnet „Tagwerk verbessern (freiwillig)“ dieselbe Datenschutzseite wie in den Einstellungen. Über die Zurück-Taste gelangt man wieder zum unveränderten Einrichtungsschritt. Überspringen und Abschließen verändern keine Auswahl. **Einstellungen › Datenschutz › Tagwerk verbessern** bietet beide Schalter, die Datenschutzerklärung, den jeweiligen Wartestand und die letzte vom Dienst bestätigte Sendung als vollständiges JSON. Die Suche findet die Seite unter anderem über „Telemetrie“, „Widerruf“ und „Fehlerdiagnose“. Die Bestätigung liegt nur im Arbeitsspeicher, höchstens 15 Minuten und längstens bis zum Hintergrundwechsel oder Widerruf.

| Freigabe | Zweck | Was sie allein auslöst |
| --- | --- | --- |
| Nutzungsstatistik | Häufigkeiten, Ergebnisse, beobachtete Abbrüche und Dauer erfolgreicher Vorgänge | Ein abgeschlossenes Ergebnis pro gemessener Aktion. Bei Fehlern nur das allgemeine Ergebnis „fehlgeschlagen“. |
| Technische Fehlerdiagnose | Probleme ohne Absturz eingrenzen | Eine feste technische Fehlergruppe mit Dauerklasse. Keine erfolgreichen Nutzungsereignisse. |

Ein fehlender, unlesbarer oder ungültiger Einwilligungsnachweis gilt als Ablehnung. Vor der Freigabe wird für diesen Zweck weder eine Sitzung eröffnet noch ein Vorgang nachträglich aufgenommen. Der Widerruf entwertet bereits begonnene Messungen, bricht den jeweiligen Versand ab, leert Speicher, Vorschau und Datei und sperrt das erneute Laden auch bei vorübergehend geschütztem Dateisystem. Eine verspätete Antwort kann keine Daten zurückschreiben. Die andere Freigabe und ihre Warteschlange bleiben erhalten. Bereits beim Dienst eingegangene Daten kann ein Abbruch der Verbindung nicht zurückholen.

Die Entscheidung liegt je Zweck im lokalen, versionierten Speicher der App. Es gibt keinen Einwilligungsserver mit dauerhaftem Nutzerkonto. Bei einer Änderung von Verantwortlichem, Empfänger, Zweck, Feldern oder Einwilligungstext ist vor dem ersten Versand die alte Freigabe zu verwerfen und die neue Fassung erneut anzubieten. Vor einem Pilotbetrieb ist festzulegen, wie die Einwilligung ohne neues dauerhaftes Kennzeichen nachgewiesen wird.

## Welche Vorgänge zählen

Nur typisierte Aufrufe des [Swift-Vertrags](../app/Packages/TagwerkTelemetry/Sources/TagwerkTelemetry/Contract.swift) sind möglich. Es gibt keine Schnittstelle für Wörterbücher, Fehlertexte oder Kontext aus der App. Die [Aufrufstellen](../app/TagwerkTests/TelemetryBoundaryTests.swift) sind auf eine geprüfte Dateiliste begrenzt. Ein fachlicher Vorgang kann bei beiden Freigaben zwei getrennte Meldungen auslösen. Zwischen diesen besteht kein gemeinsamer Schlüssel.

| Vorgang | Zählweise | Bewusste Grenzen |
| --- | --- | --- |
| Regelbasierte Tagesplanung | Vorschlag, leeres Ergebnis oder Abbruch je manuell angestoßenem Lauf | Ein beibehaltener Block allein ist kein neuer Vorschlag. |
| Unterstützte Tagesplanung | Neuer Vorschlag, leer, abgebrochen oder fehlgeschlagen | Nur ganzer Tag aus der Planungsoberfläche. Keine Gesprächswerkzeuge, einzelnen Aufgaben, Eingaben, Antworten oder Modellnamen. Ein interner Korrekturversuch ist Teil desselben Laufs. |
| Vorschläge | Übernahme, ausdrückliches Verwerfen oder technisches Scheitern je Bedienaktion, auch für mehrere Vorschläge zusammen | Teilweise Übernahme zählt als eine Übernahme. Ein zusätzlicher Schreibfehler gehört nur zur technischen Diagnose. Ein veralteter Vorschlag oder eine noch ausstehende Bestätigung der Arbeitszeit zählt weder als Schreibfehler noch als Verwerfung. Auch späteres Rückgängigmachen und Liegenlassen sind keine Verwerfungen. |
| Aufgaben | Abbrechen vor dem Speichern oder Ergebnis je Speicherversuch im Aufgaben-Tab | Keine Ableitungen aus E-Mail, Teilen, Notizen oder anderen Einstiegen. Ein Fehler im nachfolgenden Erinnerungsschritt ist eine eigene Diagnose. |
| Kalender | Ergebnis des Tagwerk-Editors oder Rückmeldung des Systemeditors, einschließlich beobachteter Abbrüche | Nur der eigene Speichervorgang hat eine Laufzeit. Zeit zum Ausfüllen des Systemeditors ist keine Speicherzeit. Das [Löschen im Systemeditor](https://developer.apple.com/documentation/eventkitui/ekeventeditviewaction) zählt weder als Speichern noch als Abbruch. Keine Kalender-IDs, Titel, Proben oder Termine. |
| Synchronisierung | Manuelles Aktualisieren der Aufgabenliste bei vorhandener Remotequelle, jeweils ein Ergebnis für alle Quellen zusammen | Keine Hintergrundabrufe. Bei mehreren Ergebnissen haben Abbruch, fehlender Zugang und Offlinezustand in dieser Reihenfolge Vorrang. Keine Konten, Anbieter oder Netzkennungen. |

Die technische Liste umfasst ausschließlich Planungsdienst nicht verfügbar, Planungsantwort nicht verwertbar, Schreibfehler bei Vorschlag, Aufgabe, Erinnerung oder Kalender sowie Synchronisierung offline, ohne Zugang oder mit Dienstfehler. Diagnosedauern verlassen den Rohdatenbereich der Datenbank nicht. Die generelle Nutzungsfreigabe erlaubt keine Aufschlüsselung nach technischer Fehlerursache.

### Bestehende Diagnosen

* [Planungsdiagnose](../app/Tagwerk/AI/PlanningDiagnostics.swift) hat bisher bis zu 50 Laufprotokolle mit Zeitpunkt, Modell, Zählern und Dauer in den lokalen Einstellungen gesammelt. Neue Prüfungen erfordern eine ausdrückliche Anforderung für einen einzelnen Lauf unter Einstellungen › KI › Diagnose. Das Ergebnis bleibt bis zum Hintergrundwechsel im Speicher. Alte Einträge bleiben lesbar und können mit „Leeren“ gelöscht werden. Keiner dieser Einträge wird übernommen.
* [Kalenderdiagnose](../app/Tagwerk/Settings/CalendarDiagnosticsView.swift) kann Kalenderbezeichnungen und in der Entwicklung auch Beispiele von Ereigniskennungen anzeigen. Diese Ansicht ist keine Ereignisquelle.
* [Sprachdiagnose](../app/Tagwerk/AI/VoiceDiagnostics.swift) prüft auf Anforderung Dienste und kann Antworten oder Audio verarbeiten. Ihre eigenen Verbindungen bleiben getrennt. Die Telemetrie übernimmt daraus keinerlei Daten.
* Abstürze werden mit Apples vorhandenen Berichten, passenden Symbolen und Xcode Organizer untersucht. TestFlight stellt Absturzberichte unabhängig von den Tagwerk-Schaltern bereit. Kein zweiter Crashdienst, keine Übernahme von Stacktraces, Screenshots oder Systemlogs und kein Abgleich mit Sitzungen. Siehe [Apple zu Absturzberichten](https://developer.apple.com/documentation/xcode/diagnosing-issues-using-crash-reports-and-device-logs).

Die Aufnahme aus Gesundheit, Religionsausübung, Finanzen, privaten Notizen, Sprachfunktionen, Widgets, Watch und Teilen-Erweiterung ist ausgeschlossen. Auch bei zulässigen Aktionen gelangen keine Freitexte, Titel, URLs, Kontakte, Zugangsdaten, KI-Inhalte, Bilder oder Töne in das Schema. Die allgemeine Aktion „Aufgabe gespeichert“ gibt keinen Aufgabentyp und keinen Inhalt preis. Der Inhalt wird dafür weder ausgelesen noch zur Klassifikation verwendet.

## Sitzungen, Versand und Löschung

1. Erst das erste zulässige Ergebnis erzeugt eine zufällige UUIDv4 pro Freigabe. Die aktive Kennung existiert nur im Arbeitsspeicher. Alte Kennungen in noch ausstehenden Sendungen werden beim Neustart nicht als aktive Sitzung verwendet.
2. Hintergrund, Neustart und eine geänderte Einwilligung trennen die Sitzungen. Ohne passendes Ereignis beginnt nach 15 Minuten eine neue Sitzung. Weitere Grenzen sind eine Stunde und 120 Ereignisse. Eine reine Systemunterbrechung ohne Hintergrundwechsel beendet die Sitzung nicht.
3. Das Protokoll enthält Schemaversion 1, Zweck, freigegebene App-Version und Buildnummer, zufällige Sitzung, laufende Nummer 1 bis 120, Abstand zum ersten Ereignis in 15-Sekunden-Schritten von 0 bis 239, Ereignisart und gegebenenfalls eine Dauerklasse. Verwendet werden unter 250 ms, 250 ms bis unter 1 s, 1 bis unter 3 s, 3 bis unter 10 s und ab 10 s. [Beispielpaket](../app/Packages/TagwerkTelemetry/Tests/TagwerkTelemetryTests/Fixtures/usage.json)
4. Keine absoluten Ereigniszeiten, Installation, Konto- oder Gerätekennung. Es gibt keine Verknüpfung über Sitzungen hinweg. Je Zweck liegen höchstens 120 Ereignisse vor. Die ältesten Pakete entfallen zuerst. Je Paket gibt es nur eine Sitzung, einen Zweck und höchstens 20 Ereignisse. Der Versand läuft im Vordergrund im Abstand von 30 Sekunden, ohne eine Kernfunktion vom Ergebnis abhängig zu machen.
5. Die App sendet ausschließlich über HTTPS, ohne Cookies, dauerhaften URL-Cache oder Weiterleitungen. Sie verwendet einen konstanten User-Agent und keine individuelle Sprachauswahl. Die Signatur betrifft nur die Zulassung am Testdienst. Der Schlüssel ist kein Ereignisfeld. Ein Geräte- oder Teilnehmergeheimnis wird nicht vergeben.
6. Erst HTTP 204 bestätigt das Paket. Bei Verbindungsfehlern, 408, 425, 429 oder 5xx gibt es höchstens sieben weitere Versuche nach 1, 5, 15, 60, 240, 720 und 1.440 Minuten. Andere Antworten verwerfen das betroffene Paket. Die eindeutige Kombination aus Sitzung und Sequenz verhindert Doppelzählung nach einem verlorenen Antwortpaket.
7. Unter Application Support/Telemetry liegen getrennte, atomar geschriebene Dateien mit vollständigem iOS-Dateischutz und Ausschluss aus Gerätesicherungen. Auch die [Tagwerk-Sicherung](../app/Tagwerk/Backup/BackupDTOs.swift) enthält diese Daten nicht. Der UTC-Tag und die nächste Versuchsminute dienen nur der lokalen Steuerung. Ab dem siebten UTC-Tageswechsel ist das Paket unzulässig. Vor dem Senden, beim Start und bei Rückkehr in den Vordergrund wird aussortiert. iOS kann eine ausgesetzte oder beendete App nicht zu einem bestimmten Löschzeitpunkt ausführen. In diesem Fall erfolgt das physische Aufräumen beim nächsten Zugriff. Wer eine garantierte physische Löschung im ausgeschalteten Zustand verlangt, muss die dauerhafte Warteschlange vor einem Pilotbetrieb deaktivieren.
8. Der Dienst speichert den UTC-Eingangstag. Eine stündliche Bereinigung entfernt Einzelereignisse samt Kennung ab Tag 21 und Tageswerte ab Tag 89. Für abgeschlossene Monate bleiben die letzten 22 Monate verfügbar. Damit bestehen Reserven zu den Obergrenzen von 30 Tagen, 90 Tagen und 24 Monaten. Betriebsunterbrechungen, Wiederherstellung und Sicherungsverbote sind im [Betriebshandbuch](../services/telemetry/README.md) beschrieben.

## Wie die Zahlen zu lesen sind

Einheit ist die **beobachtete Aktion**. Es gibt weder Nutzerzahlen noch Personenprofile, Wiederkehrquoten oder einen individuellen Verlauf. Ein Mensch kann mehrere Sitzungen und beliebig viele Aktionen haben. Die Zahlen beschreiben den teilnehmenden, nach Mindestmengen gefilterten Ausschnitt. Abgewählte Kategorien, unterbrochene Zustellung, verzögerter Offlineversand und unterschiedlich verbreitete Builds können das Bild verzerren.

| Anzeige | Zähler | Nenner und Mindestmenge |
| --- | --- | --- |
| Planungserfolg | Tagesläufe mit mindestens einem neuen Vorschlag | Alle beobachteten regelbasierten und unterstützten Tagesläufe einschließlich leerer Ergebnisse, Fehler und Abbrüche, mindestens 30 |
| Übernahmequote | Ganz oder teilweise erfolgreiche Übernahmeaktionen | Erfolgreiche Übernahmen plus ausdrückliche Verwerfungen, mindestens 30. Keine Zahl der erzeugten Vorschläge und keine Zuordnung zu einem früheren Lauf. |
| Abbruchquote | Beobachtete Abbrüche bei Planung, Aufgabenerfassung, Kalender und Synchronisierung | Alle Ergebnisse dieser Vorgänge, mindestens 30. Vorschlagsentscheidungen sind ausgeklammert. Eine geschlossene App oder ein fehlendes Folgeereignis belegt keinen Abbruch. |
| Fehlergruppe | Gemeldete technische Fehler der Kategorie und Zahl der betroffenen Eingangstage | Kein Quotient aus zwei unterschiedlichen Einwilligungsgruppen. Fehlende Werte schließen Fehler nicht aus. |
| Median und P95 | Erste Dauerklasse, in der die kumulierte Zahl den aufgerundeten Rang für 50 % bzw. 95 % erreicht | Mindestens 40 messbare erfolgreiche Vorgänge derselben Art aus freigegebenen Histogrammen. Keine interpolierten Millisekunden. |
| Buildvergleich | Dieselben Größen für jede freigegebene Version und Buildnummer | Gleiches Eingangsfenster von 7, 28 oder 84 abgeschlossenen UTC-Tagen. Unterschiedliche Auslieferungszeitpunkte, Aufgaben und Teilnahme lassen keinen kausalen Schluss zu. |

Beispiel mit synthetischen Zahlen. 60 mal Übernehmen, 20 mal Verwerfen und 10 Schreibfehler ergeben 60 von 80 Entscheidungen, also 75 %. Die zehn fehlgeschlagenen Schreibversuche stehen außerhalb dieses Nenners. Ein Median im Intervall 1 bis unter 3 Sekunden bedeutet nur, dass der mittlere Rang in dieser Klasse liegt.

Die Auswertung ist zunächst gesperrt. Bei kleinen Gruppen bleibt sie gesperrt, auch wenn zehn Sitzungen erreicht werden. Nach bewusster Freigabe benötigt jedes vorhandene Ergebnis mindestens zehn verschiedene Sitzungen je UTC-Tag, Version und Build. Ein seltenes Nutzungsergebnis sperrt die gesamte zugehörige Funktionsgruppe in dieser Zelle. Fehlergruppen werden einzeln geprüft. Jede besetzte Dauerklasse benötigt ebenfalls zehn Sitzungen. Andernfalls entfällt das gesamte Histogramm dieser Zelle. Übersichten und Monatswerte verwenden ausschließlich dieselben freigegebenen Zellen. Es gibt keine ungefilterten Rest- oder Gesamtwerte, aus denen sich unterdrückte Werte durch Subtraktion berechnen ließen. Die Mindestmenge garantiert keine Anonymität.

## Datenschutz und Abnahme vor einer Freigabe

Dies ist eine technische Einordnung. Die folgenden Prüfpunkte bleiben beim Verantwortlichen. Eine kleine Beta ist kein Beleg für Anonymität. Selbst eine kurzlebige Kennung kann mit seltenen Fehlern und einem seltenen Build eine Zuordnung erleichtern. Die Daten werden deshalb vorsorglich als personenbezogen behandelt.

### Einwilligung und Rechte

* Für die freiwilligen Zwecke ist eine getrennte, informierte, widerrufliche Einwilligung vorgesehen. Der Gerätezugriff ist gesondert nach [§ 25 TDDDG](https://www.gesetze-im-internet.de/ttdsg/__25.html) zu prüfen. Zweckbindung, Datenminimierung, Nachweis und Widerruf betreffen insbesondere Art. 5, 6 und 7 der [DSGVO](https://eur-lex.europa.eu/legal-content/DE/TXT/PDF/?uri=CELEX%3A02016R0679-20160504). Die [Leitlinien des Europäischen Datenschutzausschusses](https://www.edpb.europa.eu/sites/default/files/files/file1/edpb_guidelines_202005_consent_de.pdf) erläutern Freiwilligkeit und Widerruf.
* Vor dem ersten Test mit Personen sind Kontakt und Standort des Betreibers, Zugang durch Dritte, Verträge zur Auftragsverarbeitung, mögliche Drittlandtransfers, Umgang mit Minderjährigen, Verzeichnis der Verarbeitungstätigkeiten und die Notwendigkeit einer Datenschutz-Folgenabschätzung zu prüfen. Prüfbasis sind insbesondere Art. 8, 13, 25, 28, 30, 32, 35 und Kapitel V DSGVO. Eine Freigabe darf nicht an ein Konto, eine andere Funktion oder eine Vergünstigung gekoppelt sein.
* Keine Auswertung zu Gesundheitszustand, Weltanschauung, Religion oder sonstigen sensiblen Merkmalen. Auch indirekte Rückschlüsse aus Fehlern oder einem nur für eine Person gebauten Release sind vorab zu bewerten. Bei sehr kleiner Gruppe die Annahme mit echten Daten auslassen und die Auswertung gesperrt lassen.
* Anfragen nach Auskunft, Löschung und Einschränkung über den Kontakt der Datenschutzerklärung bearbeiten. Die App besitzt keine dauerhafte Zuordnung zu Personen. Gemäß Art. 11 und 12 DSGVO keine zusätzliche Identitätsdatenbank zum Zweck der Identifikation anlegen. Kann eine betroffene Person mit geeigneten Angaben eine Zuordnung ermöglichen, ist der konkrete Fall zu prüfen. Keine Rohdaten in E-Mails, Tickets oder Screenshots anfordern.
* Ein Widerruf beendet die künftige Verarbeitung auf dem Gerät. Für noch identifizierbare Daten auf dem Server sind Rechtsgrundlage, Löschmöglichkeit und Frist nach Art. 17 DSGVO getrennt zu klären. Der Dienst hat absichtlich keine öffentliche Schnittstelle zum Abfragen oder Löschen beliebiger Sitzungsnummern. Vor einem Pilotbetrieb einen kontrollierten Löschprozess mit Berechtigungsprüfung, Behandlung bereits berechneter Summen und dokumentierter Entscheidung testen. Bleibt die Zuordnung unmöglich, die Gründe im konkreten Fall erklären. Keine pauschale Behauptung, alle Rechte seien ausgeschlossen.

### Apple und App Store Connect

[App Review Guidelines 5.1.1 und 5.1.2](https://developer.apple.com/app-store/review/guidelines/#privacy) verlangen unter anderem einen gut erreichbaren Datenschutzhinweis, eine klare Zweckbeschreibung und einen einfachen Widerruf. Vor einer Freischaltung die freigegebenen deutschen und englischen Fassungen veröffentlichen und die URL in App Store Connect sowie beide Links in der ausgelieferten App prüfen.

Die [reguläre Manifestdatei](../app/Tagwerk/PrivacyInfo.xcprivacy) enthält die bisherigen Gründe für erforderliche APIs und meldet für diese Funktion keine Übertragung. Das [separate Testmanifest](../app/TelemetryTest/PrivacyInfo.xcprivacy) enthält dieselben API-Gründe und die folgende vorsorgliche Einordnung für eine Version mit Übertragung. Apples [Definitionen der App-Datenschutzangaben](https://developer.apple.com/app-store/app-privacy-details/) behandeln rechtlich personenbezogene Daten als mit dem Nutzer verknüpft. Deshalb ist die Angabe hier konservativ, obwohl der Dienst selbst keine Konten, Nutzer- oder Gerätekennungen erfasst. Eine abweichende Einstufung braucht eine überprüfte Begründung.

| App-Store-Datentyp | Inhalt dieser Funktion | Zweck | Mit Nutzer verknüpft | Tracking |
| --- | --- | --- | --- | --- |
| Product Interaction | Ereignisart, Ergebnis und Folge der Bedienaktionen | Analytics | Ja, vorsorglich | Nein |
| Performance Data | Grobe Dauerbereiche | Analytics, App Functionality | Ja, vorsorglich | Nein |
| Other Diagnostic Data | Technische Fehlergruppen | App Functionality | Ja, vorsorglich | Nein |
| Other Data Types | Flüchtige Sitzungskennung, Build, Version und relative Abstände, soweit anderweitig nicht abgedeckt | Analytics, App Functionality | Ja, vorsorglich | Nein |

Die letzte Zeile ist eine vorsichtige Arbeitszuordnung. Vor der Abgabe klären, wie die kurzlebige Kennung und Metadaten in der konkreten Fassung abzugrenzen sind. Keine Zweckentfremdung als wiederkehrende User ID oder Device ID. Die optionale Einwilligung allein befreit nicht automatisch von den App-Store-Angaben. Apples [Hinweise zu Tracking und App Tracking Transparency](https://developer.apple.com/app-store/user-privacy-and-data-use/) beziehen sich insbesondere auf die Verbindung mit fremden Daten für Werbung, Werbemessung oder die Weitergabe an Datenhändler. Hier gibt es keinen solchen Pfad, keine Werbe-ID und keine Tracking-Domain. Für diese Implementierung ist kein ATT-Dialog vorgesehen.

Vor Einreichung am tatsächlich signierten Archiv den [Datenschutzbericht und die Manifestangaben](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) samt eingebetteten Bibliotheken und Erweiterungen prüfen. Die Tabelle gilt nur für diese Funktion. Sie ersetzt keine Bestandsaufnahme anderer App-Funktionen und Anbieter. Erforderliche API-Gründe, Symbole für die jeweilige Buildnummer und TestFlight-Einstellungen prüfen. Keine zusätzlichen Crashdaten deklarieren, nur weil Apple eigene Berichte anbietet. Werden eigene Crashdaten erhoben oder an weitere Dienste übermittelt, ist die Beurteilung zu wiederholen.

### Technische Abnahmekriterien

- [ ] Standardprojekt ohne Ziel prüfen. Beide Optionen sind aus. Ein Neustart, eine Offlinephase und das Ablehnen dürfen keine Kernfunktion sperren.
- [ ] Getrennte Simulator-Testkonfiguration mit ausschließlich synthetischen Testfällen prüfen. Nacheinander nur Nutzung, nur Fehler und beide freigeben. Erwartete Schlüsselliste, Wechsel der Sitzung und letzte Bestätigung in den Einstellungen kontrollieren.
- [ ] Pro Zweck einmal offline gehen, einen Vorgang auslösen und vor dem Wiederverbinden widerrufen. Die andere Warteschlange bleibt bestehen. Eine bereits gestartete Übertragung darf keine alte Vorschau wiederherstellen.
- [ ] Die Datenschutzseiten, Erreichbarkeit über beide Suchwege, Übersetzungen, VoiceOver und große Textgrößen auf den tatsächlich vorgesehenen Geräten prüfen.
- [ ] Betreiber, Personenkreis, Löschkonzept, Schutz des Hosts und sämtliche vorgeschalteten Netzdienste abnehmen. Gemeinsamen Testschlüssel vor einem weiteren Verteilungskreis ersetzen. Keine produktiven Geheimnisse im App-Bundle.
- [ ] App-Store-Angaben und Verarbeitungsgrundlage für den konkreten Build abschließend prüfen. Ein gesonderter Beschluss ist für jede Erhebung mit Personen, eine öffentliche Erreichbarkeit oder eine App-Veröffentlichung erforderlich.
