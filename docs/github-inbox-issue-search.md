# Issues in den GitHub-Posteingängen suchen

Das Suchfeld unter **Aufgaben → GitHub-Posteingang** und **Aufgaben → GitHub · Ohne Projekt** durchsucht die bereits geladenen Issues auf dem Gerät. Die Suche funktioniert auch mit den offline verfügbaren Issues.

- Ein Titelwort wie `Widget` oder ein Repository-Teil wie `team/mobile` genügt. Groß- und Kleinschreibung sowie Akzente spielen dabei keine Rolle.
- `#42` findet die exakte Issue-Nummer. `mobile #42` grenzt die Ergebnisse auf passende Repository-Namen oder Titel ein.
- Die Projekt- und Repository-Filter im GitHub-Posteingang sowie **Nur persönlich geplant** im persönlichen Posteingang gelten zusätzlich zur Suche. **Suche leeren** zeigt wieder alle Issues der aktuellen Filter.
- Durch Antippen eines Treffers öffnet sich die Zuweisung beziehungsweise der Issue-Editor. Offline bleibt die Zuweisung gesperrt und der Editor schreibgeschützt.

Für die iOS-Prüfung deckt `ProjectBoardGitHubUITests/testInboxSearchUsesExactIssueNumberAndOpensAssignment` den Wechsel von einer Suche ohne Treffer zur Zuweisung ab. Im persönlichen Posteingang lässt sich die Kombination mit **Nur persönlich geplant** anhand eines geplanten und eines ungeplanten Issues prüfen. Bei ausgeschalteter Netzwerkverbindung lässt sich ein noch verfügbares Issue suchen und der Schreibschutz beim Öffnen prüfen.
