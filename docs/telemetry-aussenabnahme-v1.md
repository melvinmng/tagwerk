# Außenabnahme des Telemetrie-Eingangs für Schema 1

Am 30. Dezember 2026 gegen 23:51–23:55 Uhr (Europe/Berlin) erreichte ein synthetischer Client den isolierten Pi-Eingang über das öffentliche Relay. Der Versuch verwendete ausschließlich die fiktive Kennung **1.0:42**. Er belegt weder einen Versand aus einer signierten App noch eine Freigabe für Build 21, Build 22, PR #766 oder Schema 2.

## Prüfaufbau

- Auf dem Pi geprüfter Stand `f9b57bb5ecb1e8eab200649632a8e0f0285d9079`. Der Abgleich der 65 Dateien, der Dienste und der Images war erfolgreich. Der temporäre systemd-Dienst nutzte eigene Zugangsdaten, einen verschlüsselten synthetischen Bestand, die Startprüfung und eine maximale Laufzeit von 600 Sekunden. Beim erneuten Start blieben Tag und Identität des separaten Eingangs erhalten.
- Prüfprogramm [external_check.py](../services/telemetry/external_check.py) am genannten Commit, SHA-256 `a574a5625d114d78a0512c891fed6bb5113da090a0b9b4211b6ff07ffe16850d`. Nachprüfbar mit `git show f9b57bb5ecb1e8eab200649632a8e0f0285d9079:services/telemetry/external_check.py | shasum -a 256`.
- Linux-Container unter Docker Desktop auf dem Mac, Image `python:3.13-alpine@sha256:2dafa4c95926379dcc636436837cce19e084c7c42cf65f141e011529febca06e`. Der Mac nutzte Tailscale, der Container hatte keinen eigenen Tailscale-Client. Öffentliches DNS über HTTPS lieferte drei Relay-Adressen. Der Aufruf von `probe` legte die Verbindung auf eine geprüfte öffentliche Adresse fest und behielt die TLS-Prüfung von Hostname und Zertifikatskette bei. Diese Messung erfolgte lokal, ohne eigenen CI-Lauf oder unabhängiges Mobilfunkgerät.

## Beobachtungen

| Prüfung | Ergebnis |
| --- | --- |
| Öffentlicher TLS-Verbindungsaufbau | Auf der geprüften Adresse scheiterte Port 443. Port 10000 handelte TLS 1.3 aus. |
| GET am Eingang, POST ohne Ticket | HTTP 405 bzw. 403 |
| 8.193 Byte, unbekanntes Feld | HTTP 413 bzw. 400 |
| Fremde Pfade einschließlich /, /ready, /api/report, /status, /jira und /v1/events/ | HTTP 404. Pfadwechsel und Query-Parameter ergaben HTTP 400. |
| Ticket, erster POST an /v1/events, erneuter Einsatz desselben Tickets | HTTP 200, 204, 409 |
| Derselbe Stapel mit neuem Ticket | HTTP 204. Insgesamt stieg die Zahl der Ereignisse von 47 auf 49 und die der Sitzungen von 24 auf 25. Alle Ereignisse gehörten zum Testbuild. |
| Drosselung | HTTP 429 |
| Berichtsrolle | Kein direktes Leserecht auf Rohdaten. Die zwei Tageszeilen mit Summe 20 blieben unverändert. Eine Aktualisierung der Dashboard-Aggregate ist damit offen. |

Sechs private Verbindungsziele waren sowohl aus der isolierten Netzwerkumgebung als auch über den separaten Tailscale-Client unerreichbar. Der Hauptknoten blieb privat. Am Mac antwortete der private T3-Endpunkt vor, während und nach dem Test über die direkte Tailnet-Verbindung und über HTTPS mit HTTP 200. Das Zertifikat war gültig. Der Samba-Port war erreichbar. Auf dem iPhone funktionierte die direkte private Kopplung. Der bisherige HTTPS-Name wurde dort nicht erneut bestätigt.

## Abschluss und Grenzen

Die Wartung lief erfolgreich. Die Prüfsumme der separaten synthetischen Sicherung stimmte. Nach der Offline-Entschlüsselung konnte pg_restore das Archiv vollständig lesen. Ein erneutes Einspielen in eine leere Datenbank fand nicht statt. Die Warnung von age zur fehlenden Post-Quanten-Sicherheit blieb bestehen.

Nach Dienstende kam auf keiner der drei Relay-Adressen eine TLS-Verbindung auf Port 10000 zustande. Der getrennte Produktionsbestand wurde ohne Netzwerkdienst geprüft. In samples, budget, daily und monthly standen jeweils null Zeilen. Beide Volumes wurden geschlossen. Es lag keine Archivfreigabe vor.

Vor Schema 2 die Außenabnahme am tatsächlich installierten finalen Stand wiederholen. Dabei Migration und Rücknahme, Wiederherstellung, Aggregation und die Trennung der Bestände prüfen. Für den ersten regulären Versand sind zusätzlich das konkrete signierte Archiv mit Version, Buildnummer und Commit, die veröffentlichten Datenschutzhinweise und die freiwillige Einwilligung je Zweck maßgeblich. Der Test mit fiktiver Buildnummer ersetzt keine dieser Prüfungen.
