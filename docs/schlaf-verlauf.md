# Schlafzeit im Verlauf kürzen

Öffne **Wecker → Schlaf & Geräusche → Verlauf** und tippe beim abgeschlossenen Eintrag auf **Schlafzeit kürzen**. Wähle das Datum und die Uhrzeit des neuen Endes. Bei einer Messung von 23:00 bis 08:00 Uhr ergibt 06:00 Uhr am Folgetag sieben Stunden Schlafzeit. Für 23:30 Uhr am Starttag wähle auch das frühere Datum.

**Sichern** ist nur möglich, wenn das neue Ende nach dem Beginn und vor dem bisherigen Ende liegt. Prüfe vorher die angezeigte Dauer. **Abbrechen** verwirft die Änderung. Bei Messungen unter zwei Minuten lässt sich das Ende sekundengenau verschieben, sofern mehr als eine Sekunde aufgezeichnet wurde.

Direkt nach dem Sichern erscheint **Schlafzeit gekürzt**. Tippe auf **Rückgängig**, um das vorherige Ende wiederherzustellen. Das funktioniert nur, solange der Hinweis sichtbar und der Eintrag unverändert ist. Bei mehreren Kürzungen kannst du nur die letzte zurücknehmen.

Die Zahl möglicher Schnarchphasen gilt für die gesamte ursprüngliche Aufzeichnung. Es sind keine Zeitpunkte der einzelnen Phasen gespeichert. Eine laufende Messung und geplante Wecker bleiben unverändert.

## Speicherort und Wiederherstellung

Beim ersten Start nach dem Update übernimmt Tagwerk den bisherigen Verlauf in die lokale Datenbank. Die alten Einträge bleiben bis zur erfolgreichen Übernahme erhalten. Bei einem Fehler kannst du unter **Wecker → Schlaf & Geräusche** auf **Erneut versuchen** tippen. Enthält der Verlauf unlesbare Daten oder verschiedene Fassungen mit derselben Kennung, bleibt die Übernahme angehalten. Verschlüsselte Sicherungen und der iCloud-Abgleich warten auf einen vollständigen Verlauf.

Der private iCloud-Abgleich überträgt abgeschlossene Messungen aus Tagwerk samt Änderungen und Löschungen. Dazu gehören Beginn, Ende, die gegebenenfalls ermittelte Anzahl möglicher Schnarchphasen und bei neuen Messungen die Zeitzone beim Beenden. Eine laufende Messung bleibt auf diesem Gerät. Es werden keine Tonaufnahmen gespeichert.

Eine verschlüsselte Dateisicherung mit Schlafverlauf ersetzt beim Wiederherstellen den bisherigen Verlauf. Das gilt auch für einen leeren Verlauf. Ältere Dateien ohne diesen Bereich und unverschlüsselte Dateien lassen den Verlauf auf dem Gerät unverändert. Soll die Sicherheitskopie vor dem Ersetzen den bisherigen Verlauf enthalten, aktiviere vorher die Verschlüsselung.

## Zeitliche Zuordnung

Die Dauer ergibt sich aus der verstrichenen Zeit. Bei einer Zeitumstellung kann sie um eine Stunde von der Differenz der angezeigten Uhrzeiten abweichen. Ältere Einträge enthalten keine Zeitzone. Tagwerk übernimmt ihre Zeitpunkte unverändert.

## Wochenrückblick

Unter **Erfassen → Wochenrückblick → Schlaf** zeigt Tagwerk das Tagesmittel und die Zahl der erfassten Tage. Der Abschnitt erscheint bei aktivem Weckermodul, sobald Messungen oder Hinweise zur Datenverfügbarkeit vorliegen.

- **Im Bett** umfasst die Zeit des Tagwerk-Timers und gegebenenfalls Bettzeiten aus Health. Der Timer kann nicht feststellen, wann du eingeschlafen bist.
- **Geschlafen** umfasst die in Health als Schlaf gespeicherten Zeiten einschließlich Kern-, Tief- und REM-Schlaf. Überschneidungen innerhalb einer Zeile zählen einmal. Als wach markierte Zeit wird vom Schlaf abgezogen. Beide Zeilen können dieselben Minuten beschreiben und werden getrennt ausgewertet.
- Für die **Regelmäßigkeit** zählt die Endzeit der längsten Aufzeichnung pro Tag. Unterbrechungen von höchstens 90 Minuten verbinden Schlafabschnitte für diese Zuordnung. Die Unterbrechung zählt nicht zur Dauer. Die 90 Minuten sind eine Auswertungsregel. Ein Nickerchen erhöht die Tagesdauer, verschiebt aber die Endzeit der längeren Nacht nicht.
- Die mittlere Abweichung ist der Durchschnitt der kürzeren Uhrzeitabstände zwischen aufeinanderfolgenden erfassten Kalendertagen. Zwischen 23:55 und 00:05 liegen so zehn Minuten. Tage ohne Messung bleiben offen. Ohne benachbarte Tage entfällt die Kennzahl.

Jede abgeschlossene Aufzeichnung zählt mit ihrer gesamten Dauer am Aufwachtag. Maßgeblich ist der Kalender des Rückblicks von Montag 00:00 bis zum nächsten Montag 00:00, wobei das Ende ausgeschlossen ist. Für die Regelmäßigkeit verwendet Tagwerk die jeweilige Zeitzone beim Aufwachen, soweit sie gespeichert ist, sonst die des Rückblicks. Für die Zusammenführung über die Wochengrenzen hinweg werden die beiden angrenzenden Kalendertage mit abgefragt. Bei ungewöhnlich langen, über mehrere Tage verteilten Schlafphasen kann die Zuordnung unvollständig sein.

