# Einwilligung für zusammengefasste Berichte

Stand 2. Januar 2027. Die Berichtsliste enthält ausschließlich Version 1.0, Build 24. Der Betriebsschalter und die Empfangsliste bleiben unabhängig davon.

## Abgleich Deutsch und Englisch

Die [deutsche](../../website/privacy/de.html#telemetry) und [englische](../../website/privacy/index.html#telemetry) Fassung sowie Startauswahl und Einstellungen beschreiben dieselbe Entscheidung. Die App zeigt den Hinweis vor den Bedienelementen außerhalb der aufklappbaren Details.

| Deutsch | English |
| --- | --- |
| Nutzung und Diagnose getrennt, beide anfangs aus. Ablehnung ohne Funktionsverlust. | Usage and diagnostics are separate and off by default. Declining keeps all features available. |
| Neue Einwilligung auch für die Diagnose. Beide alten Warteschlangen verwerfen. | Fresh consent also applies to diagnostics. Discard both previous queues. |
| Zusammengefasste Werte je Funktion, Fehlergruppe und Build. Seltene Handlungen können erkennbar sein. | Aggregate results by feature, error group and build. Rare actions may be recognisable. |
| Keine privaten Inhalte, Identifizierung, Profile oder Werbung. Widerruf je Zweck. | No private content, identification, profiling or advertising. Withdraw each permission separately. |

Die App überträgt weiterhin einzelne Ereignisse. Nur die Auswertung ist zusammengefasst. Die Angaben zum technischen Administratorzugriff, zur Aufbewahrung und zum Widerruf bleiben bestehen. Die Teilnehmerzahl entscheidet nicht über den Zugang zum Dashboard. Die Mindestfallzahlen in [PILOT.md](PILOT.md) gelten weiter. Sitzungen sind keine Personenzählung.

## Technische Trennung und Abnahme

1. Der lokale Vertrag `beta-aggregates-v3` ist an den Empfänger gebunden. Ohne passende Entscheidung und lokalen Beleg bleiben beide Kanäle aus. Die App öffnet keine alten Warteschlangen. Ein Widerruf löscht die betreffende lokale Warteschlange.
2. Das Ereignisformat bleibt Nutzung v2 und Diagnose v1. Es belegt keine Einwilligung. Vor jeder Freigabe am signierten Archiv und per Upgrade von Build 23 prüfen, dass beide Kanäle vor der Wahl aus sind, dass Ablehnen und Einzelwahl nach Neustart gelten und dass der Widerruf weitere Sendungen stoppt. Die App erzwingt die Auswahl. Der Server kann eine Nutzerentscheidung anhand der gemeldeten Buildnummer allein nicht nachweisen.
3. Nur nach dokumentierter Prüfung ein bislang ungenutztes Paar aus Version und Build in `BETA_AGGREGATES_V3` aufnehmen. Frühere Paare nie umwidmen. Bei der Produktion müssen Bericht und Wartung mit `DATASET=approved-pilot` laufen. Beide filtern vor der Monatsbildung im Bericht und vor Anzeige der Tageswerte. Die Freigabe für Empfang, die Berichtsliste und die Betriebsfreigabe sind getrennt. Beim Rückbau zuerst Berichte sperren und bei älterer Software gesperrt lassen.
4. Vor Veröffentlichung DE/EN auf schmalem Bildschirm und mit größter Schrift prüfen. Nach Veröffentlichung die beiden öffentlichen Seiten gegen den freigegebenen Stand prüfen. Erst danach den neuen Build verteilen. Keine Testereignisse im Produktionsbestand.

Lokal geprüft mit `PilotTests` für beide früheren Einwilligungsstände und mit `tests/test_report_scope.py` für beide Leserollen in einer temporären PostgreSQL-Datenbank. Geprüft wurden auch vertauschte Versions-/Buildpaare, nicht freigegebene Monatsanteile sowie die Berichtssperre. Die iOS-Tests zur neuen Entscheidung nach einem Upgrade, Ablehnung, Einzelwahl und zum Widerruf sind im geprüften App-Stand enthalten. Der Test für den Wechsel von Build 23 stellt dessen lokalen Vertrag `usage-v2.` und Beleg `decision-v2` mit synthetischen Daten nach. Der neue Vertrag verwendet einen separaten Speicher und `decision-v3`.

## Freigabenachweis für 1.0 (24)

Das signierte Archiv stammt aus `3301860aa7174a5d8f4ca1f38b9d7542132e2f6f` mit demselben Git-Baum wie der grüne Prüfstand `1c517ddd0965b3a8db45ab08ffebdc0e39cf6085`. Geprüft wurden Signatur, Ziel und Buildbindung, der neue Vertrag im App-Binary, alle vier Datenschutzmanifeste sowie die veröffentlichten deutschen und englischen Hinweise. Der SHA-256-Wert des archivierten App-Binarys ist `78cda4e9f3862718b31c68fac63fff691bee54bf32a19d556c124bd9c0cf6f9b`.

Die temporäre Datenbank prüft beide Leserollen mit 1.0 (23, 24, 25) und 2.0 (24). Nur 1.0 (24) fließt in Tageswerte und Monatssummen ein. Die Prüfung deckt keinen physischen Gerätewechsel und keinen Versand aus einer tatsächlichen TestFlight-Installation ab. Diese Abnahme bleibt getrennt und erfordert freiwillige Zustimmung.
