# Privater Telemetriedienst

Der [Betrieb auf dem Pi](PILOT.md) verwendet einen eigenen Startweg, einen dedizierten HTTPS-Eingang vor einem Unix-Socket, ein verschlüsseltes Datenbankvolume und die reguläre App mit gesonderter Buildfreigabe. Die folgenden Startbefehle gelten ausschließlich für synthetische Tests.

Dieser Ordner ist unabhängig von der öffentlichen Website. Er enthält eine Testumgebung für synthetische Daten. Es gibt keinen öffentlichen Port, keine automatisch eingerichtete Freigabe und keinen Versand an GitHub, E-Mail, Messenger oder einen Analysedienst. [Datenvertrag, Kennzahlen, Einwilligung und Abnahme](../../docs/telemetry.md)

## Schnellprüfung ohne dauerhaft laufenden Dienst

Für den vollständigen Containertest sind eine lokale Docker-Engine ab Version 28, Docker Compose v2 mit BuildKit, Python ab 3.12 und OpenSSL 3 erforderlich. Auf dem Pi ein 64-Bit-System verwenden. Aus dem Repository heraus ausführen.

```sh
cd services/telemetry
python3 smoke.py
```

[smoke.py](smoke.py) erzeugt ein eigenes Compose-Projekt mit zufälligem Namen, Testschlüsseln, Zertifikat, privaten Loopback-Ports und einem leeren Datenbankvolume. Das Skript verwendet keine vorhandenen Zugangsdaten. Es prüft die Trennung von Upload und Anzeige, die Anmeldung, die zunächst gesperrte Auswertung und die tatsächliche Weiterleitung über TLS. Das [gemeinsame Swift-Beispiel](../../app/Packages/TagwerkTelemetry/Tests/TagwerkTelemetryTests/Fixtures/usage.json) wird absichtlich wiederholt. Zehn unterschiedliche synthetische Sitzungen mit je zwei Ereignissen ergeben genau 20 gespeicherte Ereignisse. Nur in dieser isolierten Datenbank verschiebt der Test den Eingangstag, prüft den Bericht und erzwingt die Ablauffrist. Der Test entfernt seine Container, Volumes, eigenen Image-Tags und temporären Schlüssel am Ende.

Bei einem harten Abbruch zunächst mit `docker compose ls` den vom Skript ausgegebenen Namen kontrollieren. Für die Bereinigung nur das abgebrochene **Testprojekt** mit seinem konkreten Namen auswählen. Niemals pauschal Volumes löschen oder ein fremdes Projekt stoppen.

## Docker Compose im privaten Testnetz

