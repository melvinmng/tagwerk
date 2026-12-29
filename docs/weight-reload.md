# Überlappende Abfragen im Gewichtsverlauf

`WeightStore` liest die eigenen Messungen vor der Health-Abfrage. Während Health antwortet, kann bereits ein neuer Ladevorgang beginnen, etwa nach dem Löschen einer Messung.

`TrendModel.reload()` prüft deshalb direkt nach der Gewichtsabfrage die Anfrage-ID. Hat inzwischen ein neuerer Aufruf begonnen, verwirft das Modell das gesamte ältere Ergebnis. Nur der aktuelle Aufruf aktualisiert Messliste, Kurvenpunkte und 7-Tage-Mittel und startet anschließend die Abfrage der Tageswerte.

Zwei Tests in `TrendModelTests` halten die erste Health-Antwort zurück, bis der nächste Ladevorgang abgeschlossen ist.

- Bei einer Korrektur von 86 auf 80 kg bleibt das Mittel aus 83, 82, 81 und 80 kg bei 81,5 kg.
- Nach dem Löschen der jüngsten von drei Tagesmessungen bleiben zwei übrig. Die gelöschte Messung und das 7-Tage-Mittel bleiben ausgeblendet.
