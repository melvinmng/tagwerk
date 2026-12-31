# Beginn beim Duplizieren eines Blocks

Der freie Zeitraum zählt Minuten ab lokaler Mitternacht des ursprünglichen Blocktags. Die Vorschau berücksichtigt beim Formatieren denselben Tag und dieselbe Zeitzone wie die Speicherung. Die Dauer bleibt die Länge des freien Zeitraums. Für Erinnerungen gelten weiterhin die bisherigen Regeln.

## Prüffall für Europe/Berlin

Bei Arbeitszeit von 09:00 bis 18:00 Uhr, 90 Minuten Aufwand und ohne Puffer folgt auf einen Block von 14:00 bis 15:00 Uhr eine Kopie von 15:00 bis 15:30 Uhr. Der Beginn entspricht am 29. März 2026 nur 840 verstrichenen Minuten, am 25. Oktober 960 und am 1. November 900. In allen drei Fällen zeigt die Vorschau 15:00 Uhr bzw. 3:00 PM an. Eine relative Erinnerung 15 Minuten vor Beginn bleibt erhalten.

## Fehler und erneuter Versuch

Unter **Planen → Zeitblock → Duplizieren** prüft Tagwerk vor dem Speichern noch einmal den Block, die verknüpfte Aufgabe und den angezeigten Zeitraum. Ist der Platz inzwischen belegt, bleibt das Blatt offen. Bei einer neuen Vorschau lässt sich die andere Zeit mit einem erneuten Tipp bestätigen. Ohne freien Platz bleibt „Duplizieren“ inaktiv, bis wieder Platz verfügbar ist.

Bei einem Schreibfehler steht der Grund direkt im Blatt. Ein erneuter Tipp auf „Duplizieren“ startet einen neuen Versuch. Während des Speicherns und bis zum Schließen nach Erfolg ignoriert das Blatt weitere Tipps. „Rückgängig“ entfernt nur die Kopie.
