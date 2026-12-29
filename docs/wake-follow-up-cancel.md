# Folgealarm abbrechen

Steht ein Folgealarm an, zeigt die Weckerliste unter der Uhrzeit „Schlummern beenden“ oder „Wach-Prüfung abbrechen“. Bei älteren Einträgen ohne Typ heißt die Aktion „Abbrechen“. Klingelt ein regulärer Wecker früher oder zur gleichen Zeit, hat er im Listenkopf Vorrang. Der Folgealarm mit seiner Abbruchaktion bleibt darunter sichtbar, auch bei einer Warnung zum Weckplan.

Der Abbruch entfernt nur diesen Folgealarm aus AlarmKit und dem gespeicherten Zeitplan. Der Wecker, seine Wiederholungen und übersprungene Tage bleiben unverändert. Ist der Alarm bei iOS bereits entfallen, genügt es, den lokalen Eintrag zu entfernen. Scheitert der Abbruch und lässt sich das Fehlen des Alarms nicht bestätigen, bleibt der Eintrag für einen erneuten Versuch erhalten.

Tagwerk speichert den Abbruchwunsch vor dem Aufruf an iOS. Scheitert dieses Speichern, bleibt der Folgealarm aktiv und kann erneut abgebrochen werden. Lehnt iOS den Abbruch ab, bleibt ein weiterhin registrierter Alarm auch nach einem Neustart für einen manuellen Versuch sichtbar. Ein fehlgeschlagener Abruf der Systemliste gilt nicht als Bestätigung des Abbruchs.

Hat iOS den Alarm entfernt, bleibt er auch dann abgebrochen, wenn der abschließende Schreibvorgang fehlschlägt. Tagwerk zeigt den Speicherfehler an. Beim nächsten Abgleich entfernt es den verbliebenen Eintrag, sobald iOS das Fehlen bestätigt. Markierte Folgealarme werden beim Abgleich nicht erneut eingerichtet.
