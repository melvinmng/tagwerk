# Aufgaben mit Zeitblöcken verschieben

Beim Verschieben einer Aufgabe übernimmt der Planer Stunde und Minute jedes künftigen Blocks in der lokalen Kalenderzeitzone. In Berlin bleibt 09:00 Uhr damit auch am 29. März und 25. Oktober 2026 bei 09:00 Uhr. Bereits gestartete Blöcke bleiben unverändert. Ein Block, der genau zum Verschiebezeitpunkt beginnt, wird mitgenommen.

Für fehlende oder doppelte Uhrzeiten verwendet der Planer dieselbe Kalenderauflösung wie `PlanDay.date(wallMinutes:calendar:)`. Liegt der Block bereits am Zieltag, bleibt sein exakter Zeitpunkt erhalten, auch bei der zweiten 02:30 Uhr im Herbst.

Die Dauer zählt in verstrichenen Minuten. Ein zweistündiger Block ab 01:30 Uhr endet beim Wechsel zur Sommerzeit um 04:30 Uhr und beim Wechsel zur Winterzeit um 02:30 Uhr.
