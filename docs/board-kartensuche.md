# Karten in einer Board-Spalte suchen

Die Suche prüft alle lokal geladenen Karten der aktuellen Spalte, auch geschlossene Karten hinter „Weitere zeigen“. Die Reihenfolge bleibt erhalten.

- Ein Teil des Titels genügt. Auch Titel mit `@` oder `/` bleiben durchsuchbar.
- `#123` und `123` finden die Issue-Nummer 123.
- `@ann` findet Karten, die Ann zugewiesen sind, auch wenn weitere Personen beteiligt sind.
- `team/app` findet Karten aus diesem Repository.

Login und Repository müssen vollständig sein. Groß- und Kleinschreibung spielen keine Rolle. Beim Leeren des Suchfelds zeigt die Spalte wieder so viele geschlossene Karten wie zuvor.
