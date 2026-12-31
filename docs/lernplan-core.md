# Lernplan im TagwerkCore

Für die Speicherung sind `[StudyGoal]` und die enthaltenen `StudyUnit` mit stabilen UUIDs vorgesehen. Quellen verwenden Buch-ID und optionale Kapitel-UUID, Notiz-UUID oder `TaskID`. Eine verknüpfte Prüfung verweist auf ein einzelnes Kalendervorkommen. Der Aufrufer löst `EventReference` für jeden Plan neu auf. Nur bestätigte, aktive Treffer zählen. Bei `unresolvedGoalIDs` bleibt der Bedarf offen und fehlt in der Minutensumme.

## Berechnung

- `StudyPlan` erhält den lokalen Tag, den gregorianischen Kalender und je Tag eine `DeadlineCapacity` zum selben Beobachtungszeitpunkt. Alle Ziele teilen sich deren `freeMinutes`. Fehlende Tage liefern null Minuten und zählen in `missingCapacityDays`. Die Wochen richten sich nach dem übergebenen Kalender.
- Prüfungstag und unmittelbar davor liegende Puffertage bleiben für dieses Ziel frei. Der früheste letzte Lerntag hat Vorrang, danach Prüfungstag und UUID. Innerhalb eines Ziels kommen bewertete Einheiten nach Fälligkeit vor neuen, bei Gleichstand entscheidet die UUID.
- Ohne Bewertung gilt der angegebene Erstaufwand abzüglich bestätigter Vorbereitung. Der erste Abruf gehört dazu. Der Plan projiziert ab heute beziehungsweise ab Fälligkeit mit `RecallSchedule` und der Annahme `.hard` bis zum letzten Lerntag. Der Bedarf steht damit auch ohne freie Zeit fest.
- Neue Einheiten werden mit der längsten machbaren Folge rückwärts verteilt. Vorbereitung ist teilbar, jeder Abruf benötigt sein Tagesbudget an einem Tag. Bereits bewertete Einheiten starten frühestens bei Fälligkeit und dann so bald wie möglich. Eine bestehende Fälligkeit im Puffer bleibt als Defizit sichtbar.
- `shortfallMinutes` summiert offene Vorbereitung und ganze ausgefallene Abrufe. Das ist der Fehlbetrag dieser Verteilung. Die Reihenfolge ist deterministisch, eine globale Optimierung und konkrete Uhrzeiten sind nicht enthalten.

## Fortschritt

Nur tatsächlich geleistete Vorbereitung in `preparedMinutes` übernehmen. Vor dem ersten Abruf muss dafür mindestens eine Minute übrig bleiben. Nach jeder bewussten Antwort einmal `recordRecall(_:on:)` mit `.easy`, `.hard` oder `.again` aufrufen und neu planen. Auch nach `.again` gilt der Wiederholungsaufwand. Vorschläge selbst verändern den Lernstand nicht.
