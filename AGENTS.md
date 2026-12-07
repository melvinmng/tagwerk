# Hinweise für Agenten

Dieses Repository wird oft von mehreren Agenten gleichzeitig auf einem Mac (M4, 16 GB) bearbeitet. Die folgenden Regeln gelten für jede Aufgabe; Details stehen im README.

## Tests: auf GitHub, nicht auf dem Mac

Der Mac ist der Engpass: Lokal lässt `app/test-all.sh` nur eine UI-Teststufe gleichzeitig zu (UI-Sperre in `scripts/test-env.sh`), und schon ein Build lastet ihn stark aus, wenn mehrere Agenten arbeiten. Deshalb:

- **Standard: GitHub Actions** mit `scripts/ci-remote-test.py`, auch für Builds und die schnellen Tests: Branch pushen, dann eine UI-Auswahl starten; `--fast yes` lässt zusätzlich die Paket- und App-Unit-Tests laufen. Getestet wird der gepushte Commit. Kein eigenes `xcodebuild`, kein eigener Aufruf von `app/test-all.sh`, kein eigener Simulator.
- **Automatik `--where auto` (Standard, auch `TAGWERK_CI_WHERE`):** Sind die fünf macOS-Jobs des Repositorys belegt (laufende + wartende Jobs + die Jobs dieses Laufs > 5), führt `ci-remote-test.py` eine kleine Auswahl **selbst auf dem Mac** aus, statt Stunden in der Warteschlange zu stehen, aber nur, solange der Mac Platz hat (Speicherdruck normal, Netzteil, Platz auf der Platte, keine andere UI-Stufe, kein zweiter lokaler Ausweichlauf) und die Schätzung unter 30 Minuten bleibt. Der Lauf nutzt ein eigenes Worktree am gepushten Commit mit niedriger Priorität und räumt es am Ende immer weg. Wird der Mac knapp (Speicherdruck Warnung oder kritisch, oder Swap wächst um mehr als 1,5 GB, jeweils 60 s lang), beendet das Skript nur seine eigenen Prozesse und startet dieselbe Auswahl auf GitHub; die Ausgabe sagt, wo der Test lief und warum er umgezogen ist. `--full`, `--no-wait` und lange Serien laufen nie lokal. Das ist der einzige erlaubte lokale Test, den du nicht selbst startest; `app/test-all.sh` rufst du weiterhin nie direkt auf.
- **GitHub erzwingen:** `--where github` oder `TAGWERK_CI_WHERE=github` (zum Beispiel, wenn der Besitzer den Mac gerade braucht). `--explain` zeigt die Entscheidung und alle Messwerte, ohne etwas zu starten; `--where local` erzwingt lokal (mit Gate, `--ignore-load` hebt nur das Gate vor dem Start auf).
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
- Exit-Codes: 0 grün, 1 Test oder Job rot (auch lokal), 3 abgelehnt (Branch nicht gepusht, Eingabe ungültig, Serie zu groß, `--where local` bei geschlossenem Gate), 4 Wartezeit abgelaufen (weiter mit `--attach`), 5 Lauf nicht gefunden, 6 abgebrochen.
- Pull Requests testet die CI ohnehin vollständig (Pflicht-Checks `Tests (fast)` und `Tests (ui)`); ein eigener voller Lauf vor dem PR ist nicht nötig.

## Gemeinsam genutzter Rechner

- Nie Prozesse beenden, die du nicht selbst gestartet hast (kein `pkill xcodebuild`, kein `xcrun simctl shutdown all`, kein Löschen fremder Simulatoren). Andere Agenten nutzen denselben Simulator-Pool.
- Am Ende eigene DerivedData-Ordner löschen und eigene Simulatoren herunterfahren.

## Fehler

Auffällige Fehler werden behoben, auch wenn sie schon vor der eigenen Änderung bestanden. Ein Wackeltest wird nicht nur neu gestartet, sondern mit einer Wiederholungsserie gemessen und die Ursache behoben.
