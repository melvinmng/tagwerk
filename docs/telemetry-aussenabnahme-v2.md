# Außenabnahme des Telemetrie-Eingangs für Schema 2

Am 31. Dezember 2026 wurde auf dem Pi ausschließlich der synthetische Testbestand verwendet. Die Kennung `1.0:43:v2` ist fiktiv. Die Prüfung umfasst weder die Freigabe eines Builds noch den Versand einer signierten App oder die Einwilligung realer Tester.

## Geprüfter Stand

- Commit `4a8e8731ad1dc91039244e27432b7a5f67ee6674`, Git-Baum von `services/telemetry` gleich `19350ba81857645a3ee26f1797dfa73ffe1b09ba`. Der Installer prüfte die 69 Dateien sowie die Images und Systemdienste. Bei jeder Änderung des Backend-Baums die betroffenen Prüfungen vor Auslieferung wiederholen.
- [Prüfprogramm](../services/telemetry/external_check.py) mit SHA-256 `60735c014b22ffb384d24e76ab42d4b807fa6edf65edef0052128a58037e82f2`. Aufruf von `probe(host, 2)` mit öffentlicher DNS-Auflösung über HTTPS und festem öffentlichem Verbindungsziel. Hostname und Zertifikatskette wurden über den TLS-Standardkontext geprüft.
- Linux-Container ohne eigenen Tailscale-Client auf einem Mac mit Tailscale. Drei öffentliche IPv4-Relays, Test über die erste Adresse. Kein unabhängiger Mobilfunk- oder iPhone-Test. Nur die getrennte Eingangsidentität verwendete eine öffentliche Route. Die Telemetrieauswertung blieb gesperrt.

## Ergebnisse

1. Im separaten verschlüsselten Bestand blieben nach Vorwärtsmigration, Rückmigration und erneuter Vorwärtsmigration jeweils 49 Ereignisse aus 25 Sitzungen erhalten. Die Rückmigration erfolgte vor dem ersten V2-Eingang. Solange V2-Daten vorhanden sind, ist ein Downgrade gesperrt.
2. Port 443 lieferte keine TLS-Verbindung. Über HTTPS auf Port 10000 lieferten die geprüften fremden Pfade einschließlich Dashboard und Jira 404, Pfadwechsel und Query-Parameter 400, GET am Eingang 405, Versand ohne Ticket 403, 8.193 Byte 413 und ein unbekanntes Feld 400.
3. Ticket 200, Versand 204, Wiederverwendung des Tickets 409, identischer Batch mit neuem Ticket 204. Die begrenzte Drosselungsprobe erreichte 429. Anschließend lagen 51 Ereignisse aus 26 Sitzungen vor, darunter jeweils genau einmal `v2day_generated` und `v2focus_start`. Die Berichtsrolle hatte kein direktes Leserecht auf Rohdaten. Keine V2-Zeilen in den Tages- und Monatsberichten.
4. Sechs Verbindungsversuche aus dem separaten Netzwerk-Namespace zum privaten Hauptknoten scheiterten. Über den getrennten Tailscale-Client liefen sechs Versuche ins Zeitlimit. Ein Zeitlimit allein belegt keine bestimmte Sperrursache. Die privaten T3-Verbindungen auf dem Mac lieferten vor und während der Probe jeweils HTTP 200 über die Direktadresse und über HTTPS.
5. Nach Schließen des Eingangs entstand ein frischer PostgreSQL-Dump im verschlüsselten Testvolume. Die Funktion `storage.restore` legte eine getrennte Kandidatendatenbank an, übernahm das Schema und spielte die Daten ein. Nach der Wartung stimmten die geprüften Anzahlen überein (51 Ereignisse, 26 Sitzungen, zwei V2-Ereignisse). Anschließend wurde ausschließlich die Kandidatendatenbank entfernt. Das prüft den Datenbank-Restore, nicht die Entschlüsselung eines ausgelagerten Backups oder einen vollständigen Host-Wiederaufbau.
6. Um 02:57 Uhr MEZ lief wieder der geprüfte [Standby](../services/telemetry-standby/README.md) mit V1-Revision `f9b57bb5ecb1e8eab200649632a8e0f0285d9079`, aktivem Watchdog und null automatischen Neustarts. Auf allen drei Relay-Adressen antwortete der Eingang über TLS 1.3 mit 503 ohne Ticket. Die privaten T3-Wege lieferten erneut HTTP 200. Der Hauptknoten hatte keinen öffentlichen Funnel. Der Produktionsspeicher blieb verschlossen und seine SHA-256-Prüfsumme unverändert. Keine Freigabedatei, kein aktiver Produktions- oder Checkpoint-Dienst.

Vor produktiver Nutzung sind insbesondere die Prüfung der endgültigen App-Fassung, des signierten Archivs und der exakten Release-Kennung, die gesonderte Produktionsmigration und der Versand nach freiwilliger Einwilligung noch offen. Der synthetische Bestand darf nicht in den produktiven Bestand übergehen.
