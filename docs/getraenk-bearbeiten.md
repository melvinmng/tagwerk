# Getränke bearbeiten

Im Tagesprotokoll und unter „Trinken“ behält das Formular die beim Öffnen gelesene ID, Menge und Zeit getrennt vom Entwurf. Beim Sichern prüft der Speicher diese Werte im aktiven Kontext und in einem neu gelesenen SwiftData-Kontext. Auch die Health-Versionen der beiden Datensätze müssen übereinstimmen.

- Bei einer Änderung oder Löschung bleibt der Entwurf offen. Der Hinweis erklärt, wie sich der aktuelle Eintrag erneut öffnen lässt. Ein gelöschter Eintrag bleibt gelöscht.
- Bei einem Lesefehler oder Schreibfehler bleibt „Sichern“ verfügbar. Nach einem Schreibfehler werden Menge, Zeitpunkt, Health-Version und Synchronisierungsstatus des Getränks zurückgesetzt. Andere ausstehende Änderungen im Kontext bleiben erhalten.
- Eine unveränderte Eingabe schließt das Formular ohne Schreibvorgang. Eine erfolgreiche Änderung behält die ID, erhöht die Health-Version einmal und aktualisiert die Tageswerte über den vorhandenen Speicherpfad.

Die Prüfung erfolgt unmittelbar vor dem Schreiben auf dem MainActor. Sie bietet keine atomare Sperre gegen einen anderen Prozess, der zwischen Prüfung und Schreiben speichert.

## Prüfung auf iOS

1. In beiden Einstiegen eine Menge korrigieren und den Zeitpunkt auf gestern verschieben. Beide Tagessummen und die unveränderte ID prüfen.
2. Während der Bearbeitung das Getränk über einen zweiten Kontext ändern oder löschen. Sichern muss den Konflikt melden und den Entwurf erhalten. Nach dem Schließen den aktualisierten Tagesstand prüfen.
3. Einen Schreibfehler auslösen und denselben Entwurf erneut sichern. In Health darf nur die neue Version derselben ID ankommen. Bei unveränderten Eingaben und Konflikten darf keine weitere Buchung entstehen.
4. Beide Hinweise auf Deutsch und Englisch prüfen. Während des Sicherns darf ein zweiter Tipp keinen weiteren Schreibvorgang starten.
