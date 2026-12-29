# GitHub-Kontakte suchen

Unter „Weitere Konten suchen“ zeigt GitHub einen Ladefehler mit „Erneut versuchen“, wenn der Katalog oder die Liste zuweisbarer Personen nicht verfügbar ist. Die Suche und das gewählte Repository bleiben erhalten. Eine leere Antwort oder ein Filter ohne Treffer zeigt einen eigenen Leerhinweis.

GitHub liefert vollständige Listen, die Ansicht filtert sie lokal nach dem aktuellen Suchtext. Nur Antworten für den aktuellen Anbieter, das Konto, das Suchziel und den laufenden Versuch zählen. Der bestehende Offline-Cache bleibt nutzbar. Jira sucht weiterhin projektbezogen auf dem Server und blendet mehrdeutige Namen aus.

Die Regressionstests in `RemoteContactDirectoryTests` decken Fehler, Wiederholung, leere Treffer, Abbruch, verspätete Antworten und Kontextwechsel ab.
