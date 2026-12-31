# Automatische Sicherungen bei zurückgestellter Uhr

Nach einem erfolgreichen Schreibvorgang bleibt die gerade geschriebene Sicherung zusammen mit den sechs nach Dateinamen neuesten weiteren Sicherungen erhalten. JSON und verschlüsselte Tagwerk-Dateien teilen sich die sieben Plätze. Die Reihenfolge früherer Schreibvorgänge wird nicht separat gespeichert.

Ordnerübersicht und Bereinigung berücksichtigen nur reguläre Dateien mit exakt passendem Namen und einem einzigen Dateisystemlink. Ordner, symbolische Links, auch solche ohne Ziel, und mehrfach verlinkte Dateien bleiben außen vor. Die Zuordnung erfolgt nach Dateiname und Dateityp. Der Inhalt wird dafür weder geöffnet noch entschlüsselt.

Ist der Zielname durch einen solchen ausgeschlossenen Eintrag belegt oder lässt sich sein Typ nicht prüfen, meldet die App einen Schreibfehler. Der bisherige Sicherungszeitpunkt bleibt erhalten und die Bereinigung entfällt. Eine reguläre Sicherung derselben Minute kann wie bisher atomar ersetzt werden.

Die Bereinigung prüft den Dateityp unmittelbar vor dem Löschen erneut und löscht nie rekursiv. Bei Lese- oder Löschfehlern können zusätzliche Dateien verbleiben. Prüfung und Dateisystemoperation sind getrennt. Gleichzeitige Änderungen durch andere Programme zwischen diesen Schritten sind nicht ausgeschlossen.
