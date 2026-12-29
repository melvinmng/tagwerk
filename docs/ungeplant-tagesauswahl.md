# Tagesauswahl in der Ablage „Ungeplant“

Das Plusmenü bietet heute und die folgenden Tage der angezeigten Woche oder des angezeigten Monats an. Im Monatsraster gehören die Randtage des vorigen und des folgenden Monats nicht zur Auswahl. Für GitHub-Aufgaben mit persönlichem Startdatum beginnt die Auswahl frühestens an diesem Datum, einschließlich des Starttags.

Ist der Zeitraum bereits vergangen oder liegt der persönliche Start danach, steht der jeweilige Grund direkt unter der Aufgabe.

## Nachweis

`UnplannedDayChoicesTests` deckt die Datumsgrenzen für Woche und Monat, den Jahreswechsel und das persönliche Startdatum ab. Für die iOS-Ausführung sind `UnplannedDayChoicesUITests/testWeekMenuOffersTodayAndTomorrowWithoutYesterday` und `UnplannedDayChoicesUITests/testPastMonthShowsWhyThereAreNoChoices` vorgesehen.
