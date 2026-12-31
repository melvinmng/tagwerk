# Abgleich der CI-Testabdeckung am 31.12.2026

Vergleich von `8ffe1b94` mit der Zusammenführung von `50e9ddbf` und `20442372`. Für beide Stände wurden die von `scripts/ui-test-shards.py` ausgewählten Klassen und Methoden als Paare einschließlich ihrer Häufigkeit verglichen. Das Inventar belegt die Auswahl. Erst die Ausführungsprotokolle belegen den Testerfolg.

| Suite | Vorher | Nachher | Entfernte UI-Methoden |
| --- | ---: | ---: | ---: |
| PR | 798 | 800 | 0 |
| Vollständig | 944 | 946 | 0 |

Beide Suiten enthalten zusätzlich `ImportLayoutUITests/testBibleStudyFileWarnings` und `ShoppingTranslateUITests/testUndoAfterChangingCapitalization_reportsPartialRestoration`.

## Doppelte Prüfungen des Startbildschirms

In `SecondaryLayoutUITests.swift` entfällt in zwei Methoden jeweils nur der zweite Aufruf des Audits auf abgeschnittenen Text für denselben Startzustand. Die folgenden Paare laufen im iOS-Simulator auf Deutsch mit derselben simulierten Uhrzeit und denselben Startargumenten je Paar. Beide Methoden jedes Paars bleiben in der PR-Suite. Keine Sprach- oder Plattformvariante entfällt.

| Methode mit entfallenem Startaudit | Verbleibendes Audit derselben Klasse | Unverändert geprüfte Fehlerfälle |
| --- | --- | --- |
| `AgendaToolsLayoutUITests/testCompleteProposalCanBeReviewedBeforeAcceptance` | `testPlanDiscussion` prüft `.textClipped` in `layout.planDiscussion` bei Standardschrift mit Demovorschlag | Fehlender Titel oder Vorschlag, fehlendes Schließen, nicht erreichbare Zusammenfassung und Prüfung vor Annahme |
| `ModuleToolsLayoutUITests/testFocusWeekShowsASingleSessionAtLargeText` | `testFocusWeekKeepsDailyTargetsAndIdentifiesEarlySessions` prüft `.textClipped` in `layout.focusWeek` bei AX3 im Dunkelmodus | Fehlender Tag, falsche Sitzungszeit oder Dauer, fälschliche Kennzeichnung als vorzeitig beendet und eigenes Textaudit der Einzelsitzung |

Bei einer Änderung der Startargumente oder der Testauswahl ist die Gleichheit erneut zu prüfen. Bei abweichendem Zustand muss das jeweilige Startaudit wieder laufen.

## Auswertung der CI-Jobs

In `scripts/tests/test_ci_shard_gate.py` heißt `CheckTests.test_listingThatFails_warnsAndReliesOnTheMatrixResult` jetzt `CheckTests.test_nonPrListingFallback_warnsAndReliesOnTheMatrixResult`. Die sprachunabhängige Python-Prüfung deckt bei HTTP 502 außerhalb eines PR weiterhin einen Aufruf, Warnung und Exitcode 0 ab. Für PRs prüfen `test_listingErrorRetriesAndRequiresPositiveEvidence` und `test_fifthJobMustFinishSuccessfully` die Wiederholung der Abfrage, den erforderlichen Erfolgsnachweis und den fünften Job. Die Pflichtprüfungen bleiben bestehen.
