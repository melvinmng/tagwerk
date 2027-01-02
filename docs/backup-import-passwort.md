# Passwort beim Wiederherstellen einer Sicherung

Beim Import einer verschlüsselten Datei oder einer Sicherheitskopie ohne passenden Geräteschlüssel bleibt die ausgewählte Sicherung nach einem falschen Passwort im Formular verfügbar. Das Passwortfeld wird bei jedem Versuch geleert. Eine leere Eingabe und weitere Eingaben während der Prüfung sind gesperrt.

„Abbrechen“ und das Schließen des Formulars per Wischgeste verwerfen die Auswahl und die Eingabe. Eine bereits laufende Prüfung kann noch bis zum Abschluss auf die Daten zugreifen. Ihr Ergebnis wird verworfen, auch wenn inzwischen eine andere Sicherung geöffnet wurde.

Ein gültiges Passwort öffnet den Vergleich. Erst „Daten ersetzen“ oder bei einer Finanzwarnung „Trotzdem ersetzen“ startet die Wiederherstellung mit der bisherigen Sicherheitskopie.

## Fehlergrenzen

Eine beschädigte Sicherung erhält eine eigene Meldung, wenn der Prüfdienst einen Schaden erkennt, die Parameter eines erkannten verschlüsselten Dateikopfs ungültig sind oder sich der Inhalt hinter einem unterstützten JSON-Kopf nicht dekodieren lässt. Bei einem vollständig unkenntlichen Kopf kann die Datei wie ein Fremdformat aussehen. Ein beschädigter Passwortprüfwert kann wie ein falsches Passwort wirken. Dateiformat, Verschlüsselung, Schlüsselverwaltung und Rotation bleiben unverändert.

## Prüfung auf iOS

1. Eine Datei von einem anderen Gerät auswählen, zweimal ein falsches Passwort eingeben und jeweils Fehlermeldung, Fokus und leeres Feld prüfen. Das richtige Passwort muss ohne erneute Dateiauswahl zum Vergleich führen.
2. Den Vergleich abbrechen und den unveränderten Datenbestand prüfen. In einer Testumgebung erneut öffnen und das Ersetzen ausdrücklich bestätigen.
3. Per Taste und Wischgeste abbrechen, auch während der Prüfung. Eine andere Datei öffnen und auf verspätete Meldungen oder Vergleiche achten.
4. Eine beschädigte Sicherung mit dem richtigen Passwort öffnen. Die Schadensmeldung muss ohne weiteren Passwortdialog erscheinen. Den Ablauf mit einer älteren verschlüsselten Sicherheitskopie und auf Englisch wiederholen.
