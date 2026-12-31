# Schritte beim Tageswechsel

Unter **Erfassen** gehört die Schrittzahl zum angezeigten Tag. Die Kopfzeile unter **Planen** und das Widget verwenden weiterhin den Wert für heute. Nach Mitternacht erscheint dort erst wieder eine Zahl, wenn für den neuen Tag ein Wert vorliegt.

Beim schnellen Wechsel zwischen Tagen zählt die zuletzt gestartete Abfrage. Eine verspätete Antwort wird auch dann verworfen, wenn derselbe Tag wieder geöffnet ist. Bei einem Lesefehler bleibt der letzte bekannte Wert für den jeweiligen Tag erhalten. Meldet Health für diesen Tag keine Daten, verschwindet die Zahl. Ist Health nicht verfügbar oder wurde der Schrittzugriff noch nicht angefragt, werden auch die zwischengespeicherten Schrittzahlen entfernt.
