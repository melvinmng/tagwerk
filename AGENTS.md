# Hinweise für Agenten

Dieses Repository wird oft von mehreren Agenten gleichzeitig auf einem Mac (M4, 16 GB) bearbeitet. Die folgenden Regeln gelten für jede Aufgabe; Details stehen im README.

## Tests: auf GitHub, nicht auf dem Mac

Der Mac ist der Engpass: Lokal lässt `app/test-all.sh` nur eine UI-Teststufe gleichzeitig zu (UI-Sperre in `scripts/test-env.sh`), und schon ein Build lastet ihn stark aus, wenn mehrere Agenten arbeiten. Deshalb:

- **Standard: GitHub Actions** mit `scripts/ci-remote-test.py`, auch für Builds und die schnellen Tests: Branch pushen, dann eine UI-Auswahl starten; `--fast yes` lässt zusätzlich die Paket- und App-Unit-Tests laufen. Getestet wird der gepushte Commit. Kein lokales `xcodebuild`, kein `app/test-all.sh`, kein Simulator.
- **Lokal nur als Ausnahme**, wenn GitHub Actions nicht verfügbar ist oder eine Aufgabe ausdrücklich lokale Läufe verlangt: nur Build (`TAGWERK_BUILD_ONLY=1 app/test-all.sh`), schnelle Tests (`TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`) oder ein kurzer gezielter UI-Test (`TAGWERK_UI_ONLY=Klasse/testMethode app/test-all.sh`).

```
scripts/ci-remote-test.py KlasseUITests                       # eine Klasse, ein Lauf
scripts/ci-remote-test.py KlasseUITests --fast yes            # dazu die Paket- und App-Unit-Tests
scripts/ci-remote-test.py KlasseUITests/testFall --repeat 8   # Wackeltest messen: 8 Läufe, auf bis zu 4 Jobs verteilt
scripts/ci-remote-test.py KlasseUITests --repeat 4 --collect-all   # Audit-Befunde sammeln
scripts/ci-remote-test.py --full                              # alle UI-Tests (je Shard etwa eine Stunde)
scripts/ci-remote-test.py --attach RUN_ID                     # auf einen früher gestarteten Lauf warten
```

- `--repeat` nur zum Messen eines Wackeltests verwenden; sonst ohne `--repeat` (jeder Test läuft einmal). Die macOS-Rechner sind auf fünf gleichzeitige Jobs begrenzt, und Pull Requests brauchen davon vier.
- Exit-Codes: 0 grün, 1 Test oder Job rot, 3 abgelehnt (Branch nicht gepusht, Eingabe ungültig, Serie zu groß), 4 Wartezeit abgelaufen (weiter mit `--attach`), 5 Lauf nicht gefunden, 6 abgebrochen.
- Pull Requests testet die CI ohnehin vollständig (Pflicht-Checks `Tests (fast)` und `Tests (ui)`); ein eigener voller Lauf vor dem PR ist nicht nötig.

## Gemeinsam genutzter Rechner

- Nie Prozesse beenden, die du nicht selbst gestartet hast (kein `pkill xcodebuild`, kein `xcrun simctl shutdown all`, kein Löschen fremder Simulatoren). Andere Agenten nutzen denselben Simulator-Pool.
- Am Ende eigene DerivedData-Ordner löschen und eigene Simulatoren herunterfahren.

## Fehler

Auffällige Fehler werden behoben, auch wenn sie schon vor der eigenen Änderung bestanden. Ein Wackeltest wird nicht nur neu gestartet, sondern mit einer Wiederholungsserie gemessen und die Ursache behoben.
