# Rückgängig in der Rezeptvorschau

Beim Speichern einer Rezeptnotiz und beim Einkaufsimport stellt „Rückgängig“ den Stand vor der letzten wirksamen Antwort wieder her. Das umfasst Zutaten, automatisch geänderten Titel, Zubereitung und eine ergänzte Portionszahl. Nach einer Korrektur an nur einer Zutat bleibt die vorherige Überarbeitung des gesamten Rezepts erhalten.

Eigene Titel und Portionszahlen haben Vorrang. Die Einkaufsliste berücksichtigt die Auswahl, die gewünschte Portionszahl und manuell eingetragene Mengen. Die zusätzlich gespeicherte Notiz enthält alle Zutaten in den Rezeptmengen.

## Prüffall

Ein Rezept ohne Portionszahl überarbeiten lassen, dann eine einzelne Zutat ändern lassen und „Rückgängig“ wählen. Die Zutat muss wieder zur ersten Überarbeitung passen. In einem zweiten Durchlauf direkt nach der ersten Überarbeitung „Rückgängig“ wählen und die Notiz speichern. Ohne eigene Eingabe fehlt die Portionszahl wieder und der Einkaufsimport wartet auf „Rezept für“.
