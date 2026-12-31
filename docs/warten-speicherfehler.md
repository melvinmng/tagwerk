# „Warte auf“ bei Speicherfehlern

Kann Tagwerk einen vorhandenen Vermerk nicht lesen, öffnet es keinen leeren Entwurf darüber. Scheitert das Lesen oder Schreiben beim Sichern, bleibt das Formular mit Person, Notiz, Nachfassdatum und Löschentscheidung geöffnet. Auch die Auswahl im Datumsdialog bleibt erhalten.

Bei einer Mehrfachauswahl liest Tagwerk zuerst alle betroffenen Vermerke und speichert anschließend alle Änderungen gemeinsam. Erst nach erfolgreichem Speichern entfernt es bei ruhenden Aufgaben geplante Tage ab heute und auf ausdrücklichen Wunsch künftige Zeitblöcke. Ein Fehler erzeugt keine Erfolgsmeldung und ersetzt keine bestehende Rückgängig-Aktion.

Im Aufgabeneditor kann die Quelle die Aufgabe bereits angenommen haben. „Erneut versuchen“ wiederholt dann nur den lokalen Schritt. „Verwerfen und schließen“ verwirft die noch offenen Änderungen am Vermerk und an der Planung. Die gesicherte Aufgabe bleibt erhalten.

## Grenzen und Prüfung

- Der gemeinsame SwiftData-Kontext sichert bereits ausstehende Änderungen vor dem Schreiben der Vermerke separat. Scheitert dieser Schritt, beginnt die Änderung der Vermerke nicht. Scheitert das Speichern der Vermerke, setzt Tagwerk die gemeinsame Auswahl zurück.
- Kalender und Aufgabenquelle sind getrennte Speicher. „Rückgängig“ prüft Vermerk und geplanten Tag für jede Aufgabe, überspringt zwischenzeitliche Änderungen und stellt gelöschte Zeitblöcke nicht wieder her.
- Für die iOS-Prüfung in `WaitingModelTests` Einzel- und Mehrfachauswahl, unveränderte Vermerke im Editor, Datumsdialog und Konflikte beim Rückgängigmachen abdecken. Im Editor zusätzlich nach einem erfolgreichen Quellzugriff den lokalen Schreibfehler auslösen und prüfen, dass der zweite Versuch keinen weiteren Quellzugriff zum Sichern auslöst.