## Apple Health

Unter **Wecker → Schlaf & Geräusche → Apple Health** entscheidest du getrennt über zwei anfangs ausgeschaltete Schalter. Die allgemeine Health-Verbindung umfasst keinen Schlaf.

- **Schlaf aus Health lesen** berücksichtigt auch Aufzeichnungen der Apple Watch, sobald sie auf dem iPhone in Health verfügbar sind. Der Schalter zeigt deine Auswahl in Tagwerk. iOS unterscheidet beim Lesen für die App nicht zwischen fehlender Freigabe und fehlenden Messungen. Nach der Rückkehr aus Health lädt der Rückblick erneut. Bei einem Fehler bleiben lokale Zeiten sichtbar.
- **Neue Bettzeiten in Health sichern** überträgt ab der Freigabe nur auf diesem Gerät beendete Timer als Bettzeit. Kürzen, Löschen und Rückgängig aktualisieren die zugehörigen Einträge, solange der Schalter aktiv bleibt. Weder Schnarchzahlen noch Ton, frühere Nächte oder Messungen anderer Quellen werden exportiert. Es gibt keinen nachträglichen Export aus einer Sicherung oder von einem anderen Gerät.
- Beim Ausschalten oder erkannten Entzug des Schreibzugriffs verwirft Tagwerk ausstehende Änderungen. Schon an Health übergebene Einträge bleiben dort. Nach erneutem Einschalten beginnt der Abgleich mit neuen Timern. Das Deaktivieren des Weckermoduls schaltet beide Optionen aus. Systemfreigaben verwaltest du in Health unter deinem Profil bei den Apps.

Die Schalter und der Stand eigener Exporte bleiben in den lokalen App-Einstellungen. Zu jedem Export speichert Tagwerk eine Kennung, eine Versionsnummer, den Bearbeitungsstand und einen Prüfwert für die lokal bestätigte Bettzeit. Die Warteschlange enthält weder Uhrzeiten noch die Zeitzone selbst. Wiederholungen verwenden dieselbe Kennung und Version.

Ändert sich nach einer Wiederherstellung oder einem iCloud-Abgleich die Bettzeit oder die Zeitzone unter derselben Kennung, verwirft Tagwerk den ausstehenden Export. Taucht eine gelöschte Nacht vor dem Abgleich wieder im Verlauf auf, entfällt der Löschauftrag an Health. Auch eine spätere Kürzung dieses importierten Eintrags aktiviert den Export nicht wieder. Ältere Warteschlangeneinträge ohne Prüfwert werden beim Update verworfen.

Die lokale Datenbank und das Dateiformat des Schlafverlaufs bleiben unverändert. Messungen aus Health werden nur für den Rückblick im Arbeitsspeicher ausgewertet. Sie gelangen weder in Tagwerks privaten iCloud-Abgleich noch in Dateisicherungen oder Statusentwürfe.

## Auf dem iPhone prüfen

- Kürze einen Eintrag über Mitternacht und starte die App neu. Vergleiche Ende, Dauer, Balken und gegebenenfalls die Schnarchzahl mit dem gespeicherten Stand.
- Kürze eine Nacht zweimal und tippe auf **Rückgängig**. Prüfe, dass das Ende nach der ersten Kürzung auch nach einem Neustart erhalten bleibt.
- Starte eine neue Messung und kürze einen älteren Eintrag. Prüfe, dass der Timer weiterläuft und die nächste Weckzeit gleich bleibt.

### Noch am Gerät zu prüfen

Die Tests mit simulierten Daten decken die Systemdialoge, das Verhalten von Health bei gesperrtem iPhone und die Übertragung von der Apple Watch nicht ab. Verwende für die Geräteprüfung ein separates Testgerät mit synthetischen Einträgen und erteile die jeweilige Freigabe nur für den betreffenden Prüfschritt.

1. Prüfe bei einer neuen Installation und nach dem allgemeinen Verbinden von Health, dass keine Schlaffreigabe erscheint. Fordere Lesen und Schreiben einzeln an. Lehne jeweils ab und prüfe den Hinweis sowie den lokalen Verlauf.
2. Vergleiche bei reiner Lesefreigabe eine Nacht über Sonntag und Montag mit überlappenden Quellen und Wachzeiten. Prüfe die Tageszuordnung vor und nach der Watch-Synchronisierung sowie nach einem Zeitzonenwechsel.
3. Beende bei reiner Schreibfreigabe einen Timer, auch über den Wecker bei gesperrtem Gerät. Prüfe nach Entsperren, Wiederholung, Kürzung und Rücknahme in Health, dass genau ein eigener Eintrag mit den richtigen Grenzen verbleibt. Lösche ihn in Tagwerk und prüfe, dass andere Quellen erhalten bleiben.
4. Entziehe die Freigaben in Health, während die App im Hintergrund ist. Im Rückblick dürfen zuvor geladene fremde Zeiten nicht stehen bleiben. Prüfe nach dem nächsten Stopp, dass die lokale Messung erhalten ist und weitere Schreibversuche ausbleiben.
5. Prüfe auf Deutsch und Englisch mit größter Schrift und VoiceOver die Schalterzustände, Beschriftungen, Tagesmittel, Anzahl der Tage, Regelmäßigkeit und die Hinweise bei fehlenden Werten.
