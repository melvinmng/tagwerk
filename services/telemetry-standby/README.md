# Öffentlicher Bereitschaftsbetrieb vor der ersten Build-Freigabe

Der separate Eingang bleibt unter derselben HTTPS-Adresse auf Port 10000 erreichbar. Ein POST an `/v1/events` erhält 503 ohne Ticket. Der Dienst hat keinen Upstream, keine Netzwerkschnittstelle außerhalb seines eigenen Loopbacks und keine Datenbankverbindung. Nur die getrennte Tailscale-Instanz verbindet den Unix-Socket mit dem öffentlichen Relay. Die Freigabeliste des normalen Dienstes bleibt unverändert. Weder App noch Berichte werden freigeschaltet.

## Installation auf dem vorbereiteten Pi

Voraussetzung ist die geprüfte [V1-Installation](../telemetry/INSTALL.md) am Commit `f9b57bb5ecb1e8eab200649632a8e0f0285d9079` einschließlich der getrennten, bereits angemeldeten Identität und der lokal vorhandenen Images. Die Produktionsdatenbank muss separat initialisiert und leer sein. Niemals einen synthetischen Bestand übernehmen. Der Hauptknoten bleibt privat.

Als Administrator in /etc/tagwerk-telemetry/production.pending ausschließlich PILOT_COMMIT, PILOT_VOLUME_UUID, PILOT_REPORTS=held, PILOT_EDGE_ID und PILOT_EDGE_DNS aus der geprüften Installation setzen. Die Datei enthält ausschließlich vertrauenswürdige einfache Zuweisungen, gehört root und hat Modus 0600. Keine approved.env anlegen. Vor der Ersteinrichtung sicherstellen, dass weder der Pilot noch seine Checkpoints oder ein Testdienst laufen. Den folgenden Abschnitt aus services/telemetry-standby als root ausführen. Die Offline-Prüfung ist für den leeren Erstbestand bestimmt und setzt eine freie Installation voraus.

```sh
set -eu
install -d -m 0700 /opt/tagwerk-standby
install -m 0600 standby.py check_store.py /opt/tagwerk-standby/
install -m 0644 standby.conf /opt/tagwerk-standby/
install -m 0644 tagwerk-standby.service /etc/systemd/system/
systemctl daemon-reload
(
    cd /opt/tagwerk-standby
    set -a
    . /etc/tagwerk-telemetry/production.pending
    set +a
    python3 -B check_store.py
    python3 -B standby.py preflight
)
systemctl enable --now tagwerk-standby.service
systemctl show tagwerk-standby -p ActiveState -p WatchdogTimestamp -p NRestarts
```

Die Offline-Prüfung startet PostgreSQL ohne Netzwerk mit schreibgeschützten SQL-Transaktionen. PostgreSQL selbst benötigt für den regulären Start und Stopp Schreibzugriff auf seine Dateien. Nach dem Zählen schließt die Prüfung das Volume wieder. Der Vorabtest prüft die lokalen Antworten und die separate Identität ohne öffentliche Route. Erst der reguläre Start meldet systemd nach Prüfung der exklusiven Route Bereitschaft. Der Dienst prüft alle 45 Sekunden die Antworten, die geschlossene Datenbank und die Identität. Bei Abweichungen endet die Vordergrundroute. Systemd überwacht den Prozess mit 180 Sekunden Watchdog und startet nach einem Ausfall frühestens nach 45 Sekunden neu. Bei einem dauerhaften Fehler die Ursache prüfen und keine Freigabedatei als Abhilfe anlegen.

## Verifikation und Umschaltung