Die [Compose-Datei](compose.yaml) veröffentlicht ausschließlich `127.0.0.1:8443` und `127.0.0.1:9443`. Die Loopback-Bindung ist bei älteren Docker-Engines allein kein verlässlicher Schutz vor Nachbarhosts. Siehe [Docker zur Portfreigabe](https://docs.docker.com/engine/network/port-publishing/). Auch am Host die Firewall kontrollieren. Kein Portforwarding im Router, kein öffentlicher Tunnel, kein öffentlicher Reverse Proxy. Für einen fremden Rechner nur ein privates Netz mit Zugriffsregeln, beispielsweise Tailscale, und einen authentisierten SSH-Tunnel verwenden.

Das folgende Beispiel startet eine neue **synthetische** Umgebung. Es setzt einen Linux-Host mit installiertem Docker und lokalem Socket voraus. Keine produktiven Datenbanken oder vorhandenen Schlüsselverzeichnisse verwenden. Die Kommandos gelten im Verzeichnis `services/telemetry`.

```sh
./init-test-secrets.sh
export RELEASES='1.0:1:v2,1.0:42,1.0:43:v2'
export RELEASE_AGGREGATES=held
docker compose config --quiet
docker compose build ingest report
docker compose up --no-build -d
docker compose ps
docker compose exec -T watchdog python -m telemetry.watchdog --check
```

* [init-test-secrets.sh](init-test-secrets.sh) legt sechs unabhängige Zufallswerte und ein 14 Tage gültiges lokales Zertifikat für localhost, 127.0.0.1 und den internen Namen edge an. Ein bestehender Ordner wird nicht überschrieben. Das übergeordnete Verzeichnis hat Modus 0700. Die Dateien sind innerhalb des Verzeichnisses nur lesbar, damit die einzeln eingehängten Secrets auch für die Dienstkonten funktionieren. Nie das Verzeichnis freigeben, synchronisieren, archivieren oder als Image-Inhalt verwenden.
* Die Umgebungsvariable `RELEASES` ist die Positivliste aus bis zu 32 Paaren aus Version und Build. Jedes Paar ist eindeutig. Ohne Zusatz gilt Nutzung v1, mit `:v2` ausschließlich Nutzung v2. Diagnose bleibt jeweils v1. Im Beispiel ist 1 der lokale Simulator-Build. Compose verwendet die fiktiven Builds 42 und 43. Standardmäßig sind nur die beiden Testbuilds freigeschaltet. Eine individuelle Buildnummer pro Teilnehmer wäre ein Identifikator und ist unzulässig.
* `RELEASE_AGGREGATES=held` sperrt Berichte und Entwürfe. Der Empfang bleibt für signierte Testereignisse möglich. Zur Auswertung ausschließlich der synthetischen Testdaten im selben Terminal `export RELEASE_AGGREGATES=approved` setzen und `docker compose up --no-build -d report maintenance` ausführen. Für kleine reale Gruppen keine Auswertung aktivieren. Bei einer Rücknahme beide Rollen wieder mit `held` starten. Ein bloßer Neustart übernimmt keine geänderten Umgebungsvariablen.
* Die Datenbank wird beim ersten Start des leeren Volumes mit [schema.sql](schema.sql), [bootstrap.sql](bootstrap.sql) und [usage-v2.sql](usage-v2.sql) eingerichtet. Spätere Änderungen der Initialisierungsskripte oder Passwortdateien ändern eine bestehende Datenbank nicht. Schemaänderungen und Schlüsselwechsel müssen gesondert geplant und kontrolliert werden. Im Testbetrieb ein neues, separates Projekt mit leerem Volume verwenden.
* Der Watchdog braucht nach dem Start einen vollständigen Prüfzyklus. Das Dashboard ist unter `https://localhost:9443/` nur mit dem Benutzernamen `review` und dem lokalen Secret `dashboard` verfügbar. Der Browser muss dem geprüften Testzertifikat vertrauen. Keine Zertifikatsprüfung abschalten. Zum Beenden `docker compose down` im richtigen Projekt ausführen. Dies lässt das Datenbankvolume bestehen und ist keine Löschung.

Für den privaten Zugriff von einem anderen Rechner die SSH-Zieladresse auf den eigenen, autorisierten Host setzen. Die Weiterleitung bleibt im Vordergrund und endet mit Strg+C. Sie setzt einen dort laufenden Testdienst voraus.

```sh
ssh -N -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:8443:127.0.0.1:8443 \
  -L 127.0.0.1:9443:127.0.0.1:9443 pi
```

Nur den öffentlichen Zertifikatsteil auf das Prüfgerät übernehmen, dessen Fingerabdruck über einen unabhängigen Kanal prüfen und die Vertrauensstellung auf eine isolierte Testumgebung begrenzen. Nicht den privaten TLS-Schlüssel kopieren. Für das Dashboard genügt die zweite Weiterleitung. Die Freigabe eines persönlichen Clients oder eines Endgeräts mit realen Daten ist in diesem Aufbau nicht vorgesehen.

## App-Verbindung und Verifikation

Die [gesonderte XcodeGen-Spezifikation](../../app/project-telemetry.yml) beschränkt das App-Target auf den Simulator und setzt `SKIP_INSTALL`. Sie verwendet eine andere Bundle-ID und das [Testmanifest](../../app/TelemetryTest/PrivacyInfo.xcprivacy). Nur die Debug-Konfiguration für den Simulator definiert dort `TAGWERK_TELEMETRY_TEST`. Zusätzlich prüft die App die Test-Bundle-ID und verlangt einen vorübergehenden Schlüssel über die Prozessumgebung. Das einzige Versandziel ist `https://localhost:8443`.

Ohne Betriebsfreigabe verwendet das reguläre Archiv `Tagwerk.xcodeproj`, das Schema `Tagwerk`, die Konfiguration `Release` und das [reguläre Manifest](../../app/Tagwerk/PrivacyInfo.xcprivacy). Die App öffnet dann keine Telemetrie-Warteschlange und liest keine frühere Einwilligung ein. Auch das programmgesteuerte Einschalten beider Optionen bleibt wirkungslos. Der [Grenztest](../../app/TagwerkTests/TelemetryBoundaryTests.swift) prüft dieses Verhalten am regulären App-Target. Die gesonderte Testkonfiguration darf nicht für eine Veröffentlichung verwendet werden.

Für eine manuelle Abnahme nur einen isolierten Simulator mit erfundenen Daten, ohne persönliche Kalender, Konten oder Backups verwenden. Das Projekt bei Bedarf mit `cd app && xcodegen generate --spec project-telemetry.yml` aus dem Repository erzeugen. Das Schema Tagwerk im separaten Projekt wählen. Das lokal geprüfte Testzertifikat muss in der Testumgebung gültig sein. Den Base64-Wert von `secrets/admission` nur als vorübergehende Prozessvariable `TAGWERK_TEST_ADMISSION` bereitstellen. Keine Einträge in gemeinsam genutzten Schemen, Build-Einstellungen, Startargumenten, Konsolenausgaben oder Versionskontrolle. Nach Abschluss der Abnahme das Testzertifikat und den Schlüssel entfernen.

Die UI-Tests verwenden stattdessen einen rein lokalen Transport im Arbeitsspeicher. Er quittiert synthetische Pakete oder simuliert einen Ausfall. Das Swift-Paket prüft separat den Dateispeicher, Neustart, Laufzeiten, Rotation, unabhängige Freigaben, laufenden Abbruch, ausbleibende Antworten und die gemeinsamen Testbytes. Für die App gilt der [Testablauf des Repositorys](../../AGENTS.md). Nach dem Push aus dem Repository aufrufen.

```sh
scripts/ci-remote-test.py --where github TelemetryUITests SetupLayoutUITests \
  AgendaToolsLayoutUITests/testPlanningHistory \
  SettingsNavigationUITests/testSettingsSearch_opensNestedPage \
  DayPlannerUITests/testApplyThenUndoRestoresDay \
  TaskFlowUITests/testCreateEditCompleteUndo \
  EventProbeUITests/testPlusMenuOffersNewEventAndProbe \
  DayGridDragUITests/testHoldEmptyGridAndDragOpensNewEventOnRelease --fast yes
```

### Dienst und Browser ohne Docker prüfen

Voraussetzungen sind ein unprivilegiertes Benutzerkonto, Python 3.13, Node.js 24, die PostgreSQL-Werkzeuge einschließlich initdb und pg_ctl im Suchpfad, Chromium und für den gesonderten Proxytest Nginx mit TLS sowie OpenSSL 3. Die Tests erzeugen ein eigenes PostgreSQL-Cluster auf einem privaten Unix-Socket. Sie verwenden keinen Dienst aus der lokalen Konfiguration.

```sh
cd services/telemetry
python3.13 -m venv .venv
. .venv/bin/activate
python -m pip install --only-binary=:all: --require-hashes -r requirements.txt -r requirements-dev.txt
(cd dashboard && npm ci --ignore-scripts --no-audit --no-fund && npm test && npm run build)
ruff check telemetry tests smoke.py
ruff format --check telemetry tests smoke.py
CHROME_CHANNEL=chrome DASHBOARD_EXPORT=1 python -m pytest -q --tb=short
```

Bei einer Playwright-eigenen Chromium-Installation die Variable `CHROME_CHANNEL` weglassen. Ohne Nginx meldet pytest genau den separaten Gateway-Test als übersprungen. Nur dieser Test ersetzt im ausgelieferten Proxy die Adressen und die Pfade durch lokale Prüfwerte. Der Compose-Test verwendet die unveränderte Konfiguration. Das Dashboard wird in vier Breiten von 320 bis 1.440 Pixeln mit Filtern, Pfeiltasten, Monatswerten, Offlinefehlern, Entwurf-Download und gesperrten externen Anfragen geprüft.

`DASHBOARD_EXPORT=1` erzeugt nach der Browserprüfung zusätzlich die eigenständig öffnende Datei `dashboard/review.html`. Sie enthält nur den synthetischen Bericht des temporären Testclusters und die lokalen Schriften, Bilder und Programmbestandteile. Die ersten 40 Sitzungen durchlaufen die signierte Annahme. Weitere vorgegebene Tageszellen dienen der Darstellung verschiedener Builds und Zeiträume. Die Datei enthält keine echten Kennzahlen, wird weder versioniert noch mit dem Dashboard ausgeliefert und ist mit deaktiviertem Netz getestet.

Der [Workflow](../../.github/workflows/telemetry.yml) verwendet einen nativen Linux-ARM64-Runner für Docker Compose und einen unabhängigen Linux-Runner für Datenvertrag, PostgreSQL, Dashboard und Browser. Die [GitHub-Runnerübersicht](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) beschreibt die verfügbare Architektur. Es gibt keinen Deployment-Schritt.

Der [Belastungstest](tests/test_storage.py) belegt für 32 Builds alle Ereignisarten über 88 Eingangstage und 22 abgeschlossene Monate mit synthetischen Zellen. Zwölf gleichzeitige Aufrufe des Berichts teilen sich einen Datenbankstand. Jeder Aufruf muss sich unabhängig anmelden. Die Monatsübersicht liest nur Nutzungszahlen über alle Builds. Sobald die Antwort berechnet ist, verwendet der nächste Aufruf wieder die Datenbank. Bei einem Ausfall liefert der Dienst keinen zuvor berechneten Bericht als aktuellen Stand aus.

## Vertragswechsel

Die [Funktionsinventur](../../docs/telemetry-features.md) ordnet alle 25 Gruppen den Einstiegen zu. Die beiden Swift-Fixtures mit Build 42 sind getrennte Vertragsbeispiele. Sie dürfen nie zusammen für dasselbe Paar freigegeben werden. Für gemeinsame Tests haben die Versionen verschiedene Builds. Der Pfad `/v1/events`, die Transportsignatur und das Ticketverfahren bleiben unverändert. Neue Arten haben keine Dauer. Die Datenbank bewahrt die Herkunft durch das interne Präfix `v2` vor dem Gruppennamen. Der Eingang akzeptiert nur die unpräfigierten vertraglichen Namen. Berichte gewinnen die Schemaversion ausschließlich aus freigegebenen Zellen. Bei fehlender Migration und konfiguriertem v2-Build ist der Eingang nicht bereit. V2-Schreibversuche erhalten 503.

## Datenweg und Berechtigungen

| Rolle | Zugriff | Begrenzung |
| --- | --- | --- |
| edge | TLS für die beiden getrennten Listener, Weiterleitung an ingest oder report | Keine Zugangsdaten zur Datenbank. Keine Weitergabe der ursprünglichen Adresse, Cookies oder beliebiger Header. |
| ingest | Ausschließlich POST /v1/events und interner Bereitschaftstest | Darf nur die validierende Einfügefunktion ausführen. Kein Leserecht auf Rohdaten oder Aggregate. |
| db | PostgreSQL 16 im internen Netz | Keine Portfreigabe. Eigenes Volume, getrennte Datenbankrollen, keine WAL-Archivierung. |
| maintenance | Ruft die Aufräumfunktion auf und liest freigegebene Zellen | Kein direktes Leserecht auf Einzelereignisse. Bereitet die nächste Auswertung und die Liste der Prüfschlüssel vor. |
| report | Schützt statische Dateien und GET /api/report per HTTP Basic über TLS | Nur aggregierte Tabellen und Zustand der Bereinigung. Keine Berichtsparameter, Ereignislisten, Sitzungs- oder Personensuche. |
| watchdog | Interne Bereitschaft und die beiden TLS-Grenzen | Keine Datenbank- oder Dashboard-Anmeldedaten. Speichert nur Prüfminute und begrenzte Fehlerzähler. |

[Nginx](nginx.conf) akzeptiert am ersten Listener ausschließlich den vorgesehenen Pfad und POST. Die App sendet eine JSON-Nachricht von maximal 8.192 Bytes mit expliziter Länge, ohne Kompression, Chunking oder Query-Parameter. Die Signatur im Header `X-Tagwerk-Signature` ist Base64 des HMAC-SHA256 über die ASCII-Zeichenfolge `tagwerk-v1/`, die Zahl der UTC-Tage seit 1970, ein LF-Byte und die unveränderten Nutzdaten. Der Dienst prüft den heutigen und gestrigen Tag mit konstantzeitlichem Vergleich. Ein Client mit stark falscher Uhr kann abgewiesen werden. TLS, isolierter Zugang und Signatur erfüllen unterschiedliche Aufgaben.

Das gemeinsame Zulassungsgeheimnis eines Tests ist kein Nachweis für eine bestimmte Installation. Wer es kennt, kann Testpakete erstellen. Der Testbetrieb verwendet darum einen isolierten Zugang, keine individuelle Schlüsselvergabe und keine Veröffentlichung. Vor einer weiteren Verteilung die Vertrauensgrenze und Rotation neu bewerten. Der Schlüssel gehört ausschließlich zur Transportzulassung, weder in die Nutzdaten noch in die Datenbank oder ein exportiertes Protokoll.

Die [Validierung](telemetry/contract.py) verwirft unbekannte und doppelte Felder, falsche Typen einschließlich boolescher Zahlen, ungültige Kombinationen von Zweck und Ereignis, zusätzliche Dauerwerte, falsche UUID-Varianten, unzulässige Builds sowie ungültige Reihenfolgen oder Abstände. PostgreSQL prüft die Werte noch einmal und sperrt Mischungen mehrerer Zwecke, Builds oder Versionen innerhalb derselben Kennung. Alle Einfügungen erfolgen atomar. Wiederholungen mit identischer Sitzung und Sequenz erhöhen weder Zähler noch Tagesbudget.

[Globale Limits in Nginx](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html) verwenden den festen Servernamen. Es gibt keinen Zähler pro IP-Adresse. Für die Annahme gelten zwei Anfragen je Sekunde mit zwölf zusätzlichen kurzzeitigen Anfragen, für Berichte drei je Sekunde mit zwanzig zusätzlichen Anfragen. Hinzu kommen zwölf gleichzeitige Verbindungen pro Listener, höchstens 120 Anfragen pro Minute im einzelnen Annahmeprozess und maximal 20.000 neue Ereignisse pro UTC-Tag in der Datenbank. Mehrere Annahmeprozesse würden das Prozesslimit vervielfachen. Der Dienst ist als einzelner, privat erreichbarer Prozess ausgelegt. Eine Überlast kann andere freiwillige Meldungen verdrängen.

HTTP 204 bedeutet bestätigte Speicherung oder bereits gezählten Empfang. 400, 401, 413 und 415 verwerfen ungültige Pakete. 429 bedeutet ein erreichtes Limit. Bei 503 ist ein Dienst oder die Aufbewahrung nicht verfügbar. Der Client behandelt vorübergehende Störungen begrenzt und zeigt keine Fehlermeldung im betroffenen Arbeitsablauf.

## Hinweise und Ausfälle

* Der Dienst schließt beim Start und anschließend stündlich vollständige UTC-Eingangstage. Er erzeugt nur freigabefähige Tageswerte und übernimmt für abgeschlossene Monate dieselben Zellen. Zwischen Mitternacht und dem nächsten Lauf endet die Anzeige am letzten tatsächlich abgeschlossenen Tag.
* [Die Prüfregeln](telemetry/analysis.py) bilden einen Wochenrückblick für die letzte vollständige ISO-Woche ab 50 Nutzungsaktionen. Wiederkehrende Fehler benötigen mindestens 20 freigegebene Meldungen an mindestens zwei der letzten sieben abgeschlossenen Tage. Die beiden jüngsten numerischen Versionen und Builds der letzten 28 Tage werden ab mindestens 60 Beobachtungen je Vergleichsgröße und Build verglichen. Eine Verschlechterung um mindestens zehn Prozentpunkte oder ein Anstieg um mindestens zwei P95-Klassen erzeugt einen Hinweis. Das ist ein Anlass zur Prüfung und kein Kausalnachweis.
* Die stündliche [Auswertung](telemetry/maintenance.py) speichert im gemeinsamen temporären Speicher nur die Schlüssel der aktuellen Hinweise und den Prüfstand. Fehler und Wochenberichte erhalten einen Wochenschlüssel, Regressionen einen Schlüssel je Kennzahl und Buildpaar. Wiederholte Läufe schreiben keine weiteren Kopien. Vor der Anzeige werden die Schlüssel erneut aus freigegebenen Zellen berechnet. Fehlt der Abgleich oder liegt er über drei Stunden zurück, gibt es keine Entwürfe.
* Das Dashboard erstellt bei Bedarf eine lokale Markdown-Datei mit den freigegebenen Belegen, dem Prüfschlüssel und Schritten zur Reproduktion. Die Veröffentlichung braucht eine eigene manuelle Freigabe. Es gibt weder einen GitHub-Token noch eine schreibende GitHub-Verbindung. Vor einem Eintrag nach dem Prüfschlüssel suchen, Relevanz prüfen und Entwürfe nach der Bearbeitung löschen. Eine heruntergeladene Datei liegt außerhalb des Löschlaufs.
* Der [Watchdog](telemetry/watchdog.py) prüft jede Minute beide internen Dienste, die Zertifikatsprüfung und die erwarteten abweisenden Antworten beider TLS-Ports. Nach drei Fehlern in Folge entsteht pro Ziel ein Hinweis, der bei Wiederherstellung verschwindet. Ein über drei Minuten alter Prüfstand gilt selbst als Ausfall. `docker compose ps` und `docker compose exec -T watchdog python -m telemetry.watchdog --check` sind auch bei unzugänglichem Dashboard zu prüfen.
* Nach drei Stunden ohne erfolgreiche Bereinigung liefert das Dashboard keine Kennzahlen mehr. Spätestens nach 24 Stunden sperrt die Datenbank neue Annahmen. Bei einem Fehler versucht der Wartungsprozess es nach einer Minute erneut. Der Prüfstatus eines komplett abgeschalteten Hosts ist von diesem Host aus nicht feststellbar. Vor einem Pilotbetrieb eine unabhängige private Verfügbarkeitskontrolle vereinbaren. Keine automatische externe Benachrichtigung einrichten, solange Empfänger und Umfang ungeklärt sind.

## Schutz, Aufbewahrung und Störungsfall

* Keine Zugriffsprotokolle, keine Ausgabe von Request- oder Fehlerdetails, keine Weitergabe von Client-IP-Adressen und keine Containerprotokolle. Nginx verwirft Fehlerausgaben und schreibt die begrenzten Anfragen nicht in temporäre Dateien. Die Anwendung deaktiviert Zugriffslogs, Proxy-Header-Verarbeitung und Diagnoseausgaben. Die Datenbank unterdrückt SQL-, Verbindungs-, Parameter- und Fehleranweisungsprotokolle. Siehe [Nginx-Protokollierung](https://nginx.org/en/docs/http/ngx_http_log_module.html) und [PostgreSQL-Protokollierung](https://www.postgresql.org/docs/16/runtime-config-logging.html).
* Die IP-Adresse wird für den Transport zwangsläufig im Netzwerk verarbeitet. Betriebssystem, SSH, VPN, Firewall, DNS und eventuell vorhandene Netzprotokolle sind eine eigene Vertrauensgrenze. Vor einem Pilotbetrieb deren Konfiguration, Flussprotokolle, Speicherorte und Zugriffe kontrollieren. Die Docker-Konfiguration allein trifft darüber keine Aussage. Keine externen Metrikexporter, Tracing-Dienste, Analyse-SDKs, Header-Dumps oder Request-Mitschnitte zuschalten. Ein zusätzliches Grafana ist für diese wenigen Zustände nicht nötig.
* Verpflichtende Betriebsregel für die Testdatenbank ist der Ausschluss des ganzen Volumes von Dateisicherungen, VM-Snapshots, Dumps, Replikaten und externen WAL-Archiven. Vor einer Nutzung mit Personen verschlüsselten Hostspeicher, verschlüsselten oder deaktivierten Swap, deaktivierte Speicherabbilder und einen prüfbaren Umgang mit Datenträgern vorsehen. Keine Testdaten auf unverschlüsselte Produktivspeicher übertragen. Das Schema ist aus dem Repository reproduzierbar, die Daten sind entbehrlich.
* Die Fristen beziehen sich auf die logische Löschung aus den Tabellen. PostgreSQL kann alte Seiten und lokales WAL bis zur Wiederverwendung auf dem Datenträger behalten. Ein SQL-DELETE ist kein Nachweis physischer Vernichtung aller Kopien. Die Hinweise zu [Speicherfreigabe](https://www.postgresql.org/docs/16/routine-vacuuming.html) und [WAL-Wiederverwendung](https://www.postgresql.org/docs/16/wal-configuration.html) erläutern diese Grenzen. Vor personenbezogenem Betrieb den Nachweis der physischen Aufbewahrungsgrenzen und die Folgen einer längeren Abschaltung klären. Keine eigenmächtige Aktivierung von Backups.
* Bei einem Stillstand die Annahme und die Anzeige bis zur erfolgreichen Bereinigung isolieren. Zeitquelle, Plattenplatz und Zustände der Dienste kontrollieren. Bei intakter Datenbank zuerst `docker compose up --no-build -d db maintenance` ausführen. Den letzten Lauf ausschließlich über die folgende Zustandsabfrage kontrollieren. Danach bei weiter gesperrter Anzeige den restlichen Dienst starten und den Watchdog prüfen. Ist die Einhaltung der Fristen unklar, die Testdatenbank verwerfen und mit leerem Volume und neuen Schlüsseln neu einrichten. Keine Wiederherstellung alter Einzelereignisse.
* Alte Datenbankkopien, die außerhalb dieses Aufbaus existieren könnten, vor jeder Aktivierung ausschließen. Der Host muss die maximale Frist auch bei Ausfall einhalten können. Den Zeitpuffer zwischen Regel- und Höchstfrist nicht als zusätzliche Aufbewahrungszeit verwenden.

```sh
docker compose exec -T db psql -U postgres -d tagwerk -Atc \
  "SELECT maintained_at > now() - interval '3 hours' FROM metrics.health"
```

Der erwartete Wert ist `t`. Fehlt er, bleiben Annahme und Anzeige isoliert. Die Rollen für Empfang und Anzeige haben keinen Zugriff auf die Tabelle mit Einzelereignissen. Kein Abnahmeschritt benötigt eine Abfrage einzelner Nutzer oder eine Auswertung von Sitzungskennungen.
