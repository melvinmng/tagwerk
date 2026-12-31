# Einkaufskategorie löschen und wiederherstellen

Eine Löschung entfernt die Kategorie und alle auf sie verweisenden Namenszuordnungen gemeinsam. Die Erinnerungen bleiben erhalten. Erst nach erfolgreichem Speichern aktualisiert sich die Einkaufsliste und bietet „Rückgängig“ an. Bei einem Fehler bleibt die Kategorie erhalten und die Ansicht meldet die fehlgeschlagene Löschung.

„Rückgängig“ prüft die ursprüngliche ID, den Schlüssel der Standardkategorie, den gespeicherten Namen und den Anzeigenamen in der aktuellen Einkaufssprache. Ist die Kategorie bereits vorhanden, ein Name belegt oder das Limit erreicht, erklärt die Meldung den Konflikt. Es werden dann auch keine Zuordnungen eingefügt.

Bei freier Kategorie werden nur noch freie Namensschlüssel wiederhergestellt. Eine neue Zuordnung zu „Sonstiges“ belegt ebenfalls den Schlüssel. Die Meldung zählt übersprungene Zuordnungen je gespeichertem Datensatz. Mehrere offene Artikel mit demselben Namen erhöhen die Zahl nicht. Die Bestätigung erscheint erst nach erfolgreichem Speichern.

## Speichergrenze

Der Store sichert bereits ausstehende Änderungen im gemeinsamen SwiftData-Kontext vor dem Eingriff. Scheitert diese Sicherung, beginnt der Eingriff nicht. Scheitert das Speichern der Kategorie und ihrer Zuordnungen, setzt der Store den Eingriff zurück. Die Prüfung umfasst die im Kontext sichtbaren Daten. Später eintreffende Änderungen von anderen Geräten können weiterhin Konflikte erzeugen.

## Gezielte Prüfung auf iOS

1. Die Tests in `ShoppingCategoryStoreTests` mit dem SwiftData-Speicher im Arbeitsspeicher ausführen. Insbesondere beide simulierten Speicherfehler und den Erhalt der Sprachänderung prüfen.
2. Eine Kategorie mit mehreren Zuordnungen löschen und rückgängig machen. Reihenfolge, offene Artikel und unveränderte Erinnerungen prüfen.
3. Vor der Wiederherstellung einen Namen neu zuordnen und einen zweiten unter „Sonstiges“ ablegen. Beide Entscheidungen müssen bestehen bleiben. Die Meldung muss zwei übersprungene Zuordnungen nennen.
4. Eine gleichnamige Kategorie anlegen und die Wiederherstellung auslösen. Die neue Kategorie muss unverändert bleiben. Konfliktmeldung und VoiceOver-Ausgabe auf Deutsch und Englisch prüfen.
