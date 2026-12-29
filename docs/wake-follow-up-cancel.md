# Folgealarm abbrechen

Steht ein Folgealarm an, zeigt die Weckerliste unter der Uhrzeit „Schlummern beenden“ oder „Wach-Prüfung abbrechen“. Bei älteren Einträgen ohne Typ heißt die Aktion „Abbrechen“. Klingelt ein regulärer Wecker früher oder zur gleichen Zeit, hat er im Listenkopf Vorrang. Der Folgealarm mit seiner Abbruchaktion bleibt darunter sichtbar, auch bei einer Warnung zum Weckplan.

Der Abbruch entfernt nur diesen Folgealarm aus AlarmKit und dem gespeicherten Zeitplan. Der Wecker, seine Wiederholungen und übersprungene Tage bleiben unverändert. Ist der Alarm bei iOS bereits entfallen, genügt es, den lokalen Eintrag zu entfernen. Scheitert der Abbruch und lässt sich das Fehlen des Alarms nicht bestätigen, bleibt der Eintrag für einen erneuten Versuch erhalten.
