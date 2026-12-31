# Terminlinks in der Suche

Ein langer Druck auf einen Termintreffer zeigt „Link öffnen“ und „Link kopieren“ jeweils mit der Ziel-Domain. VoiceOver bietet dieselben Aktionen. Ein kurzer Tipp öffnet weiterhin den Termin.

Die Suche prüft ausschließlich das URL-Feld mit `EventWebLink`. Interne Links, ungültige Adressen und URLs im Notiztext erzeugen keine Aktionen. Das Menü zeigt weder Pfad noch Abfrageparameter oder Fragment. Beim Öffnen und Kopieren bleibt die gesamte URL erhalten.

Vor beiden Aktionen liest die Suche den Termin erneut. Fehlt der Termin oder hat sich die URL geändert, erscheint „Der Termin wurde geändert.“ und die Suche aktualisiert die Treffer.
