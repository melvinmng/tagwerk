# Jira Cloud für Tagwerk einrichten

Der Dienst übernimmt den Teil von [Atlassian OAuth 2.0 mit Benutzerzustimmung](https://developer.atlassian.com/cloud/jira/platform/oauth-2-3lo-apps/), für den Atlassian ein Client-Secret verlangt. Er verarbeitet die Anmeldung und die Token-Erneuerung. Die App ruft Vorgänge und Projektdaten direkt über `api.atlassian.com` ab. Verwende für eine verteilte App eine gemeinsame Anwendungsregistrierung gemäß [Atlassians Vorgaben für Cloud-Apps](https://developer.atlassian.com/cloud/jira/platform/basic-auth-for-rest-apis/).

## Anmeldung auf dem iPhone

Ist ein Dienst voreingestellt, tippe unter **Einstellungen → Remote · Jira** auf **Mit Jira anmelden**. Andernfalls wähle **Jira-Anmeldung einrichten**, gib die HTTPS-Adresse deines vertrauenswürdigen Betreibers ein und tippe auf **Dienst prüfen**. Kontrolliere Host und Rechte. Eine erfolgreiche technische Prüfung bestätigt keine Vertrauenswürdigkeit. Bestätige die Auswahl und melde dich im Systembrowser bei Atlassian an. Wähle bei Bedarf deine Jira-Instanz aus.

Die App hält die Sitzung und den zugehörigen Dienst im gerätegebundenen Schlüsselbund. Sie erneuert abgelaufene Zugriffstokens. Nach einem Neustart des iPhones entsperre es einmal. Bei einer Netzstörung überprüfe zuerst die Erreichbarkeit des Dienstes. Abmelden, ein widerrufener oder abgelaufener Zugriff oder ein bewusster Dienstwechsel erfordern eine neue Anmeldung. Eine geänderte Standardadresse in einer neuen App-Version bekommt keine alten Tokens.

## Einmalige Einrichtung durch den Betreiber

Die Vorlage ist für den Betreiber einer Installation bestimmt. Eine Organisation betreibt eine gemeinsame Integration für ihre Benutzer. Die persönliche Anmeldung aller Nutzer erfolgt bei Atlassian. Verlange weder API-Tokens noch eigene OAuth-Registrierungen von einzelnen App-Nutzern. Die ZIP-Datei enthält keine produktiven Adressen, Schlüssel oder Konten. Alle Befehle setzen das entpackte Verzeichnis als Arbeitsordner voraus.

1. Reserviere einen eigenen HTTPS-Host mit gültigem Zertifikat auf Port 443. `login.example.org` ist hier ein Platzhalter. Verwende keine weiteren Anwendungen unter diesem Host. Bei einem privaten Netz müssen Browser und App den Host auf dem iPhone auch für spätere Sitzungserneuerungen erreichen können.
2. Prüfe zuerst in der [Atlassian Developer Console](https://developer.atlassian.com/console/myapps/), ob eine OAuth-2.0-Integration für Tagwerk existiert. Verwende die bestehende Registrierung, wenn sie zu diesem Dienst gehört. Prüfe die Verwendung durch andere Installationen vor einer Änderung. Für den Kontoinhaber kann die Integration privat bleiben. Sollen weitere Personen ihre eigenen Konten verbinden, muss der Betreiber die [Freigabe der Integration](https://developer.atlassian.com/cloud/jira/platform/oauth-2-3lo-apps/#distributing-your-oauth-2-0-3lo-apps) unter **Distribution → Enable sharing** genehmigen und einrichten. Beachte die Zugriffsrichtlinien der Organisation. Eine private Netzwerkadresse bleibt nur innerhalb des jeweiligen Netzes erreichbar.
3. Hinterlege als **Callback URL** exakt den Wert von `JIRA_ORIGIN` gefolgt von `/callback`, im Beispiel also **`https://login.example.org/callback`**. Die interne Rückkehr vom Dienst zur App lautet `tagwerk://jira/callback`. In Atlassian gehört ausschließlich die HTTPS-Adresse. Aktiviere nur die für das gewählte Profil bestätigten API-Berechtigungen aus der Tabelle.
4. Nutze eine unterstützte Node.js-LTS-Version ab 22. Der Prozess benötigt keine externen Pakete. Übergib `JIRA_ORIGIN=https://login.example.org` ohne abschließenden Schrägstrich und das Zugriffsprofil über die Laufzeitkonfiguration. Stelle `JIRA_CLIENT_ID` und `JIRA_CLIENT_SECRET` aus der Geheimnisverwaltung nur dem Dienst bereit. Übergib die Werte weder als Kommandozeilenargumente noch an das App-Buildsystem. Der Startbefehl für eine direkt verwaltete Installation lautet `node server.mjs`. Für systemd folge der Anleitung unten.
5. Schalte einen TLS-Reverse-Proxy vor den auf `127.0.0.1:8080` gebundenen Dienst. Über `PORT` kann der lokale Port geändert werden. Leite ausschließlich `GET /authorize`, `GET /callback`, `POST /exchange` und `POST /refresh` an genau eine Instanz weiter. Der Proxy muss `Set-Cookie`, das Cookie im Callback und die Redirects unverändert durchreichen. Deaktiviere Caching, Retries von POST-Anfragen und die Protokollierung von Querystrings, Cookies, Location-Headern sowie Anfrage- und Antwortinhalten auf allen Ebenen. Begrenze Anfrageraten und die Größe der POST-Nutzdaten auf 16 KiB. Prüfe, dass keine Diagnose- oder Telemetriedaten Anmeldeinformationen enthalten.
6. Prüfe den Dienst wie unten beschrieben. Teile ausschließlich die HTTPS-Adresse mit den berechtigten Nutzern. Sie können diese in Tagwerk eintragen. Eine App-Installation mit vorgegebenem Dienst verwendet die Xcode-Buildeinstellung `JIRA_OAUTH_ORIGIN=https://login.example.org`. Ein persönlicher Dienst gehört niemals als Vorgabe in einen allgemein verteilten Build.

## Berechtigungen je Funktion

Ohne weitere Einstellungen fordert der Dienst nur Lesezugriff auf Jira Platform und die Erneuerung der Sitzung an. Die folgenden Optionen sind unabhängig voneinander. Der Dienst verwirft ungültige Einstellungen beim Start. Nach einer Änderung des Profils ist eine neue Anmeldung erforderlich. Bereits ausgestellte Freigaben können bei Atlassian weiterbestehen. Prüfe sie bei einer Einschränkung unter [Verbundene Apps](https://id.atlassian.com/manage-profile/apps) und widerrufe sie bei Bedarf.

| Einstellung | Scope | Verwendung |
|---|---|---|
| Grundzugriff | `read:jira-user` | `GET /rest/api/3/myself` und Suche nach zuweisbaren Personen |
| Grundzugriff | `read:jira-work` | Projekte, Filter, JQL-Suche, Vorgänge, Berechtigungen, Status, Übergänge und Erstellungsmetadaten |
| Nur in der Autorisierungsanfrage | `offline_access` | Rotierendes Refresh-Token für die Sitzung im Schlüsselbund |
| `JIRA_BOARD_ACCESS=read` | `read:board-scope:jira-software`, `read:project:jira` und `read:issue-details:jira` | Board-Liste über `GET /rest/agile/1.0/board` und Vorgänge über `GET /rest/software/1.0/board/{boardId}/issue` |
| `JIRA_BOARD_ACCESS=configuration` | Zusätzlich `read:board-scope.admin:jira-software` | `GET /rest/agile/1.0/board/{boardId}/configuration` liest die Zuordnung der Spalten und das Schätzfeld. Die App ändert keine Board-Einstellungen. |
| `JIRA_ISSUE_ACCESS=write` | Zusätzlich `write:jira-work` | Vorgänge anlegen und bearbeiten, Übergänge ausführen und Kommentare hinzufügen. Der klassische Scope umfasst auch Löschrechte, soweit das Konto diese besitzt. Tagwerk löscht keine Jira-Vorgänge. |

Die Standardwerte lauten `JIRA_ISSUE_ACCESS=read` und `JIRA_BOARD_ACCESS=none`. Projekte und gespeicherte Filter funktionieren damit ohne Jira Software. Das Profil `read` für Boards verwendet bei fehlender Konfiguration die Statuswerte der Vorgänge. Im Lesemodus bleibt lokale Planung möglich. Die App wertet die von `accessible-resources` gemeldeten Freigaben pro Instanz und bei Schreibvorgängen zusätzlich die Rechte am konkreten Vorgang aus.

Die [globale Prioritätensuche](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-priorities/#api-rest-api-3-priority-search-get) verlangt `manage:jira-configuration`. Tagwerk nutzt stattdessen die Priorität des Vorgangs und die erlaubten Werte aus den Bearbeitungs- und Erstellungsfeldern. Ohne bekannte Reihenfolge bleibt der native Wert sichtbar. Weder Jira-Konfigurationsrechte noch Rechte zur Projektverwaltung werden benötigt. Maßgeblich sind [Jira Platform](https://developer.atlassian.com/cloud/jira/platform/scopes-for-oauth-2-3LO-and-forge-apps/), die [Board-Endpunkte](https://developer.atlassian.com/cloud/jira/software/rest/api-group-board/) und [Atlassians Ablauf für Sitzungserneuerung](https://developer.atlassian.com/cloud/jira/platform/oauth-2-3lo-apps/).

## Betrieb als Linux-Benutzerdienst

Die Vorlage [tagwerk-jira-oauth.service](tagwerk-jira-oauth.service) nutzt `~/10_projects/tagwerk-jira-oauth` als privates Verzeichnis außerhalb des Git-Checkouts. Lege dort nur `server.mjs`, `config.mjs`, `preflight.mjs`, die Unit und `service.conf` sowie das Unterverzeichnis `credentials` ab. Verwende Modus 700 für die Verzeichnisse und 600 für die Dateien. Eine Beispielkonfiguration für lesenden Zugriff mit Board-Liste lautet

```ini
JIRA_ORIGIN=https://login.example.org
JIRA_ISSUE_ACCESS=read
JIRA_BOARD_ACCESS=read
PORT=18080
```

In `credentials` liegen nur `JIRA_CLIENT_ID.cred` und `JIRA_CLIENT_SECRET.cred`. Verschlüssele jeden Wert direkt aus dem geschützten Eingabestrom mit `systemd-creds encrypt --user --name=JIRA_CLIENT_SECRET - credentials/JIRA_CLIENT_SECRET.cred` beziehungsweise dem entsprechenden Namen für die Client-ID. Übergib keine Geheimnisse in der Shell-Historie, in der Unit oder in `service.conf`. Die Unit entschlüsselt die Dateien über eine Pipe im laufenden Benutzerprozess. Die Verschlüsselung ist an den Rechner und den Benutzer gebunden. Andere Installationen können einen privaten systemd-Laufzeitordner über `CREDENTIALS_DIRECTORY` oder einen verwalteten Secret-Injektor verwenden.

Prüfe die Vorlage mit `systemd-analyze --user verify ./tagwerk-jira-oauth.service`. Der freigegebene Dienst benötigt genau eine Instanz. Zum Start dient `systemctl --user enable --now "$PWD/tagwerk-jira-oauth.service"`, zum Beenden `systemctl --user disable --now tagwerk-jira-oauth.service`. Erst ein separat eingerichteter TLS-Proxy macht den an Loopback gebundenen Prozess für das iPhone erreichbar.

### Beispiel für die Bereitstellung

Verwende einen eigenen, unprivilegierten Benutzer auf einem verwalteten Linux-Host. Prüfe mit `node --version` und `systemd-creds --help` die Voraussetzungen. Die Unit erwartet `/usr/bin/node` und die benutzergebundene Option [`systemd-creds --user`](https://www.freedesktop.org/software/systemd/man/latest/systemd-creds.html). Ersetze den Beispielhost in `service.conf` und passe das Rechteprofil an. Bei einer bestehenden Installation prüfe vor dem Austausch von Dateien, welche Einstellungen und Schlüssel bereits bestehen.

```sh
umask 077
install -d -m 700 "$HOME/10_projects/tagwerk-jira-oauth/credentials"
install -m 600 server.mjs config.mjs preflight.mjs tagwerk-jira-oauth.service "$HOME/10_projects/tagwerk-jira-oauth/"
install -m 600 service.conf.example "$HOME/10_projects/tagwerk-jira-oauth/service.conf"
cd "$HOME/10_projects/tagwerk-jira-oauth"
${EDITOR:-vi} service.conf
systemd-ask-password 'Atlassian client ID' | systemd-creds encrypt --user --name=JIRA_CLIENT_ID - credentials/JIRA_CLIENT_ID.cred
systemd-ask-password 'Atlassian client secret' | systemd-creds encrypt --user --name=JIRA_CLIENT_SECRET - credentials/JIRA_CLIENT_SECRET.cred
systemd-analyze --user verify ./tagwerk-jira-oauth.service
systemctl --user enable --now "$PWD/tagwerk-jira-oauth.service"
systemctl --user is-active tagwerk-jira-oauth.service
```

Der Dienst muss auch ohne interaktive Anmeldung laufen können. Stimme die dafür erforderlichen Einstellungen mit dem Host-Betreiber ab. `nginx.conf.example` zeigt einen eigenen TLS-Host mit Größen- und [Ratenbegrenzung](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html). Passe DNS, Zertifikate, Port und Zugriffsgrenzen an, prüfe die Konfiguration mit `nginx -t` und aktiviere sie erst nach Freigabe. Beachte die [Weiterleitung der ursprünglichen URI](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass). Für ein privates Netz beschränke zusätzlich den Netzwerkzugriff. Gib nur die benötigten Routen frei.

## Ablauf und Grenzen

- Der Systembrowser öffnet eine zufällige Anmeldeanfrage. Ein zweiter Statuswert und ein geschütztes kurzlebiges Browser-Cookie binden den Atlassian-Callback an den Browser. Die Rückkehr zu `tagwerk://jira/callback` enthält nur den Status und ein Einmalticket oder eine Ablehnung.
- Ein Einmalticket gilt höchstens 90 Sekunden und erfordert den zur SHA-256-Challenge passenden Verifier der App. Die App erhält das Token-Paar erst per HTTPS-POST. Diese Bindung gilt zwischen App und Dienst. Gegenüber Atlassian führt der Dienst den vertraulichen Code-Tausch mit Client-Secret aus.
- Die Zuordnungen liegen ausschließlich im Arbeitsspeicher. Eine Anmeldung läuft nach zehn Minuten ab. Ein Neustart verwirft offene Anmeldungen, vorhandene Geräte können ihre Tokens weiter erneuern. Für mehrere Replikate ist ein gemeinsamer, atomar konsumierbarer Ticketspeicher nötig.
- Nur die App hält die rotierenden Tokens dauerhaft im gerätegebundenen Schlüsselbund. Sie prüft bei der Erneuerung die ursprüngliche Dienstadresse. Ein Hostwechsel erfordert eine neue Anmeldung. Bei kompromittiertem Secret muss der Betreiber es bei Atlassian rotieren und betroffene Freigaben überprüfen.
- Beachte vor der Freigabe die [Vorgaben zu personenbezogenen Daten](https://developer.atlassian.com/cloud/jira/platform/user-privacy-developer-guide/). Der Dienst betreibt kein Profilverzeichnis. Die Geräte halten Aufgabentexte und Projektdaten lokal vor. Jira-Anzeigenamen und Account-IDs werden aus den Cachedateien entfernt. Vom Nutzer gespeicherte Inhalte wie eigene Notizen, Kalendertermine und Chats können weiterhin personenbezogene Angaben enthalten.

## Abnahme ohne echte Schreibzugriffe

Die separat im Quellrepository enthaltenen Tests in `server.test.mjs` verwenden ausschließlich einen lokalen Testserver mit ersetztem Token-Endpunkt. Der CI-Job **Script tests** startet sie über `scripts/tests/jira-oauth.zsh`. Die App- und UI-Tests verwenden ausschließlich synthetische Antworten.

Prüfe die echte HTTPS-Adresse von einem Gerät mit demselben Netzzugang wie das iPhone. Übergib ausschließlich die gewünschte Adresse und das bestätigte Zugriffsprofil.

```sh
JIRA_ORIGIN=https://login.example.org JIRA_BOARD_ACCESS=read JIRA_ISSUE_ACCESS=read \
  node preflight.mjs
```

Die Prüfung folgt keiner Weiterleitung zu Atlassian. Sie vergleicht Ziel, Callback und Scopes, prüft Cookie-Bindung und einmaligen Abbruch und schickt leere JSON-Objekte an die beiden POST-Routen. Sie gibt keine Anfrageparameter aus. Sie prüft weder die Gültigkeit des Client-Secrets noch die Registrierung bei Atlassian. Dafür ist eine echte Anmeldung mit Zustimmung des Kontoinhabers nötig. Der [interne TestFlight-Upload](../../scripts/README.md#testflight-upload-auf-dem-mac) wiederholt die Prüfung vor dem Archivieren und vor dem Upload.

Bei einer eingerichteten Testinstanz zunächst Anmeldung, Wahl der Instanz, Katalog, einen sichtbaren Vorgang und Abmeldung prüfen. Nach einem Kaltstart müssen Instanz und Auswahl erhalten bleiben. Prüfe zusätzlich eine abgelehnte Freigabe, fehlende Board-Rechte und die Rückkehr aus dem Offlinebetrieb. Reale Schreiboperationen sind für diese Prüfungen nicht erforderlich.
