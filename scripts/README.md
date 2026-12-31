# Tagwerk installieren und erneuern

Die vollständige Einrichtung für neue Nutzer steht in der [Tagwerk-README](../README.md#tagwerk-auf-deinem-iphone-installieren). Dort findest du die Xcode-Installation, die lokale Konfiguration und die Registrierung des LaunchAgents.

## So arbeitet die Erneuerung

- `de.tagwerk.refresh` ruft `refresh-install.sh` beim Anmelden und stündlich auf. Jeder Lauf holt zuerst per `git fetch` den Stand von `origin/main` (ohne Checkout oder Build) und installiert dann in zwei Fällen:
  1. **Profil-Erneuerung:** Es fehlt ein gespeichertes Ablaufdatum oder das Profil hat weniger als drei Tage Restlaufzeit.
  2. **Neuer Commit:** `origin/main` enthält einen Commit, der nicht auf dem iPhone ist. Es gibt keine Begrenzung auf einen Lauf pro Nacht.
- Die Regel für neue Commits (`should_install`): Ist der Commit von `origin/main` schon installiert, passiert nichts. Ist er der zuletzt gescheiterte Commit (`last-failed-commit.<Bundle-ID>`), wartet das Skript, bis sich `origin/main` ändert, statt ihn stündlich erneut zu bauen. Ist der Gerätestand unbekannt (`last-installed` ist `dev` nach `install-dev.sh` oder fehlt), installiert das Skript nur, wenn `origin/main` vom Commit der letzten Refresh-Installation (`last-good-commit`) abweicht. Ein mit `install-dev.sh` installierter Entwicklungsstand bleibt also bis zum nächsten neuen Commit auf `main`, bis zur fälligen Profil-Erneuerung oder bis zu `--force` auf dem iPhone. Ist das Profil fällig, installiert das Skript immer.
- Lastbremse: Liegt die Load Average der letzten 5 Minuten über dem Dreifachen der CPU-Anzahl (`LOAD_SKIP_PER_CPU` im Skript) und ist das Profil nicht fällig, überspringt der Lauf die Installation mit einem Logeintrag; der nächste stündliche Lauf versucht es erneut.
- Ist das Gerät nicht erreichbar oder schlägt der `git fetch` fehl und das Profil ist nicht fällig, beendet sich der Lauf ohne Mitteilung. Der Grund steht einmal pro Phase im Log (`skip-note.<Bundle-ID>` merkt sich den letzten Grund). Mitteilungen gibt es nur kurz vor Ablauf, beim Rückfall und einmal, wenn die Installation eines neuen Commits scheitert.
- Das Skript baut das Scheme `Tagwerk` aus `~/Library/Developer/Tagwerk/src`. Es aktualisiert den dortigen Branch `main` per Fast-forward von `origin`, sobald eine Installation ansteht. Mit `TAGWERK_BRANCH` lässt sich der Branch für einen Skriptaufruf auswählen.
- Team-ID, Geräte-ID, Bundle-ID und gegebenenfalls GitHub-Client-ID kommen aus `~/Library/Application Support/Tagwerk/config`. Vor einem Build zur Profil-Erneuerung legt das Skript zwischengespeicherte Profile für das konfigurierte Team und die konfigurierte Bundle-ID nach `~/Library/Developer/Tagwerk/profiles-aside` beiseite. Gelingt der Build, verwirft es sie; scheitert er, legt es sie zurück, damit `install-dev.sh` weiter signieren kann. Bei einer Installation wegen eines neuen Commits, solange das Profil noch gültig ist, bleibt das zwischengespeicherte Profil unangetastet und das Ablaufdatum unverändert. Es liest das neue Ablaufdatum nach der Installation aus der gebauten App und legt es unter `profile-expiry.<Bundle-ID>` im selben Ordner ab.
- Das Protokoll liegt unter `~/Library/Logs/Tagwerk/refresh.log`. In `build.log` im selben Ordner stehen die Details von Build und Installation. Bei Fehlern mit weniger als zwei Tagen Restlaufzeit versucht das Skript eine macOS-Mitteilung anzuzeigen.

## Erweiterungen, Profile und Rückfall

- Tagwerk teilt eine App-Gruppe mit den Erweiterungen für Widgets, Teilen und Fokus. Jede Erweiterung hat eine eigene App-ID und ein eigenes Profil. Vor dem Build entfernt das Skript die zwischengespeicherten Profile für dieselbe Team-ID und exakt die Bundle-ID der App oder eine ihrer Erweiterungen mit Punkt und Suffix.
- Die iPhone-App enthält `TagwerkWidget` (`<Bundle-ID>.widget`), `TagwerkShare` (`<Bundle-ID>.share`) und `TagwerkFocusMonitor` (`<Bundle-ID>.focusmonitor`) jeweils unter `PlugIns/<Target>.appex`.
- Für `Tagwerk` und `TagwerkFocusMonitor` muss das Team Family Controls unterstützen. Prüfe für beide Targets die Berechtigungen für Family Controls und die App-Gruppe `group.<Bundle-ID>`. Das TestFlight-Skript prüft die signierten Berechtigungen beider Targets im Archiv vor der Übertragung. Die Freigabe zur Distribution ersetzt die Einrichtung der einzelnen Profile nicht.
- Für TestFlight verwendet die Haupt-App `TagwerkCloud.entitlements` mit Family Controls und CloudKit. Vor dem Upload prüft das Skript, ob die Signatur CloudKit enthält und ob Signatur und `TagwerkCloudContainer` auf `iCloud.<Bundle-ID>` verweisen. Die Fokus-Erweiterung benötigt keinen iCloud-Zugriff.
- **Optional, abgeschaltet im Normalfall:** Die Watch-Ziele gehören nur zum Projekt, wenn die lokale Konfiguration `WATCH_ENABLED=1` enthält (`install-config.zsh` setzt dann `TAGWERK_WATCH=1` für XcodeGen, siehe `app/project-watch.yml`). Ohne den Schalter bauen und installieren beide Skripte das iPhone allein; so läuft der stündliche Lauf auch, solange die Signierung der Watch-Ziele in Xcode noch aussteht. `WATCH_DEVICE_ID` ist ein weiterer optionaler Schlüssel der Konfiguration. Einrichtung: README, „Apple Watch“.
- Die Apple-Watch-App `TagwerkWatch` (Bundle-ID `<Bundle-ID>.watchkitapp`, eingebettet unter `Tagwerk.app/Watch/TagwerkWatch.app`) und ihre Komplikationen `TagwerkWatchWidget` (`<Bundle-ID>.watchkitapp.widget`, unter `Watch/TagwerkWatch.app/PlugIns/`) brauchen zwei weitere App-IDs mit derselben App Group `group.<Bundle-ID>` und je ein eigenes Profil. Das Skript behandelt sie wie das Widget (mit `WATCH_ENABLED=1`): Die Profile der drei neuen Bundles gehören zum Beiseitelegen, zum Ablaufdatum (`installed_profile_bundles`) und zur Erkennung von Signierfehlern. Beim ersten Mal muss die Signierung in Xcode einmal für beide Watch-Ziele bestätigt werden (Team und App Group, Uhr per iPhone gekoppelt und im Entwicklermodus), danach läuft die Erneuerung wie bisher. Bis dahin scheitert die Signierung des Builds, und der stündliche Lauf fällt auf den letzten funktionierenden Stand zurück (Exit-Code 4). Das Limit neuer App-IDs je 7 Tage des kostenlosen Kontos gilt auch hier.
- `scripts/install-dev.sh` bringt die Watch-App mit der iOS-App aufs iPhone. Auf die Uhr kommt sie über die Watch-App des iPhones („Apps automatisch installieren“ oder „Verfügbare Apps“ › Installieren). Trägt die lokale Konfiguration mit `WATCH_ENABLED=1` zusätzlich `WATCH_DEVICE_ID` (siehe `xcrun devicectl list devices`), versucht das Skript außerdem eine direkte Installation auf der Uhr. Sie ist optional und lässt das Skript nie scheitern.
- `profile-expiry.<Bundle-ID>` enthält das früheste Ablaufdatum aus App-Profil und allen Extension-Profilen der installierten App. Lässt sich ein vorhandenes Extension-Profil nicht lesen, schreibt das Skript einen Logeintrag und speichert kein neues Ablaufdatum, damit der Wert nicht zu optimistisch ausfällt.
- Fehlt die Apple-ID in Xcode (Build-Log „No Accounts“), meldet das Skript das schon beim ersten Verlängerungsversuch (drei Tage vor Ablauf) mit dem Ablaufdatum, nicht erst zwei Tage vorher, höchstens alle 12 Stunden (Zeitstempel in `account-notice.<Bundle-ID>`). Der Rückfall auf den letzten funktionierenden Commit entfällt dann, weil auch er das Profil nicht verlängern könnte.
- Fehler bei der Signierung der Extension (zum Beispiel zur App Group) gelten wie App-Fehler als Signierfehler (Exit-Code 3).
- Nach jeder erfolgreichen Installation schreibt das Skript den installierten Commit nach `last-good-commit.<Bundle-ID>` und `last-installed.<Bundle-ID>`. `scripts/install-dev.sh` setzt `last-installed.<Bundle-ID>` auf `dev`, weil der Stand des Arbeitsverzeichnisses unbekannt ist. Scheitert Build oder Signierung eines Commits, schreibt das Skript ihn nach `last-failed-commit.<Bundle-ID>`; die nächste erfolgreiche Installation löscht den Merker.
- Scheitern Build oder Signierung des neuen Stands bei fälligem Profil, baut das Skript einmal den Commit aus `last-good-commit`, aber nur wenn `last-installed` diesem Commit entspricht und er vom aktuellen Stand abweicht. Der Build läuft in einem eigenen `git worktree` unter `~/Library/Developer/Tagwerk/fallback` mit eigenem DerivedData-Ordner und eigenem Log (`build-fallback.log`); der Arbeitsbaum von `src` bleibt unverändert und der Worktree wird danach entfernt. Bei Erfolg aktualisiert das Skript das Ablaufdatum aus dem installierten Rückfall-Build, meldet es immer per Mitteilung und im Log und endet mit Exit-Code 4. Scheitert auch der Rückfall, bleibt das Ablaufdatum unverändert und das Skript meldet den ursprünglichen Fehler (Exit-Code 1 oder 3). Fehler bei Git-Update und Geräteinstallation lösen keinen Rückfall aus. Ist das Profil nicht fällig, entfällt der Rückfall: Der letzte funktionierende Stand ist dann ohnehin auf dem iPhone und die Neuinstallation würde nichts ändern.
- Nach dem Git-Update (nur wenn eine Installation ansteht) startet sich das Skript einmal mit der frisch geholten Version neu (`TAGWERK_REEXECED=1` verhindert eine Schleife), damit Änderungen am Skript sofort gelten. Ist die neue Version nicht ausführbar oder syntaktisch fehlerhaft, läuft die bisherige weiter. Der Hintergrund-Klon führt das Skript aus `~/Library/Developer/Tagwerk/src` aus: Eine ältere Version dort holt `origin/main` erst, wenn das Profil fällig ist. Nach dem Merge dieser Änderung einmal `git -C "$HOME/Library/Developer/Tagwerk/src" pull --ff-only` ausführen (oder `refresh-install.sh --force` aufrufen), damit der stündliche Lauf neue Commits sofort erkennt.

## Status prüfen und manuell erneuern

```zsh
cd "$HOME/Library/Developer/Tagwerk/src"
scripts/refresh-install.sh --dry-run
launchctl print "gui/$(id -u)/de.tagwerk.refresh"
tail "$HOME/Library/Logs/Tagwerk/refresh.log"
```

`--dry-run` zeigt Ablaufdatum, Fälligkeit, die Installationsentscheidung (auf Basis des zuletzt geholten `origin/main`, ohne `git fetch`), Load Average und Erreichbarkeit des Geräts an, ohne zu bauen oder zu installieren. `signing identity: present` zeigt ein vorhandenes Apple-Development-Zertifikat an. Ob das konfigurierte Team tatsächlich signieren kann, zeigt der Build.

Sofort neu installieren, zum Beispiel nach einer Änderung der GitHub-Client-ID oder nach Ablauf des Profils (ignoriert Fälligkeit, installierten Commit und den Merker des zuletzt gescheiterten Commits):

```zsh
"$HOME/Library/Developer/Tagwerk/src/scripts/refresh-install.sh" --force
```

`scripts/install-dev.sh` installiert aus dem aktuellen Arbeitsverzeichnis mit derselben lokalen Konfiguration. Der Befehl aktualisiert den gespeicherten Profilablauf des LaunchAgents nicht.

| Meldung | Was du prüfen kannst |
|---|---|
| `device: unreachable` | iPhone entsperren, per USB verbinden und den Gerätestatus in Xcode prüfen. Für WLAN Mac und iPhone in dasselbe Netz bringen und die Kopplung prüfen. |
| `No Accounts` oder `signing failed` | In **Xcode → Settings → Accounts** die Anmeldung prüfen. Kontrolliere die Team-ID in der lokalen Konfiguration. Wenn ein Schlüsselbunddialog offen ist, bestätige den Zugriff für `codesign`. |
| Bundle-ID ist nicht verfügbar | Bei einer Erstinstallation eine eigene ID wählen. Bei einer bestehenden Installation prüfen, ob du noch dasselbe Team und dieselbe App-ID verwendest. |
| Das iPhone meldet das App-Limit | Ein kostenloses Personal Team kann bis zu drei Entwicklungs-Apps pro Gerät installieren. Prüfe, welche deiner anderen Entwicklungs-Apps einen Platz belegt. |
| `build: git update failed` | Internetverbindung und `origin` im Hintergrund-Klon prüfen. Der zu bauende Branch muss sich per Fast-forward aktualisieren lassen. |
| LaunchAgent startet nicht | `launchctl print "gui/$(id -u)/de.tagwerk.refresh"` und `/tmp/de.tagwerk.refresh.err` prüfen. Code 64 weist auf die lokale Konfiguration hin. |

## Profil bei gesperrtem Mac

Vor der Profil-Erneuerung und beim erneuten Signieren nach einem fehlgeschlagenen Versuch mit gespeicherten Profilen prüft das Skript die aktive Sitzung. Ist der Mac gesperrt oder die Sitzung nicht eindeutig erkennbar, versucht der Hintergrunddienst es beim nächsten stündlichen Lauf erneut. Updates mit passenden gespeicherten Profilen sind auch bei gesperrtem Mac möglich. Bei einer fälligen Erneuerung muss der Mac während eines Laufs entsperrt und das iPhone erreichbar sein.

Bei `--dry-run` zeigt `provisioning: deferred` eine gesperrte oder nicht erkennbare Sitzung an. Bei Exit-Code 75 den manuellen Aufruf von `--force` oder `install-dev.sh` nach dem Entsperren wiederholen.

## Apple-ID in Xcode überwachen

Die Profil-Erneuerung braucht eine Apple-ID in **Xcode → Settings → Accounts**. Die Kontenliste in `~/Library/Preferences/com.apple.dt.Xcode.plist` war mehrmals ohne bekannte Ursache leer; die Datei sah danach aus wie nach einem Erststart von Xcode. `xcode-account-watch.sh` soll den Verursacher finden.

- Der LaunchAgent `de.tagwerk.xcode-account-watch` startet das Skript bei jeder Änderung dieser Datei, beim Anmelden und alle 10 Minuten.
- Das Skript zählt die Konten und vergleicht mit dem vorigen Lauf (`xcode-account-count` im Ordner `~/Library/Application Support/Tagwerk`). Solange ein Konto da ist, legt es eine Kopie der Datei als `xcode-prefs-last-good.plist` ab. Diese Kopie dient nur dem Vergleich; das Skript stellt nichts wieder her, weil die Anmeldedaten im Schlüsselbund liegen und eine zurückkopierte Liste sie nicht ersetzt.
- Wird die Liste leer, sichert es unter `~/Library/Logs/Tagwerk/xcode-account-lost-<Zeit>/` die Prozessliste, Zeitstempel und Größe der Datei, beide Dateistände und die Einträge des Systemprotokolls der letzten 20 Minuten zu `cfprefsd`, `defaults`, Xcode und `xcodebuild`. Dazu kommen eine Zeile in `xcode-account.log` und eine macOS-Mitteilung.

Einrichten (aus dem Git-Klon; launchd ersetzt `$HOME` in `WatchPaths` nicht, deshalb setzt `sed` den Pfad ein):

```zsh
sed "s|__HOME__|$HOME|g" scripts/de.tagwerk.xcode-account-watch.plist > "$HOME/Library/LaunchAgents/de.tagwerk.xcode-account-watch.plist"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/de.tagwerk.xcode-account-watch.plist"
```

Entfernen:

```zsh
launchctl bootout "gui/$(id -u)/de.tagwerk.xcode-account-watch"
rm "$HOME/Library/LaunchAgents/de.tagwerk.xcode-account-watch.plist"
```

## Bestehende Installation übernehmen

Falls deine lokale Konfiguration bisher nur `DEVICE_ID` enthält, ergänze `DEVELOPMENT_TEAM` und `TAGWERK_BUNDLE_ID` mit den Werten deiner bestehenden Installation. Wenn du bisher mit der Bundle-ID `com.melvinmng.tagwerk` signiert hast, trage diesen Wert ein, damit iOS die App beim Refresh als Update installiert. Bei einem Wechsel auf eine eigene OAuth App melde dich anschließend in Tagwerk neu bei GitHub an.

`TagwerkSpike` aus Phase 1 ist eine eigene App. Eine Neuinstallation von `Tagwerk` ersetzt den Spike nicht. Entferne ihn auf dem iPhone, wenn du den Entwicklungs-App-Platz freigeben möchtest.

## Hintergrundbetrieb abschalten

```zsh
launchctl bootout "gui/$(id -u)/de.tagwerk.refresh"
rm "$HOME/Library/LaunchAgents/de.tagwerk.refresh.plist"
```

## Exit-Codes des Refresh-Skripts

| Code | Bedeutung |
|---|---|
| 0 | Installation erfolgreich, nichts zu installieren oder Lauf übersprungen (Last, Gerät nicht erreichbar bei nicht fälligem Profil) |
| 1 | Quellcode konnte nicht aktualisiert werden, Projektgenerierung oder Build fehlgeschlagen |
| 2 | iPhone nicht erreichbar oder Installation fehlgeschlagen |
| 3 | Signierung fehlgeschlagen (auch bei der Widget-Extension) |
| 4 | Der neue Stand ließ sich bei fälligem Profil nicht bauen oder signieren; der letzte funktionierende Stand wurde stattdessen neu installiert |
| 64 | Konfiguration oder Skriptargument ungültig |

Entscheidungslogik und lokale Konfiguration testen:

```zsh
zsh scripts/tests/refresh-decisions.zsh
```


## Testdaten im Simulator

Debug-Builds im Simulator legen mit dem Startargument `-TagwerkDemoData` Beispieldaten an (`app/Tagwerk/App/DemoData.swift`): Kalender „Demo Termine“, „Demo Freigabe“, „Demo Uni“ (Deadline-Kalender), Plan-Kalender „Demo Tagwerk“ und die Erinnerungsliste „Demo Aufgaben“ mit wiederkehrenden Erinnerungen. Bei jedem Start mit dem Argument werden genau diese Kalender gelöscht und neu angelegt; die Einrichtung gilt danach als abgeschlossen. Auf einem echten Gerät ist der Code nicht enthalten.

Kalender- und Erinnerungszugriff vorher im Simulator erteilen, dann mit dem Argument starten (z. B. über die T3-Geräte-Tools: `settings permission grant calendar full`, `settings permission grant reminders`, `open local.tagwerk.app --relaunch --launch-args=-TagwerkDemoData`; ohne lokale Konfiguration nutzt der Simulator-Build die Standard-Bundle-ID `local.tagwerk.app`).

## UI-Audits auf Stabilität prüfen

`scripts/stress-audits.sh [--collect] [Wiederholungen] [Testauswahl …]` wiederholt die sechs Audit-Klassen der UI-Tests (Standard, AX5, Rezepte, Rezepte AX5, Abend, Abend AX5) (jede Wiederholung ein eigener Lauf, ohne Wiederholen bei Fehlschlag) und gibt je Test die Zahl der Läufe und Fehlschläge, die gruppierten Fehlermeldungen und die Zahl der Audit-Timeout-Wiederholungen aus. Mit `--collect` schlagen die Audits nicht fehl; stattdessen steht jeder Befund, der nicht auf der Allowlist steht, mit der Zahl der Wiederholungen im Bericht, in denen er auftrat (nicht in jeder Wiederholung = flackernd). Das Skript nimmt dieselbe Sperre wie `app/test-all.sh`: je Arbeitskopie läuft nur ein Testlauf. Ohne künstliche Last: Die Läufe der anderen Arbeitskopien sind die natürliche Last. Ein Audit-Test bricht beim ersten bestätigten Befund nicht mehr ab: Er sammelt die bestätigten Befunde aller Bildschirme, die er erreicht, und meldet sie am Ende des Tests je als eigene Fehlermeldung (`error:`-Zeile mit dem Bildschirm) und als kurze Übersicht „N confirmed audit findings on M screens:“. Ein Lauf nennt also alle Befunde; Navigations- und Bedienfehler beenden den Test weiterhin sofort. Nötig bei Änderungen an den Audits, an `UITestMode`, an `DemoData` oder am Start-Task, nicht vor jedem Merge.

Lange Wiederholungsserien laufen nicht lokal, sondern auf GitHub Actions: `scripts/ci-remote-test.py Klasse[/Test] … --repeat N [--collect | --collect-all]` verteilt die Wiederholungen auf bis zu vier macOS-Jobs und gibt denselben Bericht aus (Regel und Ablauf: README, „Lange Läufe auf GitHub“). Nur wenn die fünf macOS-Jobs von GitHub belegt sind und der Mac Platz hat, führt das Skript eine kleine Auswahl selbst lokal aus (`--where auto`, siehe unten). Der Bericht selbst steht in `scripts/stress-report.py`; `scripts/stress-audits.sh` und die Wiederholungsschleife von `app/test-all.sh` (`TAGWERK_UI_REPEAT`) benutzen ihn gemeinsam.

## String-Kataloge

Die elf `.xcstrings`-Kataloge sind JSON im festen Format `json.dumps(…, ensure_ascii=False, indent=2, sort_keys=True)`: Schlüssel auf jeder Ebene nach Codepunkt sortiert, leere Objekte als `{}`. Je Datei unterscheiden sich nur der Trenner nach dem Schlüssel (`": "` oder `" : "`) und das Zeilenende am Dateiende. `scripts/catalog_format.py` erkennt das und schreibt Kataloge in genau dem Stil der Datei, sodass sich nur die Zeilen der geänderten Einträge ändern.

- `scripts/sync-strings.sh [--check] [--no-build]` gleicht die Kataloge mit dem Quelltext ab. `xcstringstool` schreibt nur in eine Kopie, übernommen wird der Inhalt im Stil des Katalogs; ohne inhaltliche Änderung bleibt die Datei unberührt.
- `scripts/apply-translations.py` schreibt Übersetzungen aus `scripts/translations/en.json` ebenso im Stil der Datei.
- `scripts/check-strings.py` (Stufe „string catalogs“ von `app/test-all.sh`) meldet einen Katalog, der nicht im Repository-Format steht, mit der ersten abweichenden Zeile. Das passiert zum Beispiel, wenn ein Eintrag von Hand an der falschen Stelle eingefügt wurde oder Xcode die Datei in der Oberfläche neu geschrieben hat; `scripts/sync-strings.sh` stellt das Format wieder her.
- `scripts/check-colors.py` (ebenfalls Stufe „string catalogs“) schlägt fehl, wenn im App-Target `.foregroundStyle(.secondary)`, `Color.secondary` oder `.red`, `.orange`, `.green`, `.purple` auf einem `Text(` oder `Label(` als Schriftfarbe steht; Text nutzt die Töne aus `Common/TextTones.swift` (`.secondaryText`, `.redText`, …). Eine Zeile mit `// system-colour: <Grund>` ist ausgenommen. `--report` zählt nur. Test: `scripts/tests/test_check_colors.py`.
- `scripts/merge-xcstrings.py` ist der Git-Merge-Treiber für die String Catalogs und `scripts/translations/en.json` (schlüsselweiser Drei-Wege-Merge im Format der Datei); `scripts/setup-git-merge-drivers.sh` trägt ihn in die lokale Git-Konfiguration ein (einmal je Klon, wiederholbar, `--unset` entfernt ihn). Details im Abschnitt „Merge-Treiber“ der [README](../README.md). Test: `scripts/tests/test_merge_xcstrings.py` (braucht `git` und `zsh`).
- `scripts/ui-hang-sampler.py` und `scripts/ui-test-log.py` gehören zur UI-Stufe von `app/test-all.sh`: der erste schreibt bei einem Hänger der App ein `sample` des Prozesses nach `hang-*.txt` im Log-Ordner, der zweite liest fehlgeschlagene und wiederholte UI-Tests aus den Logs (Grundlage der gezielten Wiederholung). Tests: `scripts/tests/test_ui_hang_sampler.py`, `scripts/tests/test-all-ui-selection.zsh`, `scripts/tests/test-all-ui-retry.zsh`.
- `scripts/ui-watchdog.py` startet jeden `xcodebuild`-Aufruf von `app/test-all.sh`, folgt dessen Log und zeigt den Testfortschritt (`Test Case … started/passed/failed`) und alle 300 s eine Herzschlag-Zeile. Wenn keine neuen Logdaten vorliegen, wartet der Watchdog höchstens bis zur nächsten Prüfung (`--poll`, standardmäßig 1 s). Ein eigener Thread wartet blockierend auf das Prozessende und weckt den Watchdog dann sofort. Dieser liest die restlichen Logdaten einschließlich einer letzten Zeile ohne Zeilenumbruch und gibt den Exitcode des Befehls zurück (bei einem Signal 128 plus Signalnummer). Bleibt das Log stumm (`--silence`, in `test-all.sh` `TAGWERK_UI_SILENCE_SECONDS` 600 s bzw. `TAGWERK_STAGE_SILENCE_SECONDS` 900 s) oder dauert der Aufruf zu lange (`--max-seconds`), schreibt er Diagnosen nach `<Log-Ordner>/watchdog-<Phase>-<Zeit>/` (`summary.txt`, `ps.txt`, `simctl-booted.txt`, `sample-*.txt` von App, UI-Test-Runner, xcodebuild und testmanagerd, `simulator-log.txt` der letzten 10 Minuten), beendet die Prozessgruppe samt Nachkommen (TERM, nach `--grace` KILL), fährt mit `--shutdown-simulator` den Simulator herunter und endet mit Status 124. `scripts/test-env.sh` begrenzt außerdem `simctl boot`, `simctl bootstatus -b` (`TAGWERK_BOOT_TIMEOUT_SECONDS`, 600 s), das Auslesen der Bundle-ID (180 s) und die Berechtigungen (240 s) und zeigt die Ausgabe. Die Laufzeitlimits (`--max-seconds`) sind in `test-all.sh` ohne Umgebungsvariable aus; die Stille-Limits gelten immer. Tests: `scripts/tests/test_ui_watchdog.py` (Attrappen, die stumm bleiben oder endlos schreiben), `scripts/tests/test-all-watchdog.zsh` (der Ablauf in `test-all.sh`: Meldung, Diagnoseordner, keine Wiederholung). Es beendet den Lauf auch früh, wenn `TAGWERK_UI_QUERY_TIMEOUT_STREAK` (3) Tests nacheinander mit „Timed out while evaluating UI query“ scheitern und dazwischen keiner besteht (Simulator oder App antworten nicht mehr), und schreibt in die Diagnose `host.txt` (Last, Speicher, Swap, die rechenintensivsten Prozesse); die Herzschlag-Zeile nennt Last und Swap des Hosts.
- Vor einem Sammel-PR im Repository-Stamm `scripts/preflight-test-inventories.py` ausführen. Der lokale Aufruf prüft in wenigen Sekunden alle UI-Testklassen einschließlich der Nightly-Klassen auf fehlende Einträge in `app/TagwerkUITests/ui-test-durations.txt` und vergleicht GitHubKit-Funktionen und Testverweise mit dem [Remote-Katalog](../docs/superpowers/specs/2026-12-26-remote-verifikation.md). Beide Prüfungen laufen auch bei Fehlern. Exit-Code 0 bedeutet, dass beide bestanden wurden, 1 meldet mindestens einen Fehler. Benötigt nur Python 3, startet weder Build noch Simulator und führt die referenzierten App- und UI-Tests nicht aus.
- `scripts/ui-test-shards.py` verteilt die UI-Testklassen (aus den Quellen von `app/TagwerkUITests`) nach den gemessenen Dauern in `app/TagwerkUITests/ui-test-durations.txt` auf Shards (`TAGWERK_UI_SHARD=I/N` in `app/test-all.sh`; `scripts/ui-test-shards.py plan 5 --set pr` zeigt die Aufteilung und die Summen). Nur beim PR-Plan mit fünf Shards berücksichtigt die Verteilung den späteren Start von Shard 5 nach Skripttests und Fast. Eine Klasse ohne Eintrag bekommt das mittlere Gewicht und wird gemeldet. Der letzte Shard läuft als Rest der anderen (`others`, in `test-all.sh` als `-skip-testing`), damit eine Klasse, die der Quelltext-Scan nicht erkennt, trotzdem läuft. Test: `scripts/tests/test_ui_test_shards.py` (jede Klasse in genau einem Shard, Ausgewogenheit der echten Aufteilung, jede Klasse hat eine Dauer).
- `scripts/ci-changes.py` entscheidet im Job `Changes` des Workflows aus den geänderten Dateien, ob `Fast tests`, die `UI shard`-Jobs und `Script tests` laufen (nur Doku: nichts; Skripte der String-Catalog-Stufe: ohne UI; übrige Skripte: nur Skript-Tests; unbekannte Pfade: alles). Test: `scripts/tests/test_ci_changes.py`, darunter die Prüfung, dass jedes von `test-all.sh`, `test-env.sh`, `sync-strings.sh` und dem Workflow aufgerufene Skript in den Listen steht.
- `scripts/ci-dispatch-plan.py` prüft im Job `Changes` die Eingaben eines manuellen Laufs (Auswahl gegen die Testquellen, Wiederholungen gegen das Zeitbudget eines Jobs) und plant die Aufteilung (`plan`) bzw. die Wiederholungen eines Jobs (`slice`); `scripts/ci-remote-test.py` ruft dieselbe Prüfung vor dem Dispatch lokal auf. Lesende `gh`-Aufrufe von `scripts/ci-remote-test.py` (Laufliste, Abfrage des Laufs, Logs) wiederholt das Skript bei vorübergehenden Fehlern (HTTP 5xx, abgebrochene Verbindung, Zeitüberschreitung) bis zu fünfmal nach 2, 5, 12, 20 und 30 s; ein Lauf, den GitHub bis zu zehn Minuten nicht beantwortet, wird weiter abgefragt, danach endet das Warten mit Exit-Code 4 und dem Hinweis auf `--attach`. Fehler des Clients (404, 401, 403) melden sich sofort; der Dispatch wird nie wiederholt. Tests: `scripts/tests/test_ci_dispatch_plan.py`, `test_ci_remote_test.py`.
- `scripts/ci-shard-gate.py` prüft für `Tests (ui)` über die Jobs-API jeden erwarteten Shard anhand seines vollständigen Namens und verlangt genau einen abgeschlossenen Erfolg je Nummer. Der PR-Check scheitert auch bei dauerhaft fehlender API-Antwort. Nur außerhalb von PRs erlaubt `--allow-listing-error` in diesem Fall das Matrixergebnis. Tests in `scripts/tests/test_ci_shard_gate.py` und `scripts/tests/test_ci_workflow.py` prüfen die Auswertung, den Plan und beide Pflicht-Checks ohne Runner.
- `scripts/ci_local_fallback.py` ist der lokale Ausweichlauf von `scripts/ci-remote-test.py` (`--where auto|github|local`, `--explain`, `--ignore-load`): Es liest die Belegung der fünf macOS-Jobs von GitHub (laufende und wartende Jobs aller offenen Läufe mit dem Label `xcode-27`), misst den Mac (Speicherdruck `kern.memorystatus_vm_pressure_level`, Swap, Lastdurchschnitt, Netzteil, freien Platz, UI-Sperre, Sperre des Ausweichlaufs) und entscheidet daraus. Ein lokaler Lauf erzeugt ein Worktree am gepushten Commit unter `~/Library/Developer/Tagwerk/local-ci/<Token>`, startet `app/test-all.sh` mit den Eingaben des Workflows (in eigener Prozessgruppe, mit `taskpolicy -c utility`, ohne auf Sperren zu warten), prüft alle 15 s den Speicherdruck und das Swap-Wachstum, beendet bei 60 s Dauerbelastung nur die eigenen Prozesse und gibt den Lauf an GitHub weiter; Worktree und DerivedData verschwinden in jedem Fall, die Logs bleiben sieben Tage unter `~/Library/Developer/Tagwerk/local-ci-logs/<Token>` (darin `gate-samples.txt` mit den Messungen und `priority-snapshot.txt`). Alle Schwellen sind Umgebungsvariablen `TAGWERK_CI_*` (Liste: README, „Lange Läufe auf GitHub“); `TAGWERK_CI_TEST_GATE=open;close-on=TEXT` ersetzt die Messung durch Testwerte, um den Umzug auf einem gesunden Mac zu zeigen. Tests: `scripts/tests/test_ci_local_fallback.py` (Entscheidung, Gate, Parser, Lauf mit Attrappen) und `test_ci_remote_test.py`.
- `scripts/stress-report.py` bildet den Bericht einer Wiederholungsserie aus `iteration-<n>.log` (und `collect-<n>.txt`); Test: `scripts/tests/test_stress_report.py`.
- `scripts/ci-collect-artifacts.sh` (nur CI) beendet nach einem Zeitlimit oder Abbruch die zurückgelassenen Testprozesse und packt Logs und Ergebnisbündel in ein `tar.gz` für den Artefakt-Upload; außerhalb von GitHub Actions beendet es ohne `--force` nichts. Test: `scripts/tests/ci-collect-artifacts.zsh`.
- `scripts/run-script-tests.sh` führt alle Tests unter `scripts/tests` aus (Python-Unit-Tests und jedes `*.zsh`, rund eine Minute, ohne Build und Simulator); es ist die Prüfung für Änderungen unter `scripts/` und an `app/test-all.sh` und läuft in CI als Job `Script tests`.
- Tests: `scripts/run-script-tests.sh` führt alles aus; einzeln `/usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' -v` und `zsh scripts/tests/<Name>.zsh` (z. B. `sync-strings-format.zsh`, braucht `xcrun xcstringstool`; keiner braucht einen Build oder Simulator).

## TestFlight-Upload auf dem Mac

Im Tagwerk-Checkout mit entsperrter Sitzung, Xcode-Anmeldung, XcodeGen und der lokalen iPhone-Konfiguration einschließlich GitHub-Client-ID ausführen.

Für interne und externe Testgruppen genügt derselbe reguläre Build. `--check`, `--dry-run`, `--upload` und `--auto` ignorieren den lokalen Jira-Anmeldedienst. Vor jedem Export prüft das Skript die signierte App, auch wenn es ein pausiertes Archiv fortsetzt. `JiraOAuthOrigin` muss fehlen oder eine leere Zeichenfolge sein. Bei einem abgelehnten Archiv nach Klärung der Ursache mit `--upload` neu archivieren. Auf dem iPhone lässt sich der Dienst unter **Einstellungen → Remote · Jira → Jira-Anmeldung einrichten** wählen.

- `scripts/testflight-release.zsh --check` holt den aktuellen Commit von origin/main, erzeugt ein isoliertes Projekt und prüft die Release-Voraussetzungen ohne Build oder Upload.
- `scripts/testflight-release.zsh --upload` zeigt Commit, Team und Buildnummer an. Erst die Eingabe von `UPLOAD` startet Archivierung, Signaturprüfung und Übertragung an App Store Connect. App Store Connect verteilt verarbeitete Xcode-Builds automatisch an „Tagwerk intern“. Externe Gruppen bleiben manuell. Das Skript reicht keine Version zur Prüfung ein.
- `scripts/testflight-release.zsh --upload-jira-internal` erstellt ausschließlich einen [internen TestFlight-Build](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) für die [Jira-Anmeldung](../services/jira-oauth/README.md). Prüfe zuerst die Registrierung und CI. Setze `JIRA_TESTED_MAIN` auf die vollständige geprüfte Commit-ID von `origin/main` und übergib `JIRA_ORIGIN`, `JIRA_ISSUE_ACCESS` und `JIRA_BOARD_ACCESS` wie beim Diensttest. Der Aufruf benötigt Node.js ab 22. Das Skript prüft die HTTPS-Routen und Scopes vor und nach dem Archivieren sowie die Adresse in der signierten App. Bei einer Abweichung gibt es keinen Upload. Das reguläre Installationsprofil und die automatische Verteilung bleiben unverändert. Bestätige die interne Verfügbarkeit nach der Verarbeitung in TestFlight.
- Änderungen außerhalb von origin/main bleiben unberücksichtigt. Den erfolgreichen Merge und die CI vor dem Start prüfen. Die Watch bleibt ausgeschlossen.
- Archive, Protokolle und der lokale Zähler liegen unter `~/Library/Developer/Tagwerk/TestFlight`. Der erste Vorschlag ist Build 3. Auch abgebrochene Archivierungen können Nummern verbrauchen. Bei anderen Uploads vor dem Start die höchste verwendete Nummer in `last-build` nachtragen. Keine parallelen Uploads von anderen Geräten starten.
- Bei gesperrter oder unbekannter Sitzung startet kein Xcode-Schritt. Ein laufender Schritt wird nicht abgebrochen. Bei Übertragungsfehlern zuerst den Verarbeitungsstand bei Apple prüfen.

### Automatische interne Builds

Der Benutzer-Dienst prüft alle fünf Minuten bei entsperrter Sitzung den geschützten Branch `origin/main`. Er fasst mehrere Änderungen zum aktuellen Stand zusammen. App, Widget, Share Extension, Paketquellen, Paketmanifeste, Farbressourcen und Projektkonfiguration zählen. Reine Test-, Website- und Dokumentationsänderungen lösen keinen Upload aus. Die Automatik setzt die Merge-Prüfungen des geschützten Branches voraus. Es gibt keinen zeitgesteuerten Erneuerungsbuild.

- In App Store Connect die automatische Xcode-Verteilung nur für „Tagwerk intern“ aktivieren. Reguläre Uploads bleiben später manuell extern freigebbar.
- Vor Änderungen an Verschlüsselung oder Abhängigkeiten die Exportangaben erneut prüfen. Der Release setzt bei fehlender Angabe für die bisherige Systemverschlüsselung `ITSAppUsesNonExemptEncryption` auf `false`. Eine explizite Angabe im Projekt hat Vorrang.
- Erstinstallation mit `scripts/install-testflight-agent.zsh <Commit>`. Die vollständige SHA muss dem bereits hochgeladenen App-Stand entsprechen. Der Zähler startet bei 2. Vor der Installation für einen höheren Stand `last-build` setzen.
- `root="$HOME/Library/Developer/Tagwerk/TestFlight"` enthält das isolierte Git-Repository, die installierten Skripte und `automation.log`. Mit `(cd "$root/repository.git" && "$root/automation/testflight-release.zsh" --dry-run)` den lokalen Vergleich ohne Netzwerk oder Xcode prüfen.
- Status mit `launchctl print gui/$(id -u)/de.tagwerk.testflight`. Exit 75 bedeutet, dass die Sitzung derzeit keine Signierung zulässt. Ein fertiges Archiv für denselben Commit wird beim nächsten Lauf erneut geprüft und weiterverwendet.
- Zum Pausieren nach Ende eines laufenden Uploads `launchctl bootout gui/$(id -u)/de.tagwerk.testflight` ausführen. Zum Fortsetzen `launchctl bootstrap gui/$(id -u) "$HOME/Library/LaunchAgents/de.tagwerk.testflight.plist"` verwenden. Zum Aktualisieren im entladenen Zustand das Installationsskript erneut ausführen. Die gespeicherte Basis bleibt erhalten.
- Bei `upload-pending` zuerst die darin vermerkte Nummer und `Build-N/upload.log` mit Apple abgleichen. Ist der Upload bestätigt, den Inhalt von `Build-N/commit` als `last-uploaded` übernehmen. Nur bei eindeutigem Ergebnis die Sperrdatei entfernen. Nach einem fehlgeschlagenen Archiv oder abgelehnten Upload die Ursache klären und bei Bedarf manuell mit neuer Nummer starten.
