# Einkaufsartikel in der globalen Suche

Der Kreis hakt den Artikel ab. Ein Tipp auf den Namen öffnet die Einkaufsliste. Im Kontextmenü und über die VoiceOver-Aktionen des Treffers stehen „Abhaken“ und „Einkaufsliste öffnen“ zur Verfügung.

Schlägt das Speichern fehl, nennt ein Systemdialog den Artikel. „Abbrechen“ lässt die Suche offen. „Erneut versuchen“ verwendet die ID desselben Artikels, auch bei gleichnamigen Treffern. Der Suchtext bleibt erhalten. Erst nach erfolgreichem Abhaken verschwindet der Treffer. „Rückgängig“ öffnet den Artikel wieder und aktualisiert die Suche.

Während des Speicherns und Neuladens sind weitere Abhakvorgänge in der Suche gesperrt. Vor dem Schreiben prüft das Einkaufsmodell den aktuellen Status der Erinnerung. Bereits erledigte Artikel lösen weder einen weiteren Schreibvorgang noch ein neues Rückgängig-Angebot aus.

## Abnahme mit Demodaten

Die beiden Einkaufstests in `SearchUITests` legen „Testmilch“ über die Einkaufsliste an. Im Debug-Simulator mit `-TagwerkUITest` lässt `-TagwerkUITestFailFirstSearchCheckOff` den ersten Versuch pro Suchfenster vor dem Schreiben scheitern. Die App-Tests prüfen zusätzlich einen Fehler direkt im Erinnerungsspeicher sowie überlappende Aufrufe.

Für die manuelle VoiceOver-Prüfung denselben Testmodus verwenden, „Testmilch“ hinzufügen und in der globalen Suche finden. Am Treffer die Aktion „Abhaken“ ausführen. Prüfen, ob VoiceOver den Dialog samt Artikel und beiden Schaltflächen vorliest. „Erneut versuchen“ wählen, den verschwundenen Treffer prüfen und „Rückgängig“ aktivieren. Der Treffer muss wieder erscheinen. Erst die Aktion „Einkaufsliste öffnen“ oder die Aktivierung des Namens darf die Liste öffnen.
