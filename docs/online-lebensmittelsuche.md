# Suchbegriff in der Online-Lebensmittelsuche ändern

Sobald sich der Suchbegriff ändert, verschwinden die bisherigen Treffer und „Weitere laden“. Dasselbe gilt für den Hinweis auf fehlende Treffer und für Fehlermeldungen der alten Suche. Das Tippen sendet keine Anfrage. Die nächste Suche startet über „Suchen“ oder die Suchtaste der Tastatur.

Wer von „Skyr“ zu „Quark“ und wieder zu „Skyr“ wechselt, sieht keine verspäteten Ergebnisse der ersten Suche. Leerzeichen am Anfang und Ende ändern den Suchbegriff nicht. Das Suchmodell behält in diesem Fall die Treffer und die Seitennummer für das Nachladen oder Wiederholen einer fehlgeschlagenen Anfrage.

## Ähnliche Lebensmittel unterscheiden

Bei den Bedienungshilfen-Schriftgrößen brechen lange Namen in „Meine Lebensmittel“ und in der Online-Suche bis zum letzten Wort um. Bei den übrigen Schriftgrößen bleibt der Name auf zwei Zeilen begrenzt. Darunter stehen weiterhin Bezugsmenge, Kalorien und gegebenenfalls Eiweiß. Online erscheinen Marke und Packungsgröße, soweit vorhanden, sowie die Nährwertangabe oder der Hinweis auf unvollständige Angaben.

Zur Abnahme auf einem schmalen iPhone mit maximaler Schrift unter „Erfassen“ → „Essen“ nach „Skyr“ suchen und „Meine Lebensmittel“ wählen. Bei zwei gleich beginnenden Namen müssen die Endungen „Natur“ und „Vanille“ lesbar sein. „Vanille“ muss die Menge für diese Sorte öffnen. In der Online-Suche muss derselbe Tipp die Produktvorschau mit der passenden Packungsgröße öffnen. Die UI-Tests in `FoodResultLayoutUITests` verwenden dafür ausschließlich simulierte Treffer.
