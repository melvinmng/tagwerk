# Wiederkehrende Zahlungen löschen und zurückholen

Unter „Finanzen“ → „Wiederkehrend“ lässt sich ein Posten per Wischgeste löschen.
Erst nach dem Speichern erscheint „Gelöscht“ mit „Rückgängig“. Schlägt das
Löschen fehl, bleibt der Posten erhalten und die Seite meldet den Fehler.

„Rückgängig“ stellt die ursprüngliche ID, den Erstellungszeitpunkt, die
Zahlungsdaten, den Pausenstatus und die Verknüpfung zur Kündigungsaufgabe wieder her.
Ein inzwischen gelöschtes Sparziel bleibt entfernt. Existiert die ID bereits,
bleibt der vorhandene Posten unverändert.

Scheitert die Wiederherstellung, zeigt die App den Namen des Postens und
„Speichern fehlgeschlagen“. „Erneut versuchen“ verwendet dieselben Daten.
Das Angebot unterliegt der üblichen Anzeigedauer der Rückgängig-Funktion
und kann durch eine neue Meldung ersetzt werden.

## Speicherverhalten

Bei offenen Änderungen im gemeinsamen SwiftData-Kontext lehnt der Store beide
Aktionen ab. Dadurch bleiben diese Änderungen ungespeichert und erhalten.
Nur eine synchron in einem sauberen Kontext begonnene Änderung wird bei einem
Speicherfehler zurückgesetzt. Die Revision steigt erst nach dem Speichern.

## Abnahme

- Bei fehlgeschlagener Löschung den unveränderten Posten und die Fehlermeldung prüfen.
- Einen pausierten Posten mit Kündigungsaufgabe löschen und zurückholen.
  Nach zwei fehlgeschlagenen Versuchen muss ein erfolgreicher Versuch genau einen
  Posten mit derselben ID und Verknüpfung ergeben.
- Eine fremde, ungespeicherte Änderung vor dem Löschen und vor dem Zurückholen
  offen lassen. Sie muss in beiden Fällen erhalten bleiben.
- Die Regressionstests stehen in `FinanceStoreTests` und `FinanceForecastModelTests`.
