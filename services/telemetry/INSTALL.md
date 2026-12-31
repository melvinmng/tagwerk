# Installation und Wiederherstellung auf dem Pi

Diese Anleitung gilt für den [Betriebsplan](PILOT.md). Jede öffentliche Aktivierung und jeder Datenbestand benötigen eine eigene Abnahme. Ein Build, ein Systemstart oder ein synthetischer Lauf bewirken keine Einwilligung.

## 1. Voraussetzungen und Grenzen

* Ubuntu Server 26.04 LTS auf ARM64, synchronisierte Uhr, Stromversorgung ohne Unterspannung, geprüfter Startweg über microSD und getrennte SSD unter `/data`. Bei einem Bootfehler können Monitor, Tastatur, Kartenleser und Raspberry Pi Imager erforderlich sein. Eine Bootloader-Reparaturkarte enthält kein Betriebssystem. Nur eine ausdrücklich entbehrliche Karte beschreiben. Die vorherige Systemsicherung ist eine gesonderte Sicherung ohne Telemetrie.
* Erforderlich sind Docker Engine ab 28, lokaler Unix-Socket, Compose ab 2.24.4, systemd-creds, GNU coreutils, OpenSSL 3 und Tailscale mit Funnel über HTTPS und Unix-Socket. Keine zusätzlichen Gruppenrechte, kein unauthentifizierter Docker-Socket, keine globalen Firewall-Ausnahmen. Keine Änderung fremder Dienste. Den Host mit `python3 -B pilot.py` prüfen. Der Speichertest bleibt vor dem Öffnen des Volumes gesperrt. Bei Swap oder einer globalen Crash-Pipeline kein Betrieb. Keine globale Änderung als Nebenwirkung der Installation.
* Die folgenden Befehle setzen eine geprüfte administrative Linux-Shell für Installation und Betrieb voraus. `umask 077` und `set -euo pipefail` verwenden. Keine Shell-Aufzeichnung, kein `set -x`. Schlüssel, Freigaben, Adressen und Archive liegen außerhalb der Versionsverwaltung.

### Host vorbereiten

Die folgenden Schritte setzen die gesonderte Zustimmung zum Abschalten von Speicherabbildern **für den ganzen Host** und zur Einrichtung lokaler Docker-Netze voraus. Nur auf einem frisch geprüften Ubuntu-Host ohne vorhandene Docker-Konfiguration anwenden. Die Installation des Dienstes selbst ändert diese Einstellungen nie.

