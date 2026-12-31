# Gezählte Tage in „Verlauf und Ziele“

Unter jedem Tagesmittel steht die Zahl der Tage mit einem Wert für diese Kennzahl.
Energie und Budget verwenden `daysWithEntries`, Eiweiß `proteinDays`, Ballaststoffe
`fiberDays` und Wasser `waterDays`. Die Jahresansicht summiert die Tageszahlen der
Monatsbalken. Ein erfasster Wert von null zählt, ein fehlender Wert bleibt eine Lücke.

Ein reiner Trinktag ergibt für Wasser „1 Tag mit Eintrag“ und für die übrigen
Kennzahlen „0 Tage mit Eintrag“. Mittelwerte, Budget und Ziele bleiben unverändert.

## Prüfung auf iOS

- `TrendDayCountsTests` prüft alle drei Zeiträume mit leeren Tagen, einem reinen
  Trinktag und unterschiedlichen Tageszahlen über eine Monatsgrenze.
- `TrendDayCountsUITests/testWaterOnlyDay` prüft die deutschen Zeilen nach einem Getränk.
- `TrendDayCountsUITests/testEnglishCountsAtLargeText` prüft die englischen Zeilen bei AX3.
- Mit VoiceOver jede Zeile einzeln fokussieren. Kennzahl, Wert und Tageszahl sollen
  zusammen vorgelesen werden. Bei AX5 auf einem schmalen Gerät den Umbruch prüfen.
