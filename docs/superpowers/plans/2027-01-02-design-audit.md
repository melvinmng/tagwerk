# Designprüfung Build 24 – Ausführungsplan

**Ziel** Die 15 freigegebenen iPhone-Anpassungen aus Designaudit-B24/Audit.md am aktuellen Stand umsetzen. SwiftUI und der bestehende DE/EN-Stringkatalog bleiben die Grundlage. Keine Änderungen an Lernmodulen, Berechtigungen, Bestätigungen oder Datenformaten.

## Prüfwege

Je Bereich zuerst die bisherigen Testfälle und Lücken prüfen, synthetische Fälle ergänzen, dann die Ansichten ändern und gemeinsam am gepushten Stand über scripts/ci-remote-test.py gezielt prüfen. Testdateien liegen unter app/TagwerkUITests, Ansichten unter app/Tagwerk.

- [ ] 02/06/07 Books/BooksPage und BookSession, BooksUITests. Gleichnamige Kapitel in aktiven und pausierten Büchern öffnen, zurück zur Suche, Import und Download getrennt abbrechen, Planaktionen unabhängig aufklappen.
- [ ] 03/08/14/15 Counter/CounterPage, CounterUITests. Auswahl und Löschersatz, schmale Breite und große Schrift, Editorabbruch, leere und rückdatierte Historie mit gespeicherten Tagen prüfen.
- [ ] 05/16 Planning/DayPlanBar und MonthView, DayPlannerUITests und PlanUITests. Frischen, manuell verschobenen und veralteten Plan unterscheiden, null Blöcke sperren, heute und Auswahl gemeinsam samt Legende prüfen.
- [ ] 12/13/19 Tasks/GitHubPersonalInboxView, Jira/JiraInboxView und Tasks/TaskRow, RemoteInboxUITests, JiraRemoteUITests und RemoteSelectionUITests. Suchtext behalten, Fehler und Cache unterscheiden, Übernahme nur beim Schreiben melden, Auswahl ohne Abschluss prüfen.
- [ ] 01/14 Playbooks/PlaybookRunSheet und PlaybookLibrary, PlaybookUITests. Zwei externe Schritte vor lokalem Ende, Fokus ohne Zustimmung, rein lokale Vorlage und Abbrechen prüfen.
- [ ] 11/17 App/PluginHome, Tasks/TasksEntrySection, Settings/AppModule und Decisions/DecisionHistory, PluginLayoutUITests und DecisionReviewUITests. Modulzahl gegen die schaltbaren Module prüfen, leeren entsperrten Verlauf von Sperre, Fehler und gefülltem Verlauf trennen.

## Übergreifende Abnahme

DE/EN, hell/dunkel, AX5 und zugängliche Bezeichnungen prüfen. Simulatorbefunde, reine Codeprüfung und verbleibende Grenzen getrennt ausweisen. Keine echten Konten oder Systemdaten, keine vollständige Pflicht-CI, kein PR.
