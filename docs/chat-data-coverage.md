# Datenzugriff im Chat

Der Assistent registriert dieselben lesenden Funktionen für alle Gesprächseinstiege. Die erste Anfrage enthält die Nutzernachricht, Funktionsbeschreibungen, Datum, Uhrzeit und den Ansichtstyp. Namen, Anzahlen, der sichtbare Plan und die ausgewählte Aufgabe werden nicht als Ansichtskontext eingefügt. Antworten und Funktionsargumente können Inhalte wiedergeben. Frühere Gesprächsrunden mit Leseaufrufen werden deshalb bei der nächsten Frage ausgespart.

## Einstiege

| Oberfläche | Abfrage | Besonderheit |
| --- | --- | --- |
| Erfassen, Planen, Aufgaben, Einstellungen | Gemeinsames Register | Der aktuell geladene Plan ist von jedem Einstieg aus abrufbar. |
| Einkaufsliste | Aufgabenkontext mit demselben Register | Einkaufsartikel sind getrennt von Aufgaben. |
| Aufgabe | Gemeinsames Register und ausgewählte Aufgabe | Repository-Lesen bleibt an das Issue gebunden. |
| Notizübersicht, Ordner, einzelne Notiz | Gemeinsames Register nach Notizeinwilligung | Änderungen nur im Notizchat. |
| Ziele planen | Gemeinsames Leseregister und ausgewähltes Paket | Nur dieser Chat darf Ziele vorschlagen. |
| Sprache und Diktat | Derselbe Nachrichtenweg wie bei Text | Datenfreigaben erfolgen auf dem Bildschirm. Eine Sprachzusage für eine Aktionskarte erteilt keine Freigabe. |

## Fachlicher Umfang

| Bereich | Abruf und Grenzen |
| --- | --- |
| Ernährung, Wasser, Tagesziele | `read_nutrition` liest lokale Summen, Grundziele oder beides für einen Tag. Energie, Protein, Kohlenhydrate, Fett, Ballaststoffe, Zucker, gesättigte Fettsäuren, Salz und Wasser je nach Verfügbarkeit. Kein Mahlzeitentext, kein Bild, keine automatische Aktivitätsgutschrift. |
| Lebensmittel | `find_food` liefert bis zu zehn passende Namen mit Bezugsmenge, Energie und Makronährstoffen. Keine Barcodes oder Quellenvermerke. |
| Training | `read_training` liefert eigene Trainings mit Art, Minuten und ggf. Energie sowie Aktivitätsziele. |
| Körperdaten | `read_weight` liest lokale Gewichte eines Tages. Der gesonderte Zielplanungsdialog bestimmt weiterhin, welche Profilwerte und Durchschnitte in `get_goal_data` verfügbar sind. Kein neuer HealthKit-Zugriff. |
| Gewohnheiten | `read_habits` liefert manuell gepflegte Gewohnheiten. Automatik aus Health und privaten Tagebüchern bleibt ausgeschlossen. |
| Routinen und Fokus | `read_routines` liefert Tagesstart, Abschluss und Anzahl der Häkchen. `read_focus` liefert abgeschlossene Sitzungen und Zeit als Summen. Keine Dankbarkeitstexte, Reflexionen oder Sitzungstitel. |
| Aufgaben, Erinnerungen, Projekte, Warten | `list_tasks`, `get_task`, `current_task` und `search` nutzen die eingebundenen Aufgabenquellen einschließlich vorhandener Projekt-, Frist- und Wiedervorlagefelder. Kein eigenständiger Projektbericht. |
| Kalender und Planung | `list_events`, `list_calendars`, `search`, `current_plan`. Kalenderzugriff erfordert die Systemberechtigung. Der Plan benötigt zusätzlich den Aufgabenbereich. |
| GitHub und Jira | Bestehende Ziel-, Such-, Kommentar-, Zuständigkeits- und Repository-Funktionen mit Verbindungs- und Kontextgrenzen. Kein Zugriff auf Anmeldespeicher. |
| Einkauf und Rezepte | `list_shopping`, Suche und freigegebene Rezeptnotizen. Keine automatische Übertragung von Bildern oder Anhängen. |
| Notizen | Titel, Suche und Text über die vorhandene Notizauswahl. Der Notizschalter bleibt erforderlich. Geschützte Inhalte erfordern eine offene Sitzung und eine erneute Geräteprüfung. Private Ordner, Papierkorb und Anhänge bleiben ausgeschlossen. |
| Finanzen, Freunde | Ausgeschlossen gemäß den Datenschutzzusagen in den Einstellungen beider Module. Auch Entsperren hebt das nicht auf. |
| Technische Daten | Keine Werkzeuge für Schlüsselbund, Sicherungen, Kontogeheimnisse, Gerätekennungen, Diagnosen oder Einstellungen. Mustererkennung für Zugangsdaten in Freitext ist keine vollständige Geheimniserkennung. |

## Ausgänge und Nachweise

Der iCloud-Abgleich und die Chat-Freigaben sind unabhängig. Auch bei aktivem Abgleich erhält ChatGPT keine Inhalte aus privaten Notizordnern. Eine neue Installation kann die Notizen aus iCloud wiederherstellen, übernimmt aber weder die Freigabe „Notizen mit ChatGPT“ noch die gespeicherten Freigaben einzelner Chat-Bereiche.

Die drei Entscheidungen gelten pro Bereich. Einmalige Freigaben gelten für das jeweilige Ergebnis. Eine Ablehnung sperrt erneute Abrufe dieses Bereichs innerhalb derselben Frage. Dauerhaft gespeicherte Bereichsnamen sind unter Einstellungen › KI › Chat-Freigaben widerrufbar. Die Abmeldung löscht sie. Der Verlauf und die ausgehende Nutzlast sind getrennt. Ein erneuter Versuch darf bereits übertragene Ergebnisse nicht automatisch erneut senden.

Direkte Aktionen mit festem Ausgabeformat wie Planerstellung und -korrektur, Änderungen an einer Karte, Notizvorschläge, Mailzusammenfassung, Mahlzeit- und Etikettenerkennung, Rezeptimport, Übersetzung und Einkaufssortierung sind keine freien Chats. Sie erhalten keine zusätzlichen Lesewerkzeuge. Ihre eigenen Eingaben und Freigabewege bleiben gesondert zu prüfen.

Die Tests verwenden ausschließlich lokale Testdaten. `ChatSharingUITests` prüft die dem Demo-Transport tatsächlich angebotenen Funktionen und die Folgeanfrage in Erfassen und Planen. `ChatSharingTests` prüft Freigaben, Verteilung der Werkzeuge, gesperrte Notizen und Nachrichten mit einem simulierten Antwortstrom. Hardwarebiometrie, echte Konten und Modellverhalten sind damit nicht geprüft.