1. Vor dem Abschalten den Status von `apport.service` und die Werte von `kernel.core_pattern`, `kernel.core_pipe_limit`, `kernel.core_uses_pid` und `fs.suid_dumpable` mit `sysctl -n` im geschützten Administrationsbereich sichern. Beim aktiven Ubuntu-Apport-Dienst mit Standardkonfiguration `systemctl mask --now apport.service` verwenden. In einer **neuen** Datei `/etc/sysctl.d/99-zz-tagwerk-core.conf` die folgenden Werte setzen. Nur diese Datei mit `/usr/lib/systemd/systemd-sysctl /etc/sysctl.d/99-zz-tagwerk-core.conf` anwenden. Auch nach dem Neustart die leere Einstellung und alle drei Nullen prüfen. Bei Abweichung keine Aktivierung. [Linux core(5)](https://man7.org/linux/man-pages/man5/core.5.html) beschreibt das Zusammenspiel der leeren Einstellung und der ausgeschalteten PID-Erweiterung.

```ini
kernel.core_uses_pid = 0
kernel.core_pipe_limit = 0
fs.suid_dumpable = 0
kernel.core_pattern =
```

2. Bei bisher inaktiver Weiterleitung und bestehender Sperre in INPUT und FORWARD die Regeln und den Zustand von VPN, UFW und Tailscale vorher dokumentieren. Die folgenden Werte vor der Erstinstallation in einer **neuen** `/etc/docker/daemon.json` hinterlegen. [Docker](https://docs.docker.com/engine/network/port-publishing/) beschränkt damit die Standardbindung auf Loopback. Docker erzeugt weiterhin eigene Filter- und NAT-Regeln und kann IP-Weiterleitung einschalten. Niemals UFW deaktivieren, fremde Regeln leeren oder ausgehende VPN-Sperren umgehen.

```json
{
    "ip": "127.0.0.1",
    "default-network-opts": {
        "bridge": { "com.docker.network.bridge.host_binding_ipv4": "127.0.0.1" }
    },
    "ip-forward-no-drop": false,
    "log-driver": "none"
}
```

3. Mit `apt-get -s install --no-install-recommends docker.io docker-compose-v2 docker-buildx cryptsetup age openssl python3 util-linux e2fsprogs` prüfen und erst danach denselben Aufruf ohne `-s` ausführen. `dockerd --validate --config-file=/etc/docker/daemon.json`, Unix-Socket, Gruppe, Richtlinien, Ports und bestehende Dienste prüfen. Keinen Benutzer in die Docker-Gruppe aufnehmen. Nach dem Start alle veröffentlichten Containerports kontrollieren. Nur der Dashboard-Port auf 127.0.0.1 ist vorgesehen. Der öffentliche Eingang verwendet ausschließlich den Unix-Socket.
4. Zum Rückbau zuerst den Dienst wie in Abschnitt 5 stilllegen. Nur auf einem weiterhin exklusiven Docker-Host ohne andere Nutzer und Container Docker samt Socket stoppen. Ausschließlich die selbst angelegten Konfigurationsdateien zurücknehmen, vorherige Filter- und Weiterleitungsregeln kontrolliert wiederherstellen und prüfen. Apport erst nach Stilllegung des geschützten Betriebs mit `systemctl unmask apport.service` und entsprechend dem gesicherten Startstatus wiederherstellen. Die vier gesicherten Kernelwerte mit dem Ausgangszustand vergleichen. Den Ausfall anderer Dienste ausschließen.

## 2. Eine geprüfte Revision installieren

Im sauberen Git-Checkout unter `services/telemetry` auf dem Build-Rechner arbeiten. `bundle` liest nur den Git-Baum von HEAD. Der Zielordner muss neu sein. Die Installation enthält Backend, Nginx, Dashboard-Quellen, Abhängigkeitssperren, SQL, Units und Werkzeuge. Das Produktions-Dashboard entsteht im Docker-Build.

```bash
revision=$(git rev-parse HEAD)
test -z "$(git status --porcelain -- .)"
python3 -B deploy.py bundle "$HOME/tagwerk-$revision"
cd "$HOME/tagwerk-$revision"
python3 -B deploy.py check "$revision"
if test "$(uname)" = Darwin; then
  COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs -czf "$HOME/tagwerk-$revision.tar.gz" .
else
  tar -czf "$HOME/tagwerk-$revision.tar.gz" .
fi
shasum -a 256 "$HOME/tagwerk-$revision.tar.gz"
```

Diese Archivdatei enthält ausschließlich den Quellstand. Über den vorhandenen SSH-Zugang übertragen. Auf macOS keine zusätzlichen AppleDouble-Dateien übernehmen. Die Bestandsprüfung weist auch unerwartete Metadaten-Dateien ab. Den Wert des vollständigen Commits als `revision` und den unabhängig überprüften Archivhash als `expected` in der administrativen Shell setzen. Den Pfad des übertragenen Pakets als `archive` setzen. Ein bloßer Vergleich mit einem Manifest aus derselben ungeprüften Quelle ist kein Herkunftsnachweis.

```bash
test "$(sha256sum "$archive" | cut -d' ' -f1)" = "$expected"
stage=$(mktemp -d /var/tmp/tagwerk-release.XXXXXXXX)
tar --no-same-owner -xzf "$archive" -C "$stage"
cd "$stage"
python3 -B deploy.py check "$revision"
python3 -B deploy.py install "$revision"
cd /opt/tagwerk-telemetry/current
python3 -B deploy.py audit "$revision"
systemd-analyze verify --man=no /etc/systemd/system/tagwerk-{telemetry.service,checkpoint.service,checkpoint.timer}
```

Das Installationsverzeichnis bleibt für root reserviert (0700). Für die fünf einzeln eingebundenen SQL- und Nginx-Dateien sowie die Python-Quellen im Image setzt der Installer beim ersten Kopieren 0644 und für den Python-Paketordner 0755. Eine spätere Abweichung stoppt Wiederholung, Auswahl und Audit. Die Installation veröffentlicht keinen Port und aktiviert keinen Empfang. Sie speichert die aufgelösten Image-Identitäten pro Commit und prüft sie vor jedem Start. Upstream-Basistags können sich zwischen Erstinstallationen ändern. Die geprüften Image-IDs separat dokumentieren. Geänderte Binaries erfordern eine neue Abnahme. Bei einer unterbrochenen Unit-Installation genau dieselbe Revision wiederholen. Keine fremden Units oder defekten Links überschreiben. Der Commit wird als Verzeichnisname verwendet. Ein wiederholter Lauf mit demselben Paket erhält die Images und fasst den Datenbestand nicht an.

## 3. Schlüssel und Erstinitialisierung

Auf einem getrennten, vertrauenswürdigen Rechner mit age einen eigenen Wiederherstellungsschlüssel für diese Datenbank erzeugen. Das Schlüsselformat muss auf **beiden** Rechnern funktionieren. Ubuntu mit age 1.2.1 unterstützt den neueren Hybridempfänger von age 1.4 ohne Zusatzprogramm nicht. Bei dieser Kombination auf dem getrennten Rechner mit age 1.4 für eine neue Installation `age-keygen -pq=false -o telemetry.agekey` und `age-keygen -y telemetry.agekey > telemetry.recipient` verwenden. Das klassische X25519-Format bietet keinen Post-Quanten-Schutz. Vor dem Anlegen des Volumes auf dem Pi mit `printf 'recovery-check' | age -R telemetry.recipient` eine Probe verschlüsseln, den verschlüsselten Strom per SSH auf dem getrennten Rechner mit `age -d -i telemetry.agekey` entschlüsseln und den Inhalt kontrollieren. Bestehende Schlüssel nie überschreiben. Die Datei nicht in das Projekt legen. Private Identität in zwei unabhängigen geschützten Speicherorten verwahren. Nur den öffentlichen Empfänger auf den Host übertragen. Vorher anhand einer Testdatei die Entschlüsselung mit der zweiten Kopie nachweisen. Den Pfad der öffentlichen Datei als `recipient` setzen.

```bash
install -d -m 0700 /etc/tagwerk-telemetry
install -m 0600 "$recipient" /etc/tagwerk-telemetry/recipient
export PILOT_COMMIT="$revision"
python3 -B storage.py create
```

`create` legt eine neue 4-GiB-Datei auf der separaten SSD an und formatiert ausschließlich den daraus geöffneten neuen Mapper. Es gibt keinen Parameter für eine existierende Blockpartition. Bei vorhandenem Volume erfolgt eine Prüfung. Bei unvollständiger Erstellung abbrechen und kontrolliert untersuchen. `/data/tagwerk-telemetry/unlock.age` getrennt sichern und entschlüsselt nur per Pipe mit `cryptsetup open --test-passphrase --type luks2 --key-file - /data/tagwerk-telemetry/database.luks` prüfen. Nach Verlust der Systemkarte den verifizierten Strom auf dem neu geprüften Host an `systemd-creds encrypt --with-key=host --name=tagwerk-telemetry - /etc/credstore.encrypted/tagwerk-telemetry` leiten und die Rechte auf 0600 setzen. Weder Schlüssel noch entschlüsselten Strom ausgeben. Ein verlorener oder nicht entschlüsselbarer Schlüssel darf keine Neuanlage auslösen.

Aus [approved.env.example](approved.env.example) außerhalb des Quellbaums eine root-eigene Datei mit Modus 0600 unter `/etc/tagwerk-telemetry/approved.env` erstellen. Die UUID ergibt sich aus `cryptsetup luksUUID /data/tagwerk-telemetry/database.luks`. Den freigegebenen Servercommit, die konkrete Versionsliste und zunächst `held` eintragen. Nur für die getrennte synthetische Abnahme `1.0:42` (v1) oder `1.0:43:v2` (v2) zulassen. Vor jedem Einlesen alle Zuweisungen prüfen. Keine Shellausdrücke oder zusätzlichen Variablen zulassen.

```bash
cd /opt/tagwerk-telemetry/current
set -a
. /etc/tagwerk-telemetry/approved.env
set +a
python3 -B storage.py initialize
python3 -B storage.py initialize
```

Bei der ersten Initialisierung richtet PostgreSQL 16 [Schema](schema.sql) und [Rollen](bootstrap.sql) auf dem leeren Volume ein. Weitere Aufrufe prüfen den vorhandenen Bestand. Ein abgebrochener Erststart mit unvollständigem Datenverzeichnis erfordert Prüfung. Auf leeren Volumes folgt jetzt [usage-v2.sql](usage-v2.sql) als dritter Schritt. Bei bestehenden Datenbanken führt PostgreSQL keine Initialisierungsskripte nachträglich aus. Die Sperre gegen Änderungen an Schema und Rolleninitialisierung bleibt bestehen. Keine Wiederverwendung einer alten Testdatenbank mit echten Meldungen.

### Bestehenden v1-Bestand offline umstellen

Nur nach Abnahme der konkreten Revision und des betroffenen Bestands. Zuerst mit einer isolierten v1-Installation prüfen. Bei bestehendem Betrieb Abschnitt 5 Schritte 1 und 2 bis einschließlich Stilllegung ausführen. Alte vollständige SHA als `previous` festhalten. Keine ausstehende Wiederherstellung, kein offener Mapper und keine weitere Instanz. Die neue Revision nach Abschnitt 2 installieren, in der geprüften Betreiberdatei deren Commit und `PILOT_REPORTS=held` setzen. Die bisherige v1-Liste bis zum Erfolg beibehalten. In einer administrativen Shell mit Abbruch bei Fehlern ausführen.

```bash
set -eu
cd /opt/tagwerk-telemetry/current
set -a
. /etc/tagwerk-telemetry/approved.env
set +a
test "$PILOT_REPORTS" = held
python3 -B deploy.py audit "$PILOT_COMMIT"
python3 -B storage.py upgrade-usage
```

Der Befehl startet nur die Datenbank, prüft die Wiederherstellung, ersetzt die Positivliste in einer Transaktion und führt die Wartung aus. Ein unerwarteter Ausgangszustand führt zum Abbruch. Nur die abgenommene v2-Fassung mit 99 Nutzungsarten installieren. Vorläufige v2-Prüfstände mit kleinerer Positivliste sind keine zulässige Vorgängerversion und gehören ausschließlich auf getrennte Testvolumes. Keine manuelle Umbenennung von Constraints und keine Wiederholung auf einem bereits migrierten Volume. Bei unterbrochenem Ablauf zuerst Zustand prüfen. Die Migration ändert weder Rollen noch Fristen oder Tagesbudget. Der Eingang bleibt zu. Beim späteren genehmigten Start prüft der Watchdog unmittelbar vor der öffentlichen Route zusätzlich den aktuellen internen Bereitschaftsstatus. Zwei tolerierte Fehlzyklen im laufenden Betrieb reichen dafür nicht. Fehlende v2-Migration bei v2-Freigabe sperrt den Start.

Für die Rücknahme vor v2-Eingang nochmals stilllegen, v2-Freigaben entfernen, `held` und die aktuelle v2-Revision wie oben laden. Zuerst die [Rückmigration](usage-v2-down.sql) mit der neuen Revision ausführen. Erst danach die geprüfte Vorversion mit deren eigenem Installer und ihrer damaligen Liste von Containerdateien auswählen. Die folgenden Befehle setzen eine bestätigte, vollständig installierte Vorversion voraus.

```bash
set -eu
cd /opt/tagwerk-telemetry/current
python3 -B storage.py rollback-usage
cd "/opt/tagwerk-telemetry/$previous"
python3 -B deploy.py select "$previous"
python3 -B deploy.py audit "$previous"
```

Vor jedem Neustart Betreiberdatei und Image-Identitäten passend zur ausgewählten Revision prüfen. Die Rückmigration scheitert absichtlich bei erhaltenen v2-Rohdaten, Tages- oder Monatszellen. Dann v2-kompatible Revision behalten, Empfang und Berichte gesperrt lassen und eine kompatible Korrektur abnehmen. Keine Löschung, Umetikettierung oder Rücksicherung zur Erzwingung des Downgrades. Auch bei einer Wiederherstellung zuerst das Zielschema für die zu importierende Generation prüfen. Siehe [Migrationstest](tests/test_usage_v2.py), [Offline-Befehle](tests/test_checkpoint.py) und [Versionsauswahl](tests/test_deploy.py).

## 4. Abnahme und Anmeldung

Nach Netz- und Betriebsfreigabe `systemctl enable --now tagwerk-telemetry.service tagwerk-checkpoint.timer` ausführen. `systemctl is-active tagwerk-telemetry.service tagwerk-checkpoint.timer` und `python3 -B deploy.py audit "$PILOT_COMMIT"` prüfen. Im Fehlerfall die Checks aus [PILOT.md](PILOT.md) einzeln ausführen. Der öffentliche Eingang wird ausschließlich durch die Unit verwaltet. Dashboard nur über den dort beschriebenen SSH-Tunnel und mit geprüfter TLS-Kette öffnen. TLS-Schlüssel und Dashboard-Zugang werden beim Boot aus dem verschlüsselten Volume geladen. Vor Ablauf des lokalen Zertifikats eine isolierte Erneuerung mit neuem Schlüsselpaar und erneuter Vertrauensprüfung vorsehen.

Vor dem ersten Login von einem autorisierten externen Netz ohne Tailnet gegen den isolierten Testbestand `python3 external_check.py --isolated-synthetic-only /geschuetzter/pfad/target.plist` ausführen. Für v2 stattdessen `python3 external_check.py --isolated-synthetic-only --schema 2 /geschuetzter/pfad/target.plist` gegen den eigenen isolierten Testbestand mit `PILOT_RELEASES=1.0:43:v2` und `PILOT_REPORTS=held` ausführen. Erwartet werden ein Planungsergebnis und ein Fokusstart der Version 2. Die Datei enthält ausschließlich den geprüften Host. Das Skript verwendet keine private Erweiterungsroute und gibt den Namen nicht aus. Zwei neue Zeilen trotz Wiederholung, keine Auswertung einer einzelnen Sitzung, Zugangssperren und Rücknahme kontrollieren. Für die vollständige lokale Kette im frischen Checkout zuerst in `dashboard` mit Node 24 `npm ci --ignore-scripts --no-audit --no-fund`, `npm test` und `npm run build` ausführen. Danach die [Tests](README.md) mit Swift-Fixture, PostgreSQL, Nginx und gebautem Dashboard verwenden. Keine Testdaten mit dem echten Bestand zusammenführen.

## 5. Betriebswechsel und Rücknahme

1. Im gesunden Zustand `systemctl start tagwerk-checkpoint.service` und den letzten erfolgreichen Lauf kontrollieren. Für eine unmittelbare Sicherung `CHECKPOINT_DIR=/data/tagwerk-telemetry/checkpoints ./checkpoint.sh save-compose` ausführen. Eine eigenständige Kopie nach dem geprüften Löschkonzept auf getrenntem verschlüsseltem Speicher vorhalten, ältere Generationen verwerfen. Die Uhr und Löschung unabhängig überwachen.
2. `systemctl stop tagwerk-checkpoint.timer tagwerk-checkpoint.service tagwerk-telemetry.service` ausführen. Prüfen, dass nur der Telemetrieeingang geschlossen, die Datenbank gestoppt und der Mapper geschlossen ist. Vorherigen Commit festhalten. Bei einem Rollout die neue Revision gemäß Abschnitt 2 installieren, den freigegebenen Commit anpassen und einmal `storage.py initialize` zur Prüfung ausführen. Beim Wechsel zwischen v1 und v2 zuerst die Offline-Anleitung oben beachten. Bei sonstiger Rücknahme mit `python3 -B deploy.py select "$previous"` auf die vorherige installierte Revision mit identischem Schema wechseln und die Freigabe zurücksetzen. Keinen früheren Datenbestand durch einen Codewechsel zurückspielen.
3. Audit und Freigabe erneut prüfen. Zuerst Dienst, dann Timer starten. Erneut Erreichbarkeit, echten Archivstand, Dashboard-Zugriff, Wartung und unveränderte Bestandsdienste prüfen. Zur dauerhaften Abschaltung beide Units mit `systemctl disable --now tagwerk-telemetry.service tagwerk-checkpoint.timer` deaktivieren und die Freigabedatei aus dem aktiven Pfad nehmen.

## 6. Wiederherstellung und Löschung

Den ersten Sicherungslauf mit leerem Sicherungsordner (nur Empfänger und gegebenenfalls Sperrdatei) bei laufendem Dienst prüfen. Dazu `systemctl start tagwerk-checkpoint.service` ausführen und mit `systemctl show -p Result tagwerk-checkpoint.service` den erfolgreichen Abschluss und anschließend die neue verschlüsselte Datei sowie die Generationsmarke kontrollieren. Eine zweite Ausführung innerhalb von vier Stunden muss beide Dateien unverändert lassen. Niemals für diese Prüfung eine bestehende Sicherung löschen.

Die stündliche System-Unit entfernt abgelaufene Kopien und erneuert sie bei aktivem Dienst nach vier Stunden. Das Skript hält eine verschlüsselte Generation für höchstens zwölf Stunden zur Wiederherstellung zugelassen. Bei einem Ausfall erfolgt die physische Bereinigung beim nächsten Lauf. Keine späteren Systemabbilder, Datei-Snapshots, unkontrollierten Dumps oder WAL-Archive des Telemetriespeichers, der Wiederherstellungsdateien oder der Entsperrmaterialien. Ein leerer Neuaufbau aus Git enthält weder Meldungen noch Schlüssel.

Die Wiederherstellung ist nur aus der letzten gültigen Generation möglich. Niemals eine Datei anhand eines alten Dateinamens oder geänderter Zeitstempel neu zulassen. Beim Verlust des ganzen Mediums ohne verifizierbare aktuelle Generation mit leerem Bestand beginnen. Bei einem Defekt am Betriebssystem mit intaktem Volume dieses öffnen und prüfen, statt es neu anzulegen.

1. Empfang, Timer und Sicherungsdienst anhalten. Die administrative Umgebungsdatei wie in Abschnitt 3 einlesen. Nur die vertrauenswürdige aktuelle Generation zulassen. Auf dem Host `export CHECKPOINT_DIR=/data/tagwerk-telemetry/checkpoints` setzen. Bei einer Löschung zuerst `./checkpoint.sh discard` und alle getrennten Kopien dieser Generation verwerfen. Vor einer Wiederfreigabe eine ausstehende Ersatzdatenbank oder vorherige Datenbank nach Prüfung mit `storage.py discard-candidate` bzw. `storage.py discard-previous` entfernen. Einen betroffenen noch zu löschenden Bestand niemals wieder freigeben. Ein Widerruf auf dem Gerät beendet den weiteren Versand. Es gibt keinen Personenindex für eine automatische rückwirkende Zuordnung.
2. Für den zulässigen Restore die age-Identität ausschließlich über die geschützte Standardeingabe an `./checkpoint.sh verify` und danach erneut an `python3 -B storage.py restore` leiten. Bei Einsatz von SSH ein authentisiertes, nicht protokolliertes Administrationsverfahren verwenden. Kein Schlüssel in der Umgebung oder auf dem Datenbankhost ablegen. Die Prüfung umfasst Frist und Generation. Der Datenstrom wird nur innerhalb des LUKS-Mounts verarbeitet. Die Ersatzdatenbank bleibt getrennt. Wartung, Fristen, Summen und Plausibilität kontrollieren. Vor Freigabe bei Unsicherheit abbrechen.
3. `python3 -B storage.py promote` schaltet die Datenbanken innerhalb einer Transaktion um. Bis zum Abschluss der Prüfung erlaubt `python3 -B storage.py revert` die Rücknahme derselben noch zulässigen Generation. Die jeweils inaktive Datenbank nach der Entscheidung innerhalb der Frist ausdrücklich entfernen. Der Server startet mit einer ausstehenden Ersatz- oder Vorgängerdatenbank nicht. Die logische Löschung ersetzt keine physische Überschreibung von SSD-Blöcken. Zur endgültigen Stilllegung müssen auch Wiederherstellungskopien und Schlüssel kontrolliert vernichtet werden.

## Separater Eingang für den öffentlichen Empfang

Der öffentliche DNS-Name darf nie dem privaten Hauptdienst gehören. Die Registrierung erfolgt einmalig bei gestopptem Empfang. Vorher die bisherige Richtlinie gesichert ablegen und das kostenlose Kontingent prüfen. Für persönliche Geräte bleibt der Zugriff erhalten. Die allgemeine Quellfreigabe für `*` muss durch `autogroup:member` ersetzt sein. Alle weiteren Grants und ACLs auf additive Rechte prüfen. Nur Administratoren dürfen `tag:tagwerk-ingest` vergeben. Dieser Tag benötigt das Attribut `funnel`, aber keine Freigabe zu privaten Zielen. Die Richtlinientests müssen private Ziele aus Sicht des Tags ablehnen und den bisherigen Zugriff der persönlichen Geräte bestätigen.

1. Als root die geprüfte Serverrevision verwenden. Erforderlich sind die statisch gebundene Host-Binärdatei `/usr/sbin/tailscaled`, Docker, Bash, nsenter, iptables und ip6tables. Das im Skript über den Digest festgelegte Alpine-Image mit den Systemzertifikaten vorab laden. Der Einstiegspunkt startet nur den Tailscale-Dienst im Userspace. Es gibt keine veröffentlichten Docker-Ports.
2. Bei der Ersteinrichtung ohne bestehende Instanz und ohne eingehende Freigabe die folgenden Befehle auf einer geschützten Konsole ausführen. Die Anmeldeseite ist vertraulich. Wenn der Tag fehlt, die Anmeldung abbrechen.

```sh
umask 077
install -d -m 0700 /run/tagwerk-pilot /run/tagwerk-pilot/socket
./isolated-edge.sh enroll
tailscale --socket=/run/tagwerk-edge/tailscaled.sock up \
  --hostname=tagwerk-ingest --advertise-tags=tag:tagwerk-ingest \
  --accept-routes=false --accept-dns=false --ssh=false
```

3. Über den separaten Socket mit `status --json` die stabile ID, den Tag und den Namen prüfen. Die Freigabedatei gemäß PILOT.md vorbereiten. Keine Zugangsdaten, IP-Adressen oder Gerätekennungen versionieren. Die separate Identität unter `/var/lib/tagwerk-edge` bleibt auf dem Host und ist wie ein privater Schlüssel zu schützen. Kein automatischer Ersatz bei Zustandsverlust. Den alten Knoten in der Konsole widerrufen und nach Prüfung bewusst neu registrieren.
4. Vor Freigabe die privaten Dienste aus dem isolierten Netz auf Ablehnung und vom Mac und iPhone auf Erreichbarkeit prüfen. Der Netzwerk-Namensraum blockiert private IPv4-Ziele und IPv6 vor dem Start des Dienstes. Für die Kommunikation nach außen bleibt TCP 443 erlaubt, DNS erfolgt über den lokalen Docker-Resolver. Das kann direkte Verbindungen einschränken. Bei einem Fehler keine automatische Öffnung anderer Ports durchführen.
5. Mit `./isolated-edge.sh stop` die manuelle Instanz beenden und das leere Verzeichnis `/run/tagwerk-pilot/socket` mit `rmdir` entfernen. Ab jetzt startet und stoppt die System-Unit die isolierte Instanz zusammen mit dem Empfänger. Ein Neustart muss dieselbe ID und denselben Namen liefern. Vor Produktivbetrieb einen synthetischen Test mit separatem Bestand durchführen.
6. Bei einer Störung zuerst den Empfang stoppen und die Freigabedatei gesichert aus dem Startpfad nehmen. Nur die dedizierte Instanz stoppen. Vor einer Rückkehr zur vorherigen Netzrichtlinie den neuen Knoten aus dem Tailnet entfernen, da er sonst die alte allgemeine Freigabe erhalten würde. Niemals auf einen öffentlichen Eingang über das Hauptgerät zurückfallen.
