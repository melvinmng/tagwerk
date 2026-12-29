# Fokusverlauf in der Sammlung

Tippe in der **Sammlung** auf einen Wochentag. Unter der Woche erscheinen die Tagesbilanz und alle Sitzungen dieses Tages, auch bei nur einem Baustein. Ein erneuter Tipp auf denselben Tag schließt die Details. An einem leeren Tag erscheint nur der Hinweis „keine Bausteine“.

Jede Sitzung zeigt den gespeicherten Titel, Beginn und Ende sowie die tatsächlich fokussierte Dauer einschließlich der Sekunden. Bei fehlendem oder leerem Titel steht dort „Freier Fokus“ (englisch „Free focus“). Pausen zählen nicht zur Fokuszeit. Die Kennzeichnung „Vorzeitig beendet“ ergänzt den gestrichelten Baustein. Lange Titel und Zeitangaben können bei großer Schrift über mehrere Zeilen laufen. VoiceOver liest die Tagesbilanz und jede Sitzung als eigenes Element.

## Zuordnung und Berechnung

- Das Sitzungsende bestimmt den Kalendertag und die Woche. Bei einer Sitzung über Mitternacht stehen beide Daten in der Zeitangabe. Die gesamte Fokuszeit zählt zum Endtag.
- Wechselt während einer Sitzung die Uhrzeit zwischen Sommer- und Winterzeit, erscheinen beide Uhrzeiten mit ihrem jeweiligen UTC-Versatz.
- Die Liste beginnt mit der zuerst beendeten Sitzung. Bei gleichem Ende bleibt die Reihenfolge der eingelesenen Sitzungen erhalten.
- Die Tagesbilanz summiert die Fokussekunden aller Bausteine und zeigt die vollen Minuten. Zweimal 1 Minute und 40 Sekunden ergeben 200 Sekunden und damit 3 volle Minuten. Für die Wochenbilanz werden wie bisher alle Sekunden der Woche addiert. Dadurch können Restsekunden verschiedener Tage zusammen eine weitere Minute ergeben.
- Sitzungen unter einer Minute und verworfene Sitzungen ergeben keinen Baustein. Die Stufen beginnen weiterhin bei 1, 10, 25, 50 und 90 Fokusminuten. „Erledigt“ zählt auch vor Ablauf des Timers als abgeschlossen.

## Datenquelle

Die Sammlung liest die lokal gespeicherten Sitzungen. Sie verwendet den beim Start gespeicherten Titel auch dann, wenn die Aufgabe inzwischen umbenannt oder gelöscht wurde. Beim Öffnen der Details werden keine Aufgaben nachgeladen und keine Sitzungsdaten übertragen.