- Offline im Checkout mit Python ab 3.11 prüfen über `PYTHONPATH=../telemetry python3 -B -m unittest -v test_standby`.
- Außerhalb des Tailnets den dedizierten DNS-Namen ohne Port über die Standardeingabe an `python3 check_public.py` reichen. Das Skript fragt öffentliche IPv4-Antworten über DNS over HTTPS ab, prüft Hostname und Zertifikat und erwartet ausschließlich Ablehnungen. Keine Zugangsdaten übergeben.
- Bei einer Störung mit `systemctl disable --now tagwerk-standby.service` schließen. Keine Änderungen am Hauptknoten. Den Status der separaten Instanz, den geschlossenen Mapper und die private Erreichbarkeit prüfen.
- Vor der V2-Abnahme die Bereitschaft kontrolliert stoppen. Nur den getrennten synthetischen Bestand für die Außenprüfung des finalen V2-Stands verwenden. Das V1-Modul verweigert eine andere Revision. Für einen Rückfall den nachweislich unveränderten V1-Stand mit geschlossenem Produktionsvolume und ohne approved.env wiederherstellen, dann die Bereitschaft starten. Keine bereits migrierte Datenbank ungeprüft zurücksetzen.
- Für den Produktivwechsel dieselbe getrennte Identität und Route verwenden. Erst nach geprüfter Migration, Datenschutzprüfung, exakter Archiv- und Build-Freigabe den normalen Dienst gemäß [Betriebsplan](../telemetry/PILOT.md) starten. Keine gleichzeitigen Dienste am gemeinsamen Socket. Einwilligung je Zweck und Berichtsfreigabe bleiben getrennt.

## Messung am 31. Dezember 2026

Der Abgleich von V1-Dateien, Units, Images und Produktions-UUID war erfolgreich. samples, budget, daily und monthly enthielten jeweils null Zeilen. Der SHA-256-Vergleich des anschließend verschlossenen Volumes vor und nach dem öffentlichen Test war identisch. Sechs private TCP-Ziele waren im isolierten Netzwerk und über den getrennten Client nicht erreichbar. Die private Direktverbindung und HTTPS am Mac meldeten vor und nach dem Test HTTP 200 mit gültiger TLS-Prüfung für HTTPS. Der Hauptknoten hatte keinen öffentlichen Funnel.

Der Test lief in einem Linux-Container ohne eigenen Tailscale-Client auf einem Mac mit Tailscale. Die Verbindungen gingen explizit an die drei öffentlichen IPv4-Relays, jeweils mit TLS 1.3 und POST 503 ohne Ticket. Am ersten Relay ergaben GET 405, Query-Parameter 400 und die sechs übrigen Pfade einschließlich Dashboard, Jira und Bereitschaftsprüfung 404. Kein separater Mobilfunktest, kein Host-Neustart und keine Aussage über V2 oder einen signierten App-Versand. Der [frühere synthetische V1-Test](../../docs/telemetry-aussenabnahme-v1.md) bleibt davon getrennt.

### Unabhängige Außenprüfung am 31. Dezember 2026, 00:20–00:21 Uhr MEZ

Ein separater Linux-Rechner außerhalb des Tailnets ohne `tailscale0` erreichte den dedizierten Eingang auf Port 10000 über die normale öffentliche DNS-Auflösung. Die TLS-Zertifikatsprüfung war bei beiden Anfragen erfolgreich (Verify-Code 0). Ein leerer `POST /v1/events` ergab HTTP 503, `GET /api/report` HTTP 404. Damit ist die öffentliche Erreichbarkeit im Bereitschaftsbetrieb auch unabhängig vom Mac bestätigt. Die Prüfung umfasste keinen Ereignisversand aus einer App.

Zum Messzeitpunkt lief `tagwerk-standby.service` mit aktiviertem Autostart und null automatischen Neustarts. Das letzte Watchdog-Signal stammte von 00:20:28 Uhr. Der reguläre Telemetriedienst und der Checkpoint-Dienst waren inaktiv. Beide privaten T3-Zugänge am Mac antworteten mit HTTP 200, die HTTPS-Zertifikatsprüfung war erfolgreich. Der Hauptknoten blieb ausschließlich im Tailnet erreichbar.
