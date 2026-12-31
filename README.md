# Tagwerk

Tagwerk ist eine iPhone-App für Tagesplanung, Aufgaben und persönliche Routinen – lokal nutzbar ohne eigenes Tagwerk-Konto. Sie vereint lokale Aufgaben, Apple Erinnerungen, GitHub-Projects und Jira Cloud mit Kalender-Zeitblöcken (regelbasierter Tagesplaner, Terminprobe, Fahrzeiten und optionale KI-Planung mit ChatGPT oder lokalen Apple-Foundation-Modellen), Fokus-Timer mit App-Sperre, Erfassung von Ernährung, Wasser, Gewicht, Training und Gewohnheiten (mit Apple Health), Routinen, Notizen samt Anhängen und Rezepten, Einkaufsliste, Wecker mit Weckmissionen, Freunde-Ampel, Finanzen sowie iCloud-Synchronisation und optional verschlüsselten lokalen Sicherungen. Den Entwicklungsstand findest du in [TODO.md](TODO.md).

## Tagwerk auf deinem iPhone installieren

Du brauchst einen Mac mit Apple-Chip und **macOS Tahoe 26.6 oder neuer**, ein iPhone mit **iOS 27.0 oder neuer**, ein USB-Datenkabel und ein **Apple-Developer-Team** mit Unterstützung für Family Controls und App Groups. Die Anleitung verwendet **Xcode 27.2**. Das bisher verwendete kostenlose Personal Team enthält die benötigte Berechtigung für Family Controls nicht. [Xcode-Systemanforderungen](https://developer.apple.com/xcode/system-requirements/) · [Apple-Account und Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account/)

### 1. Xcode und XcodeGen auf dem Mac installieren

1. Lade **Xcode 27.2** aus dem Mac App Store oder von Apple Developer. Lege die App als **Xcode.app** unter **Programme** ab. Die Skripte verwenden den Pfad `/Applications/Xcode.app`. [Xcode-Downloads](https://developer.apple.com/xcode/)
2. Öffne Xcode, akzeptiere die Lizenz und installiere beim ersten Start die benötigten Komponenten für **iOS**. Falls der Dialog bereits geschlossen ist, findest du sie unter **Xcode → Settings → Components**. [Xcode-Komponenten installieren](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)
3. Öffne **Xcode → Settings → Accounts** und füge deinen eigenen Apple Account hinzu. In **Xcode → Settings → Locations** wählst du unter **Command Line Tools** deine Xcode-Version aus.
4. Installiere **Homebrew**, falls `brew --version` noch nicht funktioniert. Übernimm die angezeigten **Next steps** des Installers, damit `brew` im Terminal verfügbar ist. [Homebrew installieren](https://brew.sh/)
5. Öffne **Terminal** und führe diese Befehle aus. Der letzte Befehl sollte die installierte Xcode-Version anzeigen.

   ```zsh
   brew install xcodegen
   xcodegen --version
   xcodebuild -version
   ```

### 2. Quellcode laden und iPhone koppeln

Kopiere die Befehle ins Terminal. Der Klon liegt außerhalb von iCloud Drive, damit der Hintergrundprozess später darauf zugreifen kann. GitHub erlaubt den Download aus dem öffentlichen Repository ohne Anmeldung. Wenn du auch die Quelle für künftige Builds selbst verwalten möchtest, kannst du die URL durch die HTTPS-URL deines eigenen öffentlichen Forks ersetzen.

```zsh
mkdir -p "$HOME/Library/Developer/Tagwerk"
git clone --branch main https://github.com/melvinmng/tagwerk.git "$HOME/Library/Developer/Tagwerk/src"
cd "$HOME/Library/Developer/Tagwerk/src"
(cd app && xcodegen)
open app/Tagwerk.xcodeproj
```

1. Verbinde dein entsperrtes iPhone per USB mit dem Mac. Bestätige eventuelle Rückfragen auf dem Mac und auf dem iPhone **Diesem Computer vertrauen**.
2. Öffne in Xcode **Xcode → Open Developer Tool → Device Hub** und wähle das iPhone. Folge den Anweisungen zur Kopplung und warte, bis das Gerät einsatzbereit ist. [Geräte in Xcode koppeln](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)
3. Aktiviere auf dem iPhone **Einstellungen → Datenschutz & Sicherheit → Entwicklermodus**. Starte das iPhone über den Dialog neu und bestätige anschließend die Aktivierung. Falls der Menüpunkt fehlt, beginne zuerst die Kopplung in Xcode. [Entwicklermodus aktivieren](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

### 3. App zum ersten Mal starten

1. Wähle im Xcode-Projektnavigator das Projekt **Tagwerk** und unter **Targets** den Eintrag **Tagwerk**. Öffne **Signing & Capabilities** und setze in den **Build Settings** des Projekts `TAGWERK_BUNDLE_ID` auf eine eigene eindeutige App-ID, zum Beispiel `local.tagwerk.anna-47f2`. Verwende in deinem Wert nur Buchstaben, Ziffern, Punkte und Bindestriche. Falls Xcode meldet, dass die ID schon vergeben ist, wähle einen anderen Suffix.
2. Aktiviere **Automatically manage signing** und wähle für die App und ihre Erweiterungen dasselbe Team. Prüfe für `Tagwerk` und `TagwerkFocusMonitor` die Capability **Family Controls** und die gemeinsame App Group `group.<Bundle-ID>`. Die Erweiterung verwendet `<Bundle-ID>.focusmonitor`. Beide Profile müssen die Berechtigung enthalten. Für TestFlight und den App Store benötigt das Team zusätzlich Apples Freigabe zur Distribution. [Family Controls in Xcode konfigurieren](https://developer.apple.com/documentation/xcode/configuring-family-controls)
3. Wähle oben in Xcode das Scheme **Tagwerk** und dein **physisches iPhone** als Ziel. Starte den Build über ▶ oder **⌘R**. Xcode erstellt das Signierzertifikat und das Installationsprofil für dein Team. Falls das iPhone dem Entwickler erst vertrauen muss, wähle deinen Eintrag unter **Einstellungen → Allgemein → VPN & Geräteverwaltung** und folge dem Dialog.
4. Öffne Tagwerk auf dem iPhone und folge der Einrichtung. Erlaube den Zugriff auf Erinnerungen und Kalender nach Bedarf. Wähle bei GitHub zunächst **Überspringen**. Sobald die Aufgabenansicht erscheint, kannst du eine lokale Aufgabe anlegen und damit die Installation prüfen.

### 4. Geräte-ID und Signierung für den Hintergrundbetrieb speichern

Xcode hat deine Auswahl im erzeugten Projekt gespeichert. Lies die Werte aus, **bevor du XcodeGen erneut ausführst**. Führe diesen Block mit angeschlossenem iPhone im Terminal aus.

```zsh
cd "$HOME/Library/Developer/Tagwerk/src"
xcodebuild -project app/Tagwerk.xcodeproj -target Tagwerk -configuration Debug -showBuildSettings \
  | awk '$1 == "DEVELOPMENT_TEAM" || $1 == "PRODUCT_BUNDLE_IDENTIFIER"'
xcrun xctrace list devices
```

- `DEVELOPMENT_TEAM` ist die zehnstellige ID deines Entwicklungsteams.
- `PRODUCT_BUNDLE_IDENTIFIER` ist die App-ID, die du in Xcode eingetragen hast.
- `DEVICE_ID` ist die Geräte-ID (UDID) deines iPhones. Kopiere in der Ausgabe unter **Devices** die Kennung in der letzten Klammer hinter dem Namen deines iPhones.

Lege die lokale Konfiguration an.

```zsh
mkdir -p "$HOME/Library/Application Support/Tagwerk"
nano "$HOME/Library/Application Support/Tagwerk/config"
```

Füge die drei Zeilen ein und ersetze **alle Beispielwerte** durch deine eigenen Werte. Die Werte stehen direkt hinter dem Gleichheitszeichen. Speichere mit **Ctrl+O**, bestätige mit **Enter** und beende den Editor mit **Ctrl+X**.

```zsh
DEVICE_ID=DEINE_IPHONE_UDID
DEVELOPMENT_TEAM=DEINE_TEAM_ID
TAGWERK_BUNDLE_ID=local.tagwerk.anna-47f2
```

Behalte bei Neuinstallationen dasselbe Team und dieselbe Bundle-ID bei. Unter dieser Identität installiert iOS neue Builds als Update, sodass deine lokalen App-Daten erhalten bleiben. Die Konfiguration liegt in deinem Benutzerordner außerhalb des Git-Klons.

### 5. Automatische Erneuerung aktivieren

Das mitgelieferte Skript prüft die Restlaufzeit bei der Mac-Anmeldung und anschließend einmal pro Stunde. Bei weniger als drei Tagen Restlaufzeit erstellt es mit Xcode ein neues Profil und installiert die App erneut. Der Mac muss dafür angemeldet und wach sein. Das iPhone muss per USB oder im selben WLAN für Xcode erreichbar sein. Bei abgelaufenem Profil kannst du die App mit demselben Team und derselben Bundle-ID erneut installieren und wieder öffnen.

1. Teste zuerst mit angeschlossenem iPhone. Der erste Befehl zeigt die Erreichbarkeit an. Der zweite baut und installiert Tagwerk mit der lokalen Konfiguration.

   ```zsh
   cd "$HOME/Library/Developer/Tagwerk/src"
   scripts/refresh-install.sh --dry-run
   scripts/refresh-install.sh --force
   tail "$HOME/Library/Logs/Tagwerk/refresh.log"
   ```

   Im Protokoll sollte `install: ok` mit einem Ablaufdatum stehen. Öffne Tagwerk und prüfe, ob deine lokale Testaufgabe noch da ist. Falls der Schlüsselbund nach Zugriff durch `codesign` auf deinen Signierschlüssel fragt, wähle **Immer erlauben**, damit auch der Hintergrundprozess signieren kann.

2. Für den Betrieb ohne Kabel verbinde Mac und iPhone mit demselben WLAN. Ziehe das USB-Kabel ab und wiederhole `scripts/refresh-install.sh --dry-run`. Erwartet wird `device: reachable`. Falls nötig, öffne den **Device Hub** und kopple das iPhone über **+ → Pair Nearby Device** im WLAN oder nutze die Kabelverbindung weiter. [Drahtlose Kopplung in Xcode](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)

3. Installiere den mitgelieferten LaunchAgent. Er startet das Skript in deinem macOS-Benutzerkonto. Führe diesen Block aus dem Git-Klon aus.

   ```zsh
   mkdir -p "$HOME/Library/LaunchAgents"
   cp scripts/de.tagwerk.refresh.plist "$HOME/Library/LaunchAgents/"
   launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/de.tagwerk.refresh.plist"
   launchctl print "gui/$(id -u)/de.tagwerk.refresh"
   ```

   `launchctl print` sollte den Dienst anzeigen. Zwischen den Prüfungen kann er inaktiv sein. Vor einem fälligen Build holt das Skript die neuesten Änderungen von `origin/main` aus deinem Klon. Zum manuellen Erneuern, zur Fehlersuche und zum Abschalten siehe [Installationsskripte](scripts/README.md).

## Apple Watch (optional)

Tagwerk hat eine Watch-App mit den Komplikationen „Als Nächstes“ und „Fortschritt“. Auf der Uhr lassen sich Aufgaben von heute, Gewohnheiten und Wasser abhaken (Plan: [W1 Apple Watch](docs/superpowers/plans/2026-11-19-w1-watch.md)). Die Watch-Ziele `TagwerkWatch` und `TagwerkWatchWidget` stehen in `app/project-watch.yml` und gehören **nur dann** zum Xcode-Projekt, wenn XcodeGen mit `TAGWERK_WATCH=1` läuft. Ohne den Schalter bauen und signieren die Installationsskripte das iPhone allein, wie bisher. Grund: Mit eingebetteter Watch-App signiert jeder Geräte-Build zwei weitere App-IDs mit App Group, und das kostenlose Personal Team braucht dafür **einmal** die Anmeldung in der Xcode-Oberfläche.

Nach einer Aktion auf der Uhr sendet das iPhone den aktuellen Stand sofort, sofern die Verbindung zur Watch-App bereit ist. Sind die Aufgabenquellen im Hintergrund noch nicht geladen, übernimmt es Aufgaben und Termine aus dem letzten heute gesendeten Stand und aktualisiert Gewohnheiten, Zähler, Wasser und Aktionsbestätigungen. Fehlt ein Stand von heute, wartet das iPhone mit dem Versand, bis die Aufgabenquellen geladen sind.

Einmalig, mit gekoppelter Uhr und angeschlossenem iPhone:

1. Auf der Uhr **Einstellungen › Datenschutz & Sicherheit › Entwicklermodus** einschalten (die Uhr startet neu). In Xcode unter **Settings › Accounts** muss die Apple-ID angemeldet sein. Unter **Window › Devices and Simulators** erscheint die Uhr.
2. Projekt mit den Watch-Zielen erzeugen: `cd app && TAGWERK_WATCH=1 xcodegen`. In die erzeugte `app/Tagwerk.xcodeproj/project.pbxproj` `TAGWERK_BUNDLE_ID` und `DEVELOPMENT_TEAM` aus der lokalen Konfiguration eintragen (wie bei der Share-Erweiterung), nichts davon ins Repository.
3. Projekt in Xcode öffnen. Für `TagwerkWatch` und `TagwerkWatchWidget` je einmal **Signing & Capabilities** öffnen: Team wählen und prüfen, dass **App Groups** mit `group.<Bundle-ID>` angehakt ist (anlegen, falls Xcode sie nicht anzeigt). Die App-IDs sind `<Bundle-ID>.watchkitapp` und `<Bundle-ID>.watchkitapp.widget`.
4. Einmal mit **⌘B** bauen (Scheme `Tagwerk`, Ziel: dein iPhone). Das Scheme bettet die Watch-App ein.
5. In die lokale Konfiguration `WATCH_ENABLED=1` eintragen, optional `WATCH_DEVICE_ID=<ID der Uhr>` (aus `xcrun devicectl list devices`) für die direkte Installation auf die Uhr. Danach `scripts/install-dev.sh` oder `scripts/refresh-install.sh --force`. Auf die Uhr kommt die App sonst über die Watch-App auf dem iPhone („Apps automatisch installieren“ oder „Verfügbare Apps“ › Tagwerk › Installieren).
6. Komplikationen auf dem Zifferblatt hinzufügen: „Als Nächstes“ (Rechteck, Kreis, Ecke, Inline) und „Fortschritt“ (Kreis, Ecke).

Scheitert die Signierung mit `WATCH_ENABLED=1`, fällt der stündliche Lauf wie bei jedem Signierfehler auf den letzten funktionierenden Stand zurück (Exit-Code 4); mit `WATCH_ENABLED` entfernt oder auf `0` läuft er sofort wieder für das iPhone allein. Das Limit neuer App-IDs je 7 Tage des kostenlosen Kontos gilt zusätzlich.

## Gewicht in der Tagesansicht erfassen

Unter **Erfassen** kannst du über die Schnellerfassung ein Gewicht zum angezeigten Tag hinzufügen. Der Zeitpunkt ist mit der aktuellen Ortszeit vorbelegt und lässt sich ändern. In der Morgenroutine und im Gewichtsverlauf beginnt eine neue Messung mit dem aktuellen Zeitpunkt.

## Fokus starten

Aktiviere unter **Einstellungen → Fokus-Timer** die Option **Dauer beim Start fragen**. Bei der Auswahl der Dauer steht das geplante Ende direkt über **Starten**. Bei Pomodoro zählt Tagwerk alle Runden und Pausen mit, auch die lange Pause am Schluss. Endet der Timer an einem anderen Tag, siehst du zusätzlich das Datum.

Für einen Zeitblock übernimmt der Timer die verbleibende Zeit, auf volle Minuten aufgerundet und auf 5 bis 120 Minuten begrenzt. **Bis Blockende** erscheint nur, wenn die angezeigte Endzeit mit dem Blockende übereinstimmt. Bei einem künftigen Block steht dort die Blockdauer. Greift eine Zeitgrenze, zeigt Tagwerk die tatsächliche Fokusdauer und erklärt die Abweichung.

## App-Sperre im Fokus-Timer

Unter **Einstellungen → Fokus-Timer → App-Sperre** ist **Apps während des Fokus sperren** voreingestellt. Der Timer startet ohne Sperre und ohne Nachfrage, bis du Bildschirmzeit für dein Gerät freigibst und deine Auswahl bestätigst. Wähle unter **Erlaubte Apps** einmalig 1 bis 50 einzelne Apps aus. Der Schalter pausiert die Sperre und behält die Auswahl lokal. **App-Sperre zurücksetzen** schaltet die Funktion aus und löscht die Auswahl. Auch bei entzogenem Zugriff oder nicht erneuerbaren Kennungen entfällt die Auswahl. Die Einstellung und die Ausnahmen werden weder gesichert noch synchronisiert.

Tagwerk kann die Liste **Immer erlaubt** aus Bildschirmzeit nicht auslesen. Wenn du **Ohne eigene Ausnahmen fortfahren** bestätigst, fordert Tagwerk eine Sperre aller sperrbaren Apps an. iOS entscheidet, welche Apps erreichbar bleiben. Andere Bildschirmzeit-Regeln gelten weiterhin. [Ausnahmen für App-Kategorien](https://developer.apple.com/documentation/managedsettings/shieldsettings/activitycategorypolicy/all%28except%3A%29) und [Gültigkeit von Managed Settings](https://developer.apple.com/documentation/managedsettings/managedsettingsstore)

Bei einem Update werden vorhandene einzelne Ausnahmen übernommen. Ältere Versionen haben beim Ausschalten den gesamten Eintrag entfernt. Fehlt ein Eintrag oder eine Bestätigung für eine leere Auswahl, bleibt der Timer ohne Sperre. Ein ausdrücklich ausgeschalteter Schalter wird ab dieser Version gespeichert.

Die Erweiterung prüft die Arbeitszeiten auch im Hintergrund. Bei weniger als 15 Minuten Arbeitszeit beginnt das Überwachungsfenster früher. Eine Vorwarnung zum Ende des Fensters markiert den tatsächlichen Arbeitsbeginn. Jede Rückmeldung prüft die aktuelle Uhrzeit und den gespeicherten Plan. Bei gesperrtem Gerät kann iOS die Rückmeldung bis zur nächsten Nutzung verschieben. Kann iOS das Ende nicht einplanen, bleiben die Apps verfügbar. [Zeitfenster in Device Activity](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval)

Für die Geräteprüfung auf einem signierten iPhone zwei entbehrliche Apps ohne andere aktive Einschränkungen wählen, eine davon bereits unter **Immer erlaubt**. Eine fünfminütige Fokuszeit ohne eigene Ausnahmen starten. Beide Apps während der Arbeit, in der Pause, nach dem Fortsetzen und nach dem Ende öffnen. Sind beide gesperrt, die erste App in Tagwerk als Ausnahme wählen und den Test wiederholen. Das Ergebnis gilt für das getestete Gerät und seine iOS-Version. Zusätzlich eine Runde bei geschlossener App, eine zweite Pomodoro-Runde, Abbruch, Entzug der Berechtigung und Neustart ohne aktive Sitzung prüfen.

## Aufgaben anlegen

Unter **Aufgaben → Neue Aufgabe** setzt **Heute**, **Morgen** oder **Nächster Montag** die Fälligkeit mit einem Tipp. Am Montag meint **Nächster Montag** den Montag der folgenden Woche. Eine gewählte Uhrzeit bleibt bei lokalen Aufgaben und Apple Erinnerungen erhalten. Über **Datum** kannst du ein beliebiges Datum wählen. Schalte **Fällig** aus, um die Fälligkeit zu entfernen. Bei Jira erscheinen die Schaltflächen, wenn das gewählte Projekt und der Vorgangstyp eine Fälligkeit zulassen.

## Posteingänge unter Aufgaben

**Ohne Fälligkeitsdatum** zeigt offene Erinnerungen aus den für Aufgaben gewählten Listen sowie dir zugewiesene offene GitHub-Issues und Jira-Vorgänge ohne eigene Fälligkeit. Ein Startdatum, ein Wartevermerk oder die Frist der übergeordneten Aufgabe ändern daran nichts. Die Projektauswahl gilt auch hier. Ein Issue in mehreren ausgewählten Projekten erscheint einmal. Tagwerk berücksichtigt die früheste Fälligkeit dieser Projekte. Lokale Aufgaben und die Einkaufsliste bleiben außen vor.

Bei Apple gilt die Listenauswahl. In geteilten Listen können auch fremde oder nicht zugewiesene Erinnerungen erscheinen. Apples öffentliche Schnittstellen [EKReminder](https://developer.apple.com/documentation/eventkit/ekreminder) und [EKCalendarItem](https://developer.apple.com/documentation/eventkit/ekcalendaritem) liefern keine verlässliche persönliche Zuweisung. Wer nur eigene Erinnerungen sehen möchte, wählt persönliche Listen aus.

Tippe auf die Aufgabe, um sie zu bearbeiten. Halte sie gedrückt oder öffne **Aktionen → Fälligkeit festlegen**. Bei Erinnerungen wird das Datum in Apple Erinnerungen gespeichert, bei GitHub im Datumsfeld **Due date** der gewählten beschreibbaren Projekte und bei Jira im Feld **duedate** mit Bearbeitungs- und Planungsrecht. Ohne sichtbares Projekt öffnet sich die persönliche GitHub-Planung auf diesem Gerät. Andere Issue-Änderungen gehen weiterhin an GitHub. Nach bestätigtem Speichern verschwindet die Aufgabe aus der Ansicht. Entfernst du die Fälligkeit, erscheint sie nach der Aktualisierung wieder.

Über **Aktionen** kannst du beschreibbare Erinnerungen erledigen und die Erledigung rückgängig machen oder die Erinnerung nach Bestätigung endgültig löschen. GitHub bietet je nach Recht Zuweisung, Projektstatus, Schließen mit Grund und erneutes Öffnen an. **Als nicht geplant schließen** erhält das Issue. Jira zeigt verfügbare Statusübergänge und prüft vor dem Speichern die Berechtigungen. Die eingebundenen Dienste prüfen keine Rechte zum endgültigen Löschen von Remote-Issues. Tagwerk bietet diese Aktion daher weder für GitHub noch für Jira an.

Leere Posteingänge verschwinden nach erfolgreichem Laden aus **Aufgaben**. Bereits geöffnete Ansichten bleiben offen. Die Anzahl bezieht sich auf den vollständigen Posteingang vor einer Suche oder einem Anzeigefilter. Bei fehlender Verbindung kann der Stand unvollständig sein. **Unzugewiesene Jira-Vorgänge prüfen** öffnet die manuelle Abfrage, wenn der Gesamtstand noch unbekannt, gefiltert oder veraltet ist. Ziehe die Aufgabenliste nach unten, um auch einen zuvor leeren Jira-Posteingang erneut zu prüfen. Das Öffnen des Aufgaben-Tabs startet keine zusätzliche Abfrage unzugewiesener Jira-Vorgänge.

## Projektauswahl für GitHub und Jira

Öffne **Einstellungen → Quellen und Zugriff** und wähle unter **Remote · GitHub** den Eintrag **Projekte** oder unter **Remote · Jira** den Eintrag **Projekte, Boards und Filter**.

- **Automatisch** ist die Voreinstellung. Beim Aktualisieren kommen dir zugewiesene offene Aufgaben aus neu erkannten Projekten hinzu, auch aus Projekten anderer Teams, auf die du Zugriff hast.
- **Manuell** zeigt Aufgaben aus den ausgewählten Projekten und bei Jira auch aus ausgewählten Boards und gespeicherten Filtern. Ein Treffer genügt. Wählst du keinen Eintrag aus, bleiben alle Projektaufgaben dieses Dienstes ausgeblendet. Persönlich geplante GitHub-Issues ohne Projekt behältst du.

**Zurück**, Zurückwischen und **Fertig** speichern die Änderung. Beim Wechsel zu **Automatisch** merkt sich Tagwerk die manuelle Auswahl für das verbundene Konto. Bestehende Auswahlen, auch leere, gelten nach dem Update als **Manuell**. Nicht mehr verfügbare Einträge bleiben ausgewählt, bis du sie entfernst. Ziehe die Liste nach unten, um die Quellen neu zu laden.

## GitHub-Aufgaben verbinden (optional)

Für Aufgaben aus GitHub verwendest du eine **eigene OAuth App**. Die lokale App und Apple Erinnerungen kannst du bereits nach Schritt 3 verwenden.

1. Öffne auf GitHub **Settings → Developer settings → OAuth Apps → New OAuth App**. Gib einen Namen und als **Homepage URL** die URL des Tagwerk-Repositories oder deines Forks an. Das Formular verlangt eine **Authorization callback URL**. Dafür kannst du beispielsweise `http://localhost` eintragen, da der verwendete Device Flow keine Rückleitung benötigt. Aktiviere **Enable Device Flow** und registriere die App. Falls GitHub **Expire user access tokens** anbietet, lasse die Option aktiv. [OAuth App erstellen](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app) · [GitHub Device Flow](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps#device-flow)
2. Kopiere die **Client ID** und ergänze in deiner lokalen Datei `~/Library/Application Support/Tagwerk/config` eine Zeile `GITHUB_CLIENT_ID=DEINE_CLIENT_ID`. Die öffentlich sichtbare Client ID genügt für diesen Anmeldeweg. Ein Client Secret brauchst du dafür nicht.
3. Installiere die App mit der neuen Einstellung erneut.

   ```zsh
   "$HOME/Library/Developer/Tagwerk/src/scripts/refresh-install.sh" --force
   ```

4. Öffne in Tagwerk **Einstellungen → GitHub → Mit GitHub anmelden**. Gib den angezeigten Code im Browser bei GitHub ein. Prüfe, dass dort dein eigenes Konto und deine eigene OAuth App angezeigt werden, bevor du den Zugriff bestätigst. Anschließend kannst du deine Projects in Tagwerk auswählen.

Tagwerk fordert Zugriff auf Repositories und Projects an (`repo` und `project`). `offline_access` dient der Erneuerung zeitlich begrenzter Tokens. Die Zugangstokens liegen im Schlüsselbund des iPhones. Du kannst dich in Tagwerk abmelden und die Berechtigung in GitHub unter **Settings → Applications → Authorized OAuth Apps** widerrufen.

Tagwerk zeigt offene Issues aus deinen ausgewählten GitHub-Projekten an, wenn sie dir oder noch niemandem zugewiesen sind und in mindestens einem ausgewählten Projekt außerhalb von **Done** stehen. Ein Issue aus mehreren Projekten erscheint einmal. Die Kennzeichnung **Unzugewiesen** bleibt auch neben einem persönlichen Warte-Vermerk sichtbar. Issues mit ausschließlich anderen Zuständigen gehören nicht zur persönlichen Aufgabenliste.

Unter **Aufgaben → GitHub · Ohne Projekt** findest du nach dem Aktualisieren deine offenen Issues ohne sichtbares aktives Projekt, gruppiert nach Repository. Der Eintrag erscheint nur bei passenden Issues. Über **Persönlich planen → In Aufgaben übernehmen** kannst du ein Issue mit optionalem Startdatum und optionaler Fälligkeit übernehmen. Diese Daten bleiben auf diesem Gerät. Das Startdatum legt keinen Kalenderblock an. Über **Nur persönlich geplant** findest du übernommene Issues wieder. **Persönliche Planung entfernen** löscht die lokale Planung, das GitHub-Issue bleibt bestehen. Bei einem abgewählten Projekt kannst du stattdessen **Projekt hinzufügen** wählen.

Unter **Aufgaben → GitHub-Posteingang** kannst du unzugewiesene Issues nach Projekt und Repository filtern. Wähle ein Issue und dann **Selbst übernehmen** oder eine Person aus dem Repository. Bei eigener Übernahme entfällt die Kennzeichnung, bei Übergabe an andere verschwindet das Issue aus deiner Liste. Vor dem Löschen geplanter Zeitblöcke fragt Tagwerk nach. Wenn die letzte Zuweisung entfernt wird, bleibt das Issue samt Planung erhalten. Offline kannst du die gespeicherten Issues lesen, Zuweisungen benötigen eine Verbindung.

Unterstützte Project-Felder sind **Status**, **Priority** (P1–P5), **Due date**, **Estimate (h)** und **Estimate (MDs)** mit 8 Stunden je MD. Vor dem Schreiben lädt Tagwerk das Issue erneut und zeigt bei zwischenzeitlichen Änderungen einen Konflikt an. Offline zeigt die App den zuletzt geladenen Stand an. Kehrt die App in den Vordergrund zurück, lädt sie nur die GitHub-Issues neu, wenn der letzte erfolgreiche Abruf länger als fünf Minuten zurückliegt oder GitHub offline bzw. fehlerhaft war; Erinnerungen und lokale Aufgaben werden dafür nicht neu gelesen, und ein laufender Abruf wird nicht doppelt gestartet. Zusätzlich laden das Ziehen zum Aktualisieren, die Rückkehr des Netzes und der iOS-Hintergrundabruf (BGAppRefresh, frühestens zwei Stunden nach dem vorherigen Lauf; den Zeitpunkt bestimmt iOS) die Issues neu.

Du kannst Titel, Beschreibung, Labels und Project-Felder bearbeiten, Kommentare schreiben und Issues schließen oder wieder öffnen. Neue Issues weist dir Tagwerk selbst zu und legt sie im gewählten Project mit Status **Ready** an. Beim Abhaken schließt Tagwerk zuerst das Issue und setzt anschließend den Status in den zugehörigen Projects.

### Kommentare in GitHub und Jira

Veröffentliche deinen Kommentar mit **Jetzt auf GitHub senden** oder **Jetzt in Jira senden**. **Sichern** fragt bei einem ungesendeten Kommentar, ob du ihn verwerfen und die Aufgabe sichern möchtest. Mit **Weiter bearbeiten** bleiben Kommentar und Aufgabenänderungen im Editor. Diese Wahl hast du auch, wenn du **Abbrechen** wählst oder zum Tagesplan wechselst.

Solange der Kommentar offen ist, kannst du den Editor weder wegwischen noch von dort den Fokus starten. Nach einem Sendefehler bleibt der Text erhalten. Ist unklar, ob der Kommentar angekommen ist, prüfe vor dem erneuten Senden den Verlauf in GitHub oder Jira.

## Jira Cloud verbinden (optional)

In **Einstellungen → Quellen und Zugriff → Remote · Jira** öffnet **Mit Jira anmelden** die Atlassian-Anmeldung im Systembrowser. Bei mehreren freigegebenen Instanzen wählst du eine aus. GitHub bleibt unabhängig davon verbunden. In **Aufgaben → Remote** kannst du beide Dienste gemeinsam ansehen oder einzeln filtern. Die Herkunft erkennst du am Dienst und am Schlüssel, zum Beispiel **APP-42**.

Die persönliche Aufgabenliste enthält nur dir zugewiesene offene Jira-Vorgänge. Für unzugewiesene Vorgänge wählst du im **Jira-Posteingang** eine Quelle oder verwendest deine manuelle Auswahl. Beim Anlegen wählst du Projekt und Vorgangstyp. Ob der neue Vorgang auf einem Board oder in einem Filter erscheint, bestimmt Jira.

Die Fälligkeit ist ein Datum. Aufwand bezeichnet die ursprüngliche Zeitschätzung. Hat ein ausgewähltes Board ein eigenes numerisches Schätzfeld wie Story Points, zeigt Tagwerk es getrennt an und prüft vor Änderungen die Board-Konfiguration und die Schreibrechte für das Feld. Aus Punkten werden keine Stunden berechnet. Ein geplanter Arbeitstag und Kalenderblöcke bleiben in Tagwerk. Beim Abhaken verwendet Tagwerk einen eindeutigen zulässigen Übergang. Für mehrere mögliche Schritte öffnest du den Status im Editor. Bei fehlenden Rechten oder einem nicht unterstützten Formular führt der Link direkt zum Vorgang. Ein unklarer Speicherausgang muss vor einem erneuten Versuch in Jira geprüft werden.

Unter **Einstellungen → Remote · Jira** meldest du dich mit deinem persönlichen Atlassian-Konto an. Ist kein Dienst vorgegeben, öffne **Jira-Anmeldung einrichten**. Gib die HTTPS-Adresse des [Anmeldedienstes](services/jira-oauth/README.md) deiner Organisation ein, prüfe die Rechte und bestätige den Betreiber. Dort kannst du auch eine ZIP-Vorlage mit Anleitung für den Betrieb des Dienstes teilen. Auf dem iPhone gehören weder ein Client-Secret noch ein persönlicher API-Token in dieses Formular. Der iOS-Schlüsselbund bewahrt den Anmeldedienst und die Sitzung auf diesem Gerät auf. Tagwerk erneuert sie automatisch, solange Atlassian den Zugriff erlaubt. Abmelden entfernt den lokalen Jira-Zugang und Cache. Den Zugriff kannst du zusätzlich in den [verbundenen Apps bei Atlassian](https://id.atlassian.com/manage-profile/apps) widerrufen.

Unter **Remote-Kontakte** kannst du ein GitHub-Konto und ein oder mehrere Jira-Konten ausdrücklich derselben Person zuordnen. Bei nur einem verbundenen Dienst findest du die Funktion unter **GitHub-Kontakte** oder **Jira-Kontakte**. Ein gemeinsamer Anzeigename löst keine Zuordnung aus. Im Bereich **Warte auf** kannst du unabhängig von beiden Diensten eigene Vermerke und Nachfassdaten setzen. Bei einer offenen Abhängigkeit bleibt die Aufgabe manuell planbar. Tagwerk lässt sie beim automatischen Planen aus und zeigt sie am Nachfassdatum oben an.

Halte unter **Aufgaben** ein GitHub-Issue oder einen Jira-Vorgang gedrückt. Über das Menü kannst du den Eintrag im jeweiligen Dienst öffnen oder mit **Link kopieren** seine Adresse übernehmen. Das geht auch bei schreibgeschützten Aufgaben. Zum Kopieren genügt der gespeicherte Link.

## Wiedervorlagen

Bei einer wartenden Aufgabe öffnest du **Nachfassen verschieben → Datum wählen …**. Ist bereits ein zukünftiges Nachfassdatum gesetzt, ist es vorausgewählt. Bei einem heute fälligen, überfälligen oder fehlenden Nachfassdatum schlägt Tagwerk morgen vor. Mit **Abbrechen** bleibt der Vermerk unverändert. Bestätigst du das bestehende Datum, bleiben auch ein Fristbezug wie **3 Tage vorher** und die Einplanung erhalten. Ein neu gewähltes Datum gilt als fester Termin und lässt sich mit **Rückgängig** zurücksetzen.

## iCloud-Synchronisation

In einem Build mit CloudKit ist der Abgleich bei der ersten Nutzung und nach einem Update standardmäßig eingeschaltet. Hast du ihn auf diesem Gerät ausgeschaltet, bleibt er aus. Bei der Einrichtung oder unter **Einstellungen → Datensicherung → iCloud-Synchronisation** kannst du das jederzeit ändern. Tagwerk nutzt deinen auf dem Gerät angemeldeten Apple Account. Das erste Gerät speichert die Daten in dessen privater iCloud-Datenbank. Eine Neuinstallation mit demselben Account übernimmt einen vorhandenen Stand automatisch. Für einen Gerätewechsel prüfe vor dem Löschen der App den letzten erfolgreichen Abgleich und tippe bei Bedarf auf **Jetzt abgleichen**.

- Tagwerk synchronisiert lokale Aufgaben, Tagesplanung und Schätzungen, Notizen samt Anhängen, Tagebuch und Bible Study, Routinen, Gewohnheiten, Freunde mit Verlauf, Warte-Vermerke, abgeschlossene Fokuszeiten, Finanzen, Einkaufskategorien und übertragbare Einstellungen. Der Abgleich ist unabhängig von den Schaltern für den Dateiexport.
- Kalender, Erinnerungen, GitHub und Jira liefern ihre Einträge nach Freigabe oder Anmeldung selbst. Kalender- und Listenkennungen können sich beim Wechsel ändern. Prüfe dann die Quellenauswahl und die Zuordnungen.
- Zugangsdaten, Berechtigungen, lokale Sperren, Wecker und laufende Timer, Chats, Cache und persönliche Gesundheitsdaten sind ausgenommen. Health gibt erlaubte Werte erneut frei. Tagwerk filtert selbst geschriebene Messwerte beim Lesen heraus. Für vollständige eigene Erfassungen einschließlich der Mahlzeitendetails nutze zusätzlich eine verschlüsselte lokale Dateisicherung.
- Tagwerk gleicht nach Änderungen, beim Wechsel in den Hintergrund und während der Nutzung regelmäßig ab. Offline bleiben Änderungen lokal, bis ein Abgleich gelingt. Der Abgleich überträgt auch Löschungen. Bei konkurrierenden Änderungen am selben Eintrag bestimmst du unter **Datensicherung**, welche Fassung gilt. Ausschalten beendet den Abgleich auf diesem Gerät und lässt den Stand in iCloud erhalten.

### CloudKit für signierte Builds

Die Standardkonfiguration für Personal Teams bleibt ohne iCloud. Das TestFlight-Archiv setzt `TAGWERK_CLOUD=YES`. Verwende für einen Entwicklungstest denselben Build-Parameter, eine eigene App-ID und den dazu registrierten Container `iCloud.<Bundle-ID>`. Der lokale SwiftData-Store läuft in beiden Varianten ohne automatische CloudKit-Spiegelung.

1. Im [Entwicklerkonto](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/) der Haupt-App die iCloud-Fähigkeit mit CloudKit und den zugehörigen Container zuweisen. Für die Veröffentlichung gehören `com.melvinmng.tagwerk` und `iCloud.com.melvinmng.tagwerk` zusammen. Das Signierprofil muss beide iCloud-Entitlements aus [TagwerkCloud.entitlements](app/Tagwerk/TagwerkCloud.entitlements) enthalten.
2. In der Entwicklungsumgebung die beiden Typen aus [Tagwerk.ckdb](app/CloudKit/Tagwerk.ckdb) zum bestehenden Schema hinzufügen. Ein vorhandenes Schema zuerst exportieren und alle anderen Typen und Felder beibehalten. Tagwerk verwendet die Record Types `TagwerkSnapshot` und `TagwerkFile` mit jeweils einem Feld `payload` vom Typ `Asset`. Alternativ beide durch den Erstabgleich mit einer Testnotiz samt Anhang anlegen. Tagwerk liest anhand der Record-ID in der privaten Datenbank. Es braucht keine öffentlichen Inhalte oder Suchindizes.
3. Vor TestFlight die [Schemaänderungen in die Produktionsumgebung übernehmen](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema). Das Schema enthält keine Nutzerdaten. Mit einem Testaccount auf einem zweiten Gerät Einstellungen, Aufgabe, gesperrte Notiz mit Anhang und Löschungen prüfen. Den Abgleich nach einer Offline-Änderung und nach Neuinstallation wiederholen.

## Schlafzeit und Tagesstart

Eine laufende Schlafzeitmessung behält ihre Startzeit über einen Neustart der App hinweg. Ton und Mikrofon bleiben danach ausgeschaltet. Beim Beenden der Messung erscheint die Nacht im Verlauf.

Der Tagesstart speichert die drei Dankbarkeitsfelder nach einer halben Sekunde Schreibpause. Beim Verlassen oder beim Wechsel in den Hintergrund speichert er offene Änderungen sofort. Erst „Abschließen“ markiert den Tagesstart als erledigt.

## Projektfortschritt und Board

Unter **Aufgaben → Projektfortschritt** kannst du nach Projektnamen, sichtbaren Jira-Schlüsseln und GitHub-Pfaden wie `owner/name` suchen. Mehrere Wörter dürfen in beliebiger Reihenfolge stehen. Die Suche filtert die bereits geladenen Projekte der gewählten Quelle und des gewählten Dienstes. Die Kennzahlen oben beziehen sich auf die Treffer.

Für Jira enthält die Übersicht standardmäßig Projekte mit eigenen offenen Vorgängen, bei eingeschränkter Auswahl die gewählten Projekte, Boards und Filter. Weitere sichtbare Ziele findest du über die allgemeine Suche in Tagwerk mit **In Jira suchen**. Der Fortschritt umfasst auch fremde und erledigte Vorgänge, soweit Jira sie liefert. Pro Sicht werden bis zu 1.000 Vorgänge geladen. Eine unvollständige Ansicht ist gekennzeichnet. Die Spalten eines Jira-Boards verwenden die Statuszuordnung von Jira. Ohne lesbare Boardkonfiguration zeigt Tagwerk einzelne Status. Eine Karte lässt sich direkt verschieben, wenn genau ein zulässiger Übergang in die Zielspalte führt und keine Eingabe fehlt.

Unter **Offene Aufgaben** öffnet ein Tipp auf eine geladene Aufgabe direkt den Aufgabeneditor. Nach dem Schließen aktualisiert Tagwerk den Projektfortschritt. Ist ein Eintrag nur über seine externe URL verfügbar, führt die Zeile dorthin.

**Aufgaben → Projektfortschritt** zeigt je GitHub-Projekt, Repository, Erinnerungsliste und für die lokalen Aufgaben eine Seite mit Verlauf, Zeit und Änderungen; die Zeile **Board** darauf öffnet das Board. Die Spalten sind die der ersten Board-Ansicht des GitHub-Projekts samt den Feldern ihrer Karten (die Frist zeigt jede Karte, auch wenn die Ansicht sie ausblendet; Datumsfelder wie **Start date** stehen mit der Frist vorne, vor den übrigen Feldern), ohne Board-Ansicht das Feld **Status**, sonst **Offen | Erledigt**. Eine Karte verschiebst du über das Menü **Verschieben nach**, per VoiceOver-Aktion oder durch Ziehen auf die Spaltenleiste; das schreibt das Spaltenfeld nach GitHub, auch bei fremden Issues. Verschieben nach **Done** schließt das Issue und Verschieben aus **Done** heraus öffnet es wieder; das gilt nur auf dem Board und weicht vom Abhaken in der Aufgabenliste ab, das **Done** in allen zugehörigen Projects setzt. Der geladene Stand liegt auf dem Gerät und gehört nicht zur Datensicherung.

## Aufwand schätzen

Im Feld **Geschätzt** kannst du 45 Minuten (**0,75 h**), 90 Minuten (**1,5 h**) oder einen der weiteren Schnellwerte auswählen. Gib andere Werte in Stunden mit Komma oder Punkt ein. Tagwerk rundet auf Viertelstunden. Mit **Kein** entfernst du die Schätzung.

## Planen

Der Tab **Planen** zeigt Tag, Woche oder Monat. Der **Arbeitstag** einer Aufgabe liegt nur in Tagwerk; die Fälligkeit in Erinnerungen oder GitHub ändert sich dabei nicht. Fälligkeiten verschiebst du gesondert über **Fälligkeit verschieben**.

- **Tag** zeigt Termine, Zeitblöcke und Mittagspause im Stundenraster oder als Liste. Im Raster kannst du bei gleichbleibendem Maßstab von 00:00 bis 23:59 Uhr scrollen. Beim Öffnen von **Heute** steht die aktuelle Uhrzeit oben. Läuft bereits ein Termin oder Zeitblock, beginnt der Ausschnitt bei dessen Start. Bei mehreren laufenden Einträgen zählt der früheste Beginn.
- **Verschieben im Stundenraster** funktioniert durch Halten und Ziehen. Halte den Termin knapp über dem Aufgabenpanel, bis die gewünschte Abendzeit erscheint. Unterhalb der Wochentage scrollt das Raster zurück zum Morgen. Kalendertermine behalten ihre Dauer auch über Mitternacht hinweg. Zeitblöcke für Aufgaben und die Mittagspause bleiben innerhalb des gewählten Tages. Mit den Griffen am ausgewählten Eintrag änderst du Beginn und Ende.
- **Ohne Uhrzeit** enthält die für den Tag festgelegten Aufgaben sowie **Heute offen** und **Überfällig**. Am Griff ≡ ziehst du eine Aufgabe auf eine Uhrzeit.
- In der Wochen- und Monatsansicht zeigt **Ungeplant** zuerst die Aufgaben mit Frist im gewählten Zeitraum. Mit **Weitere zeigen** blendest du jeweils bis zu 200 weitere Aufgaben ein. Die Suche erfasst sofort die gesamte Ablage.
- In der **Terminprobe** kannst du für jeden Weg bis zu 180 Minuten Fahrzeit ansetzen. Tagwerk rundet auf fünf Minuten. Mit 0 kehrst du zur Automatik zurück. **Ohne Fahrzeit rechnen** lässt beide Wege frei.
- **Termine auf einen anderen Tag verschieben** – Halte den Termin fest und ziehe ihn an den linken oder rechten Bildschirmrand. Im Raster siehst du die Termine des vorigen oder nächsten Tages. Bleib am Rand, um weiterzublättern, oder ziehe den Termin auf ein Datum in der Wochenleiste. Ziehe ihn anschließend im Raster auf die gewünschte Uhrzeit und lass ihn dort los.
- **Freie Zeit:** Arbeitszeit des Wochentags (oder abweichend für einen Tag) abzüglich Terminen mit Puffer, Mittagspause, Fahrzeiten und Zeitblöcken. Die Tagesansicht zeigt den Aufwand für offene Serienaufgaben separat. Er belegt erst mit einem Zeitblock freie Zeit. Heute zählt nur die Zeit ab jetzt.
- **Unerledigtes verschieben:** Beim Verschieben aller offenen Tagesaufgaben auf den nächsten Arbeitstag siehst du vorab, wie viele Aufgaben dort nach ihrem Fälligkeitstag lägen. Der Tagesabschluss zählt, wie viele davon tatsächlich nach ihrer Fälligkeit eingeplant wurden.
- **Zeitblöcke** sind Termine im Plan-Kalender „Tagwerk“ mit `tagwerk://task/…` im URL-Feld. Termine mit `#<Nummer>` eines Issues oder mit dem genauen Titel einer Erinnerung werden automatisch verknüpft.
- **Einzelnen Zeitblock verschieben** – Öffne den Zeitblock und tippe auf **Auf anderen Tag …**. **Morgen** und **Nächster Montag** beziehen sich auf heute. Du kannst auch ein Datum im Kalender wählen. Prüfe die Vorschau und bestätige mit dem Häkchen **Verschieben**. Der Arbeitstag der Aufgabe wechselt erst, wenn der Kalender den Block gespeichert hat. Bei einem Fehler bleibt das Datum für einen neuen Versuch ausgewählt.
- **Termine** aller beschreibbaren Kalender lassen sich in Tagwerk anlegen, ändern und löschen. **Frei** markiert Termine nur in Tagwerk, sie belegen dann keine Zeit.
- **Termin als Vorlage** – Öffne einen Termin und wähle **Als Vorlage verwenden**. Passe Datum und Uhrzeit an. Titel, Ort und Dauer sind vorbelegt. Erst beim Sichern entsteht ein neuer Einzeltermin. Die Teilnehmer und die Wiederholung des ursprünglichen Termins werden nicht übernommen.
- **Terminlinks:** Weblinks aus dem URL-Feld erscheinen in den Termindetails mit ihrer Zieldomain, auch bei Einladungen und schreibgeschützten Terminen. Mit **Link öffnen** rufst du die Seite auf. **Link kopieren** legt die vollständige Adresse in die Zwischenablage.
- **Gleiche Termine** in mehreren Kalendern fasst Tagwerk nur nach deiner Zustimmung zusammen. **Einstellungen → Planen → Kalender-Diagnose** zeigt je Kalender, welche Termine gelesen und gezeigt werden.
- **Wichtige Deadlines:** P1-Aufgaben, GitHub-Epics (Label `epic`) und Termine aus Deadline-Kalendern.

## Einkaufsliste, Notizen und Freunde

- **Plugins → Einkaufsliste** – Wähle **Mehr → Offene Artikel teilen …**. Prüfe in der Vorschau die offenen Artikel mit Kategorien und Mengen in Listenreihenfolge. Erledigte Artikel, mehrzeilige Notizen und unklare Mengenangaben lässt Tagwerk aus. Über **Teilen** wählst du anschließend in iOS den Empfänger aus.
- **Plugins → Notizen** – Halte eine normale Notiz oder ein Rezept gedrückt und wähle **Duplizieren**. Die Kopie öffnet sich im selben Ordner und hat eigene Anhänge. Gesperrte Notizen und Inhalte privater Ordner sind ausgeschlossen. Fehlt ein Anhang, legt Tagwerk keine unvollständige Kopie an.
- **Plugins → Freunde** – Wähle unter **Kreis** zwischen **Alle**, **Enge Freunde**, **Freunde** und **Bekannte**. Die Namenssuche grenzt die Auswahl weiter ein. Bei aktiver Suche oder Kreisauswahl siehst du alle passenden Personen in der gewohnten Ampelreihenfolge, auch pausierte und sonst eingeklappte Einträge. Kalendervorschläge sind dann ausgeblendet. Bei leeren Ergebnissen löscht **Filter zurücksetzen** die Suche und stellt **Alle** wieder her.

## Finanzen

Gib pro Feld einen Betrag ein. Die [Hinweise zur Betragserfassung](docs/finance-amounts.md) zeigen, wie du Tausendergruppen, Dezimalstellen, Eurozeichen und die Taste **±** verwendest.

## Chatnachrichten wiederverwenden

Halte eine eigene Textnachricht gedrückt und wähle **Als Entwurf verwenden**. Die Aktion ist auch über VoiceOver verfügbar. Du kannst den Text vor dem Senden bearbeiten. Eine vorhandene Eingabe oder einen Bezug zu offenen Vorschlägen ersetzt Tagwerk erst nach deiner Bestätigung. Der Verlauf bleibt unverändert, bis du auf **Senden** tippst.

## Einkaufsartikel bearbeiten

Tippe auf einen bestehenden Artikel, um Name, Menge oder Kategorie zu ändern. Scheitert das Speichern in Apple Erinnerungen, erscheint die Meldung direkt im Blatt. Deine Eingaben bleiben dort erhalten. Du kannst sie korrigieren oder erneut auf **Sichern** tippen. Längere Notizen bearbeitest du in Erinnerungen.

## Weitere Anleitungen

- [Verschiebe eine geöffnete Notiz](docs/notes-move.md) mit Text und Anhängen direkt im Editor in einen anderen Ordner.
- [Prüfe frühere Ernährungs- und Bewegungsziele](docs/goal-plan-history.md) und übernimm sie bei Bedarf ab heute.

## Persönliche Experimente

Unter **Erfassen → Wochenrückblick → Experiment anlegen** kannst du eine Frage zum Vorlesungspuffer, zur Lernzeit oder zur Länge eines Fokusblocks wählen oder eine eigene Frage formulieren. Lege zwei Varianten, die Abendfrage und eine Skala von 1 bis 5 fest. Ein höherer Wert sollte für dich besser sein. Es kann jeweils ein Experiment laufen.

Wähle für vier oder sechs Wochen einen oder zwei Wochentage, an denen beide Varianten möglich sind. Je zwei aufeinanderfolgende gleiche Wochentage bilden ein Paar. Tagwerk lost vorab pro Paar aus, ob A oder B zuerst kommt. Die Tagesansicht zeigt die jeweilige Variante.

Beim **Vorlesungspuffer** hält „Tag planen“ nach deiner einmaligen Bestätigung an A-Tagen 30 Minuten ab der eingestellten Uhrzeit intern frei. Der übliche Terminabstand zählt mit. Tagwerk legt dafür keinen Termin an und verschiebt keine bestehenden Einträge. „Heute freigeben“ hebt die Freihaltung für diesen Tag auf. Die Zuordnung zu A bleibt bestehen. An B-Tagen gilt die normale Planung. Eine spontane Pause ist immer möglich. Die übrigen Vorlagen geben Hinweise und starten keinen Timer.

Im **Tagesabschluss** siehst du die für den Tag geplante Variante und kannst eine Bewertung, den tatsächlichen Ablauf und eine Besonderheit eintragen. Bearbeitbare vergangene Versuchstage bleiben im Tagesabschluss auch nach dem regulären Ende oder einem Abbruch erreichbar. Du kannst einen Tag auch auslassen oder einen ausgefallenen Anlass kennzeichnen. Im Wochenrückblick siehst du die Werte über den gesamten Versuch und kannst sie korrigieren. Nur vollständige Paare zählen. „Ohne Besonderheiten“ blendet Paare mit mindestens einem markierten Tag für den Vergleich aus. Kleine Fallzahlen, Erwartungen und fehlende Antworten begrenzen die Aussagekraft. Die Beobachtung belegt keine Ursache.

Ein vorzeitiger Abbruch beendet Hinweise und Freihaltungen. Die Einträge bleiben unter **Frühere Experimente** erhalten. Die Löschaktion entfernt den ganzen Versuch einschließlich aller Antworten und des Fazits. Experimente sind von Tagwerks Datenabgleich und Dateisicherungen ausgenommen. Gerätesicherungen des Betriebssystems können sie enthalten.

## Finanzen

Unter **Finanzen → Rechner** aktualisiert **Änderungen sichern** eine geöffnete gespeicherte Rechnung direkt, während **Als Kopie sichern** eine neue gespeicherte Fassung anlegt.

Unter **Finanzen → Prognose → Geplante Einmalposten** zeigt Tagwerk in der Liste und beim Bearbeiten, wenn das Datum eines aktivierten Postens außerhalb der Prognose liegt. Die Prognose nimmt an, dass Posten von heute oder früher bereits gebucht sind. Sie berücksichtigt aktivierte Posten ab morgen bis einschließlich zum letzten Tag des letzten Prognosemonats. Für die Prognose braucht Tagwerk einen erfassten Stand auf einem liquiden Konto.

## Mahlzeiten erneut erfassen

Öffne unter **Erfassen** den gewünschten Tag und tippe bei den Einträgen auf **Alle anzeigen**. Halte im **Tagesprotokoll** eine eigene Mahlzeit gedrückt und wähle **Für heute übernehmen**. So kannst du auch eine ältere Variante mit demselben Namen auswählen. Passe bei Bedarf Uhrzeit, Portionen oder Nährwerte an. Erst **Sichern** legt die Kopie an. Der ursprüngliche Eintrag und der gerade angezeigte Tag bleiben erhalten.

## Aus anderen Apps teilen

- **Teilen → Tagwerk** legt Links, Text, Bilder und Dateien aus Safari, Mail, Dateien, Fotos und anderen Apps als Aufgabe, Notiz, Einkauf oder Rezept an. Die Erweiterung sichert den Eintrag nur auf dem iPhone, ohne Netzaufruf und ohne Zugriff auf deine Anmeldungen oder Daten in Tagwerk. Die App öffnet das passende Blatt beim nächsten Öffnen; gespeichert wird erst, wenn du dort bestätigst.
- Für **ein Rezept** kannst du bis zu zehn Fotos in der App auswählen oder über das Teilen-Menü übergeben. Wähle die Seiten in Lesereihenfolge. Nach dem Verkleinern dürfen die Bilder zusammen höchstens 6 MiB belegen. Die Rezeptnotiz speichert den erkannten Inhalt ohne die Fotos.
- **Als Notiz:** Vor dem Sichern kannst du unter „Ordner“ nach einem Ordner oder Unterordner suchen. „Notizen“ ist vorausgewählt. Private Ordner und Ordner für Routineeinträge stehen nicht zur Auswahl. Fehlende Anhänge ergänzt Tagwerk beim nächsten Versuch in derselben Notiz.
- **Eingang:** höchstens 20 offene Einträge, Dateien bis 25 MB, Einträge nach 14 Tagen verworfen. Ein weggewischtes Blatt kommt höchstens dreimal wieder, danach steht der Eintrag unter „Geteilt (n)“ in „Aufgaben“.
- **Datensicherung:** Der Eingang ist ein Zwischenspeicher, von der Sicherung ausgenommen und nicht durchsuchbar.
- **Mail zu Aufgabe:** Aus einer geteilten Mail (oder Text aus der Zwischenablage über das Menü am „+“ in „Aufgaben“) wird eine Aufgabe mit dem Betreff als Titel und, wenn die Mail eine Nachrichten-ID hat, einem Link zurück zur Mail. Auf Wunsch schlägt ChatGPT Titel, Zusammenfassung und Fälligkeit vor, nur nach Zustimmung unter Einstellungen › KI und nur auf dein Tippen auf „Mit ChatGPT zusammenfassen“. Gesendet werden Betreff, Absendername und Text (höchstens 12 000 Zeichen), nie Anhänge, Adressen, Empfänger oder die Nachrichten-ID.

## Sprechmodus

Im Sprechmodus zeigt die Bedienleiste die aktive Erkennungssprache (Deutsch oder Englisch; bei größerer Schrift kurz als **DE** oder **EN**). Ein Tippen wechselt die Sprache direkt im laufenden Betrieb und merkt sich die Auswahl für den Chat. Läuft gerade die Spracherkennung oder der Versand-Countdown, bleibt der bis dahin erkannte Text erhalten und die Aufnahme startet nahtlos in der gewählten Sprache neu; in Pause, Sprachausgabe, Signalton oder während des Sendens gilt die neue Sprache ab dem nächsten Zuhören. Während des abschließenden Sendens und der Bestätigungsfrist für Aktionskarten ist der Sprachwechsel ausgeblendet.

## Anleitungen für den Alltag

- **Planen und Aufgaben** – [Aufgabentitel kopieren](docs/aufgabentitel-kopieren.md), [Fristen beim Anlegen von Zeitblöcken](docs/zeitblock-aufgabenfrist.md), [Zeitblöcke verschieben](docs/zeitblock-verschieben.md) und [Terminänderungen schützen](docs/termin-aenderungen.md)
- **Einkauf und Ernährung** – [Einkaufsmengen ändern](docs/einkauf-mengenaenderung.md), [Rezepte nach Zutaten suchen](docs/recipe-ingredient-picker-search.md) und [Mahlzeiten wiederfinden](docs/mahlzeiten-zutatensuche.md)
- **Finanzen** – [Restzeit bei Sparzielen](docs/sparziele-zieltag.md), [Änderungen im Kontoverlauf](docs/kontostand-aenderung.md) und [wiederkehrende Zahlungen suchen](docs/wiederkehrende-zahlungen-suchen.md)
- **Training und Routinen** – [Training als Vorlage verwenden](docs/training-vorlage.md) und [Gewohnheiten pausieren](docs/gewohnheiten-pausieren.md)
- **Chat** – [Mit einem ungesendeten Entwurf schließen](docs/chat-entwurf-schliessen.md)

- [Notizen im Papierkorb](docs/notizen-papierkorb.md) erklärt, welche Notizen bei einer Suche oder Mehrfachauswahl endgültig gelöscht werden.
- [Weckzeit in der Schlafansicht](docs/schlaf-weckzeit.md) zeigt, wie du den nächsten Alarm und die verbleibende Zeit abliest.
- [Abfahrtszeit bei fester Fahrdauer](docs/fahrzeit-abfahrt.md) erklärt die Vorschau bei Fahrten über Mitternacht und bei Zeitumstellungen.
- [Kontostände nachtragen](docs/kontostaende-nachtragen.md) zeigt an Beispielen, welche Beträge leere Felder am gewählten Datum übernehmen.
- [Fokusverlauf](docs/fokusverlauf.md) erklärt, wie du die Sitzungen eines Tages aufrufst und wie sich die Fokuszeit berechnet.

- **Zeitblöcke** – [Terminkollisionen beim Anlegen erkennen](docs/new-block-overlap.md) und [Löschwahl bei „Warte auf“ prüfen](docs/warten-zeitbloecke.md)
- **Wecker und Leseplan** – [Mehrere Weckzeiten überspringen](docs/wecker-mehrfachauswahl.md) und [Lesetermine wiederherstellen](docs/daily/undo-reading-plan-redistribution.md)
- **Erfassen** – [Schrittzahlen beim Tageswechsel](docs/schritte-tageswechsel.md) und [Suchbegriff in der Lebensmittelsuche ändern](docs/online-lebensmittelsuche.md)
- **Entwürfe** – [Notiztabellen](docs/notizen-tabellenentwurf.md) und [Einmalposten in der Finanzprognose](docs/einmalposten-entwurf.md) weiterbearbeiten oder verwerfen
- **Kontakte** – [Zuordnungen für GitHub und Jira durchsuchen](docs/search-contact-links.md)

## Tagwerk verbessern

Ein konfiguriertes Telemetrieziel allein aktiviert keine Erfassung. Die [Funktionsinventur](docs/telemetry-features.md) beschreibt Zählweise und Grenzen. Unter **Einstellungen → Datenschutz → Tagwerk verbessern** stehen die beiden freiwilligen Freigaben, die Datenvorschau und der Widerruf. Die Einrichtung lässt sich jederzeit ohne Freigabe fortsetzen. Die gesonderte Testkonfiguration akzeptiert nur eine lokale HTTPS-Verbindung im Debug-Simulator.

[Datengrenzen, Kennzahlen und App-Store-Prüfung](docs/telemetry.md) · [Privates Dashboard, synthetische Tests und Betrieb](services/telemetry/README.md)

## Website

Die [Startseite](https://melvinmng.github.io/tagwerk/), die [Beta-Anfrage](https://melvinmng.github.io/tagwerk/beta/) und beide Sprachfassungen der Datenschutzerklärung liegen in [website/](website/). Nur öffentliche Dateien gehören in diesen Ordner. Relative Links erhalten den Pfad `/tagwerk/`.

Der [Website-Workflow](.github/workflows/pages.yml) prüft in Pull Requests die öffentlichen Pfade und lokalen Links. Nach Änderungen an der Website auf `main` veröffentlicht er den Inhalt von `website/` über GitHub Pages. Für eine erneute Veröffentlichung unter Actions → Website → Run workflow den Branch `main` wählen. In den Pages-Einstellungen muss GitHub Actions als Quelle ausgewählt sein.

## Entwicklung

- [`app/`](app/) enthält die SwiftUI-App und ihre lokalen Swift-Pakete. XcodeGen erzeugt das Xcode-Projekt aus [`app/project.yml`](app/project.yml).
- [`scripts/`](scripts/) enthält die Geräteinstallation und den LaunchAgent.
- [`docs/superpowers/`](docs/superpowers/) enthält Entwürfe und Implementierungspläne.
- [`spike/`](spike/) ist der Machbarkeitsprototyp aus Phase 1.

Die Tests verwenden Xcode 27.2, XcodeGen 2.46 und einen iOS-Simulator vom Typ **iPhone 18 Pro**. Für die Simulator-Tests genügt die heruntergeladene iOS-Simulatorlaufzeit in Xcode.

**Pakettests auf dem Mac:** Die Tests von `TagwerkCore`, `GitHubKit`, `RemindersKit`, `HealthBridge`, `TagwerkFinance` und `TagwerkTelemetry` laufen mit dem Ziel `platform=macOS` und brauchen keinen Simulator. Dafür deklarieren diese Pakete in `Package.swift` neben iOS auch `.macOS("27.0")`. `AIKit` kann nicht auf dem Mac laufen, weil `ChatGPTLogin.swift` `UIKit` importiert; für Tests wird kein bedingter Code (`#if os(...)`) eingeführt. Seine Tests sind deshalb Teil des Schemas `Tagwerk` (`package: AIKit/AIKitTests` in [`app/project.yml`](app/project.yml)) und laufen im Simulator zusammen mit den App-Tests, in einem Build mit der App. Welches Paket wo läuft, steht in der Tabelle `PACKAGE_TEST_PLATFORM` in [`app/test-all.sh`](app/test-all.sh) (`macos`, `app-scheme`, sonst Simulator mit eigenem `xcodebuild test`); das Skript bricht ab, wenn Tabelle und `Package.swift` bzw. `project.yml` nicht zusammenpassen. Die App-Stufe baut alle Pakete weiter für iOS, die iOS-Übersetzbarkeit bleibt also geprüft. Ein neues Paket ohne iOS-spezifische Importe bekommt `.macOS("27.0")` und einen Eintrag `macos` in der Tabelle.

**Ein Build für App- und UI-Stufe:** Die Stufen „app scheme Tagwerk“ und „app UI tests“ bauen mit `xcodebuild build-for-testing` und führen die Tests danach mit `xcodebuild test-without-building` aus (gleiche Argumente, gleicher DerivedData-Ordner); `-testLanguage de -testRegion DE`, Testauswahl und Wiederholung gelten nur für den Testaufruf. Der Build der UI-Stufe läuft vor der UI-Sperre, die Sperre deckt also nur die Testausführung ab. Die Pakettests bleiben bei `xcodebuild test`, weil jedes Paket seinen eigenen Build hat. Das Log einer Stufe enthält erst die Build-, dann die Testausgabe.

**Gate-Regel:** GitHub Actions ist das Gate vor dem Merge, nicht der lokale Rechner.

1. Je Commit lokal: die schnellen Stufen (`TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`) müssen grün sein.
2. Bei Arbeit an einem Screen lokal zusätzlich nur die berührten UI-Klassen, z. B. `TAGWERK_UI_ONLY="TaskFlowUITests SearchUITests/testFoo" app/test-all.sh`.
3. Vor dem Merge: die CI-Checks `Tests (fast)` und `Tests (ui)` (Gates über `Fast tests`, `Script tests` bzw. die `UI shard`-Jobs) sind grün. Ein UI-Test, der erst im zweiten Versuch besteht, zählt als grün und steht in der Zusammenfassung des Jobs.
4. Ein roter nächtlicher Lauf blockiert keinen PR, ist aber ein Auftrag: ein Issue von Hand anlegen (keine automatische Anlage). Wackelt derselbe Test zweimal in einer Woche, kommt er mit Issue in Quarantäne und wird vor dem nächsten Release-Stand behoben.
5. Nur wenn CI ausfällt (GitHub-Störung, Warteschlange über 30 Minuten), gilt ersatzweise der volle lokale Lauf `app/test-all.sh` mit allen UI-Tests.

Jeder Checkout (Hauptordner oder Worktree) testet mit eigenem DerivedData-Ordner und eigenen Logs; die Simulatoren kommen aus einem Pool, damit mehrere Checkouts gleichzeitig testen können, ohne dass Speicher und Festplatte mit der Zahl der Worktrees wachsen. Die Einstellungen stehen in [`scripts/test-env.sh`](scripts/test-env.sh):

- **Simulator-Pool:** Es gibt drei feste Simulatoren „Tagwerk Tests Slot 1“ bis „Tagwerk Tests Slot 3“, die beim ersten Gebrauch angelegt werden. Ein Lauf (`app/test-all.sh`, `scripts/stress-audits.sh`, `scripts/sync-strings.sh` mit Build) belegt einen freien Platz für seine gesamte Dauer. Die Plätze sind Sperrordner unter `~/Library/Developer/Tagwerk/locks` (`TAGWERK_LOCK_DIR`), gelten also für die ganze Maschine; ein Platz, dessen Prozess nicht mehr existiert (abgestürzter Lauf), wird mit einer Meldung übernommen. Sind alle drei belegt, wartet der Lauf mit einer Meldung, welche Prozesse die Plätze halten, höchstens 30 Minuten (`TAGWERK_SLOT_WAIT_SECONDS`) und endet dann mit Exit-Code 2. `TAGWERK_SIMULATOR_SLOTS` ändert die Zahl der Plätze.
- **Einzelne UI-Stufe:** Auf der Maschine läuft höchstens eine UI-Stufe gleichzeitig (zweite Sperre `ui-stage.lock`). Ein Lauf, der die UI-Stufe erreicht, während eine andere läuft, wartet bis zu 60 Minuten (`TAGWERK_UI_LOCK_WAIT_SECONDS`) und endet dann mit Exit-Code 2. Die Sperre gilt nur für die Ausführung der UI-Tests, nicht für den Build davor.
- **Herunterfahren:** Am Ende eines Laufs (auch nach Fehler, Strg-C oder Beenden des Skripts) fährt das Skript den Pool-Simulator herunter und gibt Platz und Sperren frei. `TAGWERK_KEEP_SIMULATOR=1` lässt den Simulator laufen. Einen mit `TAGWERK_TEST_SIMULATOR` gewählten Simulator fährt das Skript nie herunter.
- **Beruhigter Simulator:** Ein frisch gestarteter iOS-27.2-Simulator startet rund 280 Prozesse (Widget-Erweiterungen der System-Apps hinter `chronod`, Hintergrundbild-Erweiterungen hinter `PosterBoard`, Werbe-, Apple-Intelligence-, Watch-Companion- und News-Dienste). Auf einem Mac mit 10 Kernen hält das die Last in den ersten Minuten bei 50 bis 60, auf dem 3-Kern-Runner von CI blieb sie während ganzer UI-Läufe bei 300 bis 540, und die Tests scheiterten mit „Timed out while evaluating UI query“. `tagwerk_prepare_ui_simulator` entfernt deshalb direkt nach dem Start die Dienste aus `TAGWERK_SIMULATOR_IDLE_SERVICES` (`scripts/test-env.sh`, `launchctl bootout` in der Benutzerdomäne des Simulators; ein zweiter Durchgang nach dem Boot fängt Nachzügler ab). Zusätzlich wird der Push-Daemon `apsd` aus der Systemdomäne entfernt (`TAGWERK_SIMULATOR_IDLE_SYSTEM_SERVICES`): Er erreicht im Simulator ohne Apple-ID den Push-Dienst nicht und wiederholt den Verbindungsaufbau in einer Schleife. In der Diagnose eines CI-Shards schrieb er 638.000 von 1,4 Mio. Protokollzeilen in zehn Minuten (rund 1.000 pro Sekunde), brauchte selbst 761 s CPU-Zeit und hielt `diagnosticd` im Simulator (1.466 s) und auf dem Host (845 s) beschäftigt; die App nutzt nur lokale Benachrichtigungen. Zugriff auf Kalender und Erinnerungen, Kontakte, HealthKit, Benachrichtigungen und die Protokoll-Dienste bleiben unberührt. Gemessen an frisch gelöschten Pool-Simulatoren in den ersten zwei Minuten nach dem Boot: 282 bis 334 Prozesse und 694 bis 809 s CPU-Zeit ohne, 205 bis 208 Prozesse und 344 bis 444 s mit der Abschaltung; bei einem lokalen UI-Lauf der Audit-Klasse (5 Tests) 343 bis 344 gegen 242 Prozesse und 1198 bis 1346 gegen 678 s CPU-Zeit. `TAGWERK_SIMULATOR_QUIET=0` schaltet es ab (Test: `scripts/tests/test-env-quiet-simulator.zsh`). Die Einstellung hält nicht über einen Neustart: das Entfernen gilt nur für den laufenden Boot.
- `TAGWERK_TEST_SIMULATOR` wählt stattdessen einen vorhandenen Simulator (Name oder UDID) und hat Vorrang vor dem Pool; es wird dann kein Platz belegt.
- `TAGWERK_TEST_DERIVED_DATA` setzt einen anderen DerivedData-Ordner.
- Die Stufe „app UI tests“ startet die App mit dem Startargument `-TagwerkUITest` (nur Debug-Build im Simulator): Speicher-Store, Demo-Daten, Demo-Einkaufsliste, offline. Vorher erteilt `test-all.sh` per `simctl privacy` Zugriff auf Kalender und Erinnerungen. Die Stufe dauert lokal gut eine halbe Stunde; deshalb läuft sie im Regelfall auf GitHub Actions (siehe Gate-Regel). Lokal lässt sie sich mit `TAGWERK_SKIP_UI_TESTS=1` überspringen oder mit `TAGWERK_UI_ONLY=<Klasse>[/<Test>] …` auf einzelne Klassen oder Tests beschränken.
- Der Barrierefreiheits-Audit listet mit `TEST_RUNNER_AUDIT_COLLECT_FILE=<Datei>` die Befunde, die weder behoben noch auf der Ausnahmenliste (`app/TagwerkUITests/AuditAllowlist.swift`) stehen, in eine Datei, statt zu scheitern.
- **Aufräumen:** Nach dem Entfernen eines Worktrees bleibt `~/Library/Developer/Tagwerk/DerivedData-tests-<Checkout>` liegen, und Simulatoren „Tagwerk Tests <Checkout>“ aus der Zeit vor dem Pool sind überflüssig. [`scripts/clean-test-env.sh`](scripts/clean-test-env.sh) listet beides (Probelauf, löscht nichts); `scripts/clean-test-env.sh --apply` löscht die Simulatoren und DerivedData-Ordner, zu denen kein Worktree mehr gehört. Dazu kommen die Paket-Ordner im Standard-DerivedData von Xcode (`~/Library/Developer/Xcode/DerivedData/<Paket>-<Hash>`, je Paket und Checkout einer): Das Skript erkennt sie am `WorkspacePath` in ihrer `info.plist` und listet sie, sobald der Checkout, aus dem sie gebaut wurden, nicht mehr auf der Festplatte existiert. `--legacy-simulators` nimmt zusätzlich die Einzel-Simulatoren bestehender Worktrees auf, die der Pool ersetzt. Das Skript fasst die Pool-Simulatoren, gestartete Simulatoren und Checkouts mit aktivem Testlauf nie an und beendet keine Prozesse. Andere Klone des Repositorys gelten nicht als Worktrees dieses Repositorys, ihre Ordner würden also mit gelistet (sie werden beim nächsten Lauf neu gebaut).

### Merge-Treiber für String Catalogs und `en.json`

Parallele Branches, die verschiedene Schlüssel in `Localizable.xcstrings` (oder am Ende von `scripts/translations/en.json`) ergänzen, erzeugen bei einem Text-Merge fast immer Konflikte, obwohl sich nichts widerspricht. Der Merge-Treiber [`scripts/merge-xcstrings.py`](scripts/merge-xcstrings.py) führt stattdessen den JSON-Inhalt schlüsselweise zusammen: ein Schlüssel, den nur eine Seite ergänzt, ändert oder entfernt, wird übernommen; ändern beide Seiten denselben Schlüssel, wird eine Ebene tiefer (Lokalisierung, `stringUnit`) weiterverglichen, und nur derselbe Wert mit verschiedenem Inhalt bleibt ein Konflikt. Dann meldet der Treiber den Pfad auf stderr und setzt die üblichen Konfliktmarker nur um diese Werte; alles andere ist schon zusammengeführt. Das Ergebnis steht im Format der Datei ([`scripts/catalog_format.py`](scripts/catalog_format.py)); ein Merge ohne Änderung auf der eigenen Seite lässt die Datei byteweise unverändert.

Einrichtung, einmal je Klon (die Treiber stehen in der lokalen Git-Konfiguration, `.gitattributes` weist sie nur zu):

```zsh
scripts/setup-git-merge-drivers.sh          # registriert die Treiber, wiederholbar
scripts/setup-git-merge-drivers.sh --unset  # entfernt sie wieder
```

Worktrees teilen die Konfiguration ihres Repositorys: ein Lauf deckt Hauptordner und alle Worktrees ab. Ohne die Einrichtung werden die Dateien wie bisher als Text zusammengeführt; `app/test-all.sh`, `scripts/test-env.sh` und die CI hängen nicht davon ab. **Die Merge-Schaltfläche von GitHub verwendet keine eigenen Treiber** (GitHub führt immer den Text-Merge aus); der Nutzen gilt für lokale Merges, etwa `git merge origin/main` in einen Feature-Branch. Konflikte, die GitHub in einem PR meldet, löst man deshalb lokal mit einem Merge von `origin/main`. Git liest `.gitattributes` aus dem ausgecheckten Stand: Ein Branch, der vor dieser Änderung von `main` abgezweigt wurde, hat die Datei noch nicht, sein erster `git merge origin/main` ist deshalb noch ein Text-Merge (mit den bekannten Konflikten); danach, oder bei `git rebase origin/main`, greift der Treiber.

### Tests auf GitHub Actions

Der Workflow [`.github/workflows/tests.yml`](.github/workflows/tests.yml) führt `app/test-all.sh` auf einem GitHub-gehosteten macOS-Runner aus, und zwar:

- **für jeden Pull Request** (geöffnet, neuer Push, wieder geöffnet; Umfang je nach geänderten Dateien, siehe „Welche Jobs laufen“) mit dem PR-Satz der UI-Tests und einem Wiederholungsversuch je fehlgeschlagenem UI-Test (die fehlgeschlagenen Tests laufen gezielt erneut);
- **auf Abruf** (`workflow_dispatch`, für jeden Branch) ohne Eingaben mit allen UI-Tests und einem Wiederholungsversuch, mit Eingaben für eine Auswahl von UI-Tests und Wiederholungsserien (siehe „Lange Läufe auf GitHub“);
- **nach jedem Merge auf `main`** (Trigger `push`) nur als Build ohne Tests, der den Build-Cache auffrischt (siehe „Build-Cache“ unten).

Der automatische Nachtlauf ist deaktiviert. Den vollständigen Testsatz startet man weiterhin mit `scripts/ci-remote-test.py --full --where github`.

Ein neuer Push auf denselben PR bricht den laufenden Lauf ab, ebenso bricht ein neuer Merge auf `main` den noch laufenden Cache-Build des vorherigen Merges ab (nur der neueste Stand zählt). Jeder manuelle Lauf hat eine eigene Concurrency-Gruppe (die Lauf-ID gehört dazu): Zwei Läufe, die kurz nacheinander auf demselben Branch gestartet werden, laufen beide, und keiner bricht einen anderen ab; die Grenze sind die fünf macOS-Jobs, die ein Repository gleichzeitig bekommt, weitere Jobs warten in der Schlange. Der Workflow braucht keine Secrets und hat nur Lesezugriff auf den Code (`contents: read`, im Job `changes` zusätzlich `actions: read` für die Abfrage des letzten nächtlichen Laufs); getestet wird im Simulator ohne Signierung, die UI-Tests nutzen ausschließlich Demo-Daten.

- **Runner:** Label `xcode-27` (Apple-Silicon-Image mit macOS 27 und Xcode 27.x; 3 Kerne, 7 GB RAM, für öffentliche Repositories kostenlos). Das Image enthält Xcode 27.2 (Build 27B52) unter `/Applications/Xcode_27.2.app` und die iOS-27.2-Simulatorlaufzeit samt iPhone 18 Pro vorinstalliert, es muss nichts heruntergeladen werden. `/Applications/Xcode.app` zeigt dort auf 27.1; deshalb wählt der Workflow 27.2 über `TAGWERK_DEVELOPER_DIR` und bricht ab, wenn Build, Laufzeit oder Gerätetyp fehlen (das Image kann sich ändern).
- **Simulator-Pool auf CI:** Jeder Job läuft auf einem eigenen Runner und ist der einzige Testlauf dort, der Pool ist also immer leer: Der Lauf belegt „Tagwerk Tests Slot 1“ (wird auf dem Runner neu angelegt), die UI-Sperre ist frei, und das Herunterfahren am Ende schadet nicht. Die Sperren liegen unter `~/Library/Developer/Tagwerk/locks` und gehören nicht zum Build-Cache.
- **Jobs und Pflicht-Checks:** `Tests (fast)` und `Tests (ui)` sind die Pflicht-Checks von `main` (Branch-Schutz, `enforce_admins`) und unverändert benannt, aber nur noch billige Linux-Jobs („Gates“, `if: always()`). Bei einem vollständigen PR-Lauf übernehmen `Fast tests` die Pakettests, App-Tests und die String-Catalog-Prüfung (`TAGWERK_SKIP_UI_TESTS=1`). Die vier Jobs `UI shard (1/4)` bis `UI shard (4/4)` teilen die UI-Tests einschließlich der Barrierefreiheits-Audits auf (`TAGWERK_ONLY_UI_TESTS=1`). `Script tests` prüft die Hilfsskripte mit `scripts/run-script-tests.sh`. Für eine Wiederholungsserie kommt der Linux-Job `UI report` hinzu (siehe „Lange Läufe auf GitHub“). Ein Gate ist grün, wenn der Job `Changes` erfolgreich war und jeder benötigte Job `success` meldet oder übersprungen wurde, weil er laut `Changes` nicht laufen sollte; ein Job, der laufen sollte, aber `skipped` oder `cancelled` ist, macht das Gate rot (GitHub meldet einen per Bedingung übersprungenen Job an einen Pflicht-Check als Erfolg, ebenso einen Job, der wegen eines fehlgeschlagenen Vorgängers übersprungen wurde; deshalb prüft das Gate die Ergebnisse selbst, Quellen im Kopf von `tests.yml`). Zusätzlich listet `Tests (ui)` die `UI shard`-Jobs seines Laufs (`scripts/ci-shard-gate.py`, Test `scripts/tests/test_ci_shard_gate.py`): Die Jobs-API ist nur eventuell konsistent und meldet für einen Shard, der gerade fertig wurde, kurz noch keine Conclusion (Nightly-Lauf 47511504141: alle Shards grün, das Gate trotzdem rot). Fehlt eine Conclusion, listet das Skript bis zu sechsmal im Abstand von 10 s neu; `failure`, `cancelled`, eine falsche Zahl von Shard-Jobs oder eine Conclusion, die nach dem letzten Versuch noch fehlt, machen das Gate rot.
- **Aufteilung der UI-Tests.** `scripts/ui-test-shards.py plan 4 --set pr` und `scripts/ui-test-shards.py plan 4 --set full` zeigen die Verteilung der Testklassen. Das Skript liest die Klassen in `app/TagwerkUITests` und verteilt sie nach den gemessenen Laufzeiten aus `ui-test-durations.txt`. Die längste verbleibende Klasse kommt jeweils in die bisher kürzeste Gruppe. Für neue Klassen ohne Zeitangabe meldet das Skript die Lücke und verwendet das mittlere Gewicht. Bei größeren Abweichungen die Zeiten anhand der Watchdog-Zeilen von `started` bis `passed` oder `failed` aktualisieren. Ein PR mit allen Stufen belegt alle fünf macOS-Plätze.
- **Zeitlimits.** Für `Fast tests` gelten 55 Minuten pro Job und 45 Minuten für den Testschritt, für `Script tests` 15 Minuten pro Job. Jede UI-Gruppe hat im PR 200 Minuten (Testschritt 190), im manuellen Gesamtlauf 260 Minuten (250) und bei einer gezielten Auswahl 125 Minuten (115). Die letzten zehn Minuten bleiben für Artefakte und Cache reserviert. Gemessene Dauer des ersten Laufs (kalt, ohne Cache, Runner `xcode-27`): `fast` 37 Minuten (Pakete AIKit 4,5, GitHubKit 5,4, HealthBridge 5,0, RemindersKit 3,7, TagwerkCore 6,5 Minuten, fast nur Kompilieren; App-Schema rund 10 Minuten; diese Paketzeiten stammen aus dem Lauf, in dem alle Pakete im Simulator getestet wurden – seit vier Pakete auf macOS laufen und AIKit im App-Schema, sind sie auf dem Runner noch nicht gemessen und nachzutragen).
- **Zeitzone:** Die Jobs laufen in `Europe/Berlin` (`TZ` und `TEST_RUNNER_TZ`, zusätzlich best effort `systemsetup -settimezone`), weil die Tests deutsche Daten erwarten und die Runner UTC verwenden. Drei App-Tests (`SearchTaskMenuTests.plannedAnnouncement_namesTodayTomorrowAndOtherDays`, `SuggestionFactsTests.due_overdueTodayTomorrowLater` und `move_targetIsLateWhenAfterDue`) scheiterten im ersten Lauf daran, dass zwei Formatierer (`SearchTaskMenu.plannedAnnouncement`, `SuggestionFacts.weekday`) die Systemzeitzone statt der Zeitzone des übergebenen Kalenders benutzten; sie nutzen jetzt die Kalenderzeitzone. In der App ändert sich nichts, weil der Kalender der App (`Calendar.tagwerk`) der Systemzeitzone folgt.
- **Testumfang vor dem Merge.** Der PR-Lauf prüft die [fünf Tabs](app/TagwerkUITests/MainTabLayoutUITests.swift) in Standardgröße und bei größter Schrift im Dunkelmodus. Er öffnet alle [zehn Plugins](app/TagwerkUITests/PluginLayoutUITests.swift) und die [Einstellungsseiten](app/TagwerkUITests/SettingsLayoutUITests.swift). Der manuelle Gesamtlauf enthält zusätzlich die detaillierten Barrierefreiheitsprüfungen aus der [Ausnahmeliste](app/TagwerkUITests/nightly-only.txt). Diese Liste gilt nur für `TAGWERK_UI_TEST_SET=pr`. Einzelne Methoden stehen als `Klasse/Test` darin, damit neue Tests derselben Klasse im PR bleiben. Die Verteilung auf die Runner schätzt bei gemischten Klassen den Aufwand anteilig nach der Anzahl der verbleibenden Methoden. Gezielte Läufe können weiterhin jeden Test auswählen.
- **Wecker.** Die [Übergabetests](app/TagwerkUITests/WakeHandoffUITests.swift) simulieren die Systemregistrierung und die Tonausgabe. Sie prüfen unter anderem die Bestätigung, den Countdown und den Erhalt laufender Eingaben. Die hörbare Wiedergabe bei gesperrtem Display, die Hardwaretasten und der Wechsel der Audioausgabe müssen [auf einem iPhone geprüft werden](docs/research/2026-12-20-wecker.md#noch-auf-einem-physischen-iphone-zu-prüfen).
- **Wiederholung (Flakiness):** Fehlgeschlagene UI-Tests laufen einmal gezielt erneut, in allen Läufen auf GitHub (PR, nächtlich, manuell) und lokal. `app/test-all.sh` liest nach dem ersten `xcodebuild test-without-building` die fehlgeschlagenen Tests aus dem Log (`scripts/ui-test-log.py`) und führt genau diese in einem zweiten Aufruf mit `-only-testing:` aus (eigenes Log `app-UI-tests-retry.log`, eigenes Ergebnisbündel). Ein Test ist nur rot, wenn beide Versuche fehlschlagen. Mehr als fünf fehlgeschlagene Tests werden nicht wiederholt (dann ist es kein Wackler). Die Tests, die erst im zweiten Versuch bestanden haben, stehen unter `RETRIED UI TESTS` im Log und in der Zusammenfassung des Jobs. Der früher verwendete Schalter `-retry-tests-on-failure` wiederholte keinen Test, der an einer Assertion scheiterte (in keinem PR-Lauf vom 2026-11-23 gab es eine zweite Iteration), deshalb der eigene Aufruf. Die Pakettests und die App-Tests wiederholen nie. Wackler bleiben über die Liste `RETRIED UI TESTS` in der Job-Zusammenfassung sichtbar; der nächtliche Lauf wiederholt seit 2026-12-02 ebenfalls, weil lastabhängige Zeitüberschreitungen von XCUITest ihn sonst jede Nacht in einem anderen Test rot machten (#347). `TAGWERK_UI_TEST_RETRIES=0` zeigt lokal jeden Wackler.
- **Watch-Build:** Die Watch-Ziele gehören nur mit `TAGWERK_WATCH=1` zum erzeugten Projekt (`app/project-watch.yml`). Die Stufe `watch build` von `app/test-all.sh` (nach den App- und UI-Stufen, nicht in den UI-Shards) erzeugt das Projekt dafür noch einmal und baut das Scheme `TagwerkWatch` für `generic/platform=watchOS Simulator`; dafür genügt das SDK, eine watchOS-Runtime ist nicht nötig. Die Regeln der Watch (Snapshot, „Als Nächstes“, Warteschlange, Texte) stehen in `TagwerkCore` und laufen in der Paketstufe, die Bridge des iPhones in `TagwerkTests/WatchBridgeTests.swift`. Auf der Uhr selbst läuft in CI nichts. Test der Stufe: `zsh scripts/tests/test-all-build-only.zsh`.
- **Hänger (Watchdog):** Jeder `xcodebuild`-Aufruf von `app/test-all.sh` läuft unter `scripts/ui-watchdog.py` (Test: `scripts/tests/test_ui_watchdog.py`, `scripts/tests/test-all-watchdog.zsh`). Der Watchdog liest das Stufen-Log mit und schreibt den Fortschritt (`Test Case … started/passed/failed`) und alle 300 s eine Herzschlag-Zeile (Phase, Laufzeit, Sekunden seit der letzten Log-Ausgabe, Teststand, aktueller Test) auf stdout, sodass das Job-Log zeigt, wo der Lauf steht. Bleibt das Log `TAGWERK_UI_SILENCE_SECONDS` (Testlauf, Standard 600 s) bzw. `TAGWERK_STAGE_SILENCE_SECONDS` (Builds und übrige Aufrufe, 900 s) ohne neue Zeile oder überschreitet ein Aufruf sein Zeitlimit (`TAGWERK_UI_MAX_SECONDS`, `TAGWERK_STAGE_MAX_SECONDS`; lokal standardmäßig aus, in der CI 10.800 s für den UI-Testlauf im PR, 14.400 s im Gesamtlauf und 6.300 s bei einer gezielten Auswahl, für die übrigen Aufrufe 2.700 s im UI-Job und 1.800 s im schnellen Job), schreibt er Diagnosen nach `watchdog-<Phase>-<Zeit>/` im Log-Ordner (`summary.txt` mit Grund und letzten Log-Zeilen, `ps.txt`, `simctl-booted.txt`, `sample-*.txt` von App, UI-Test-Runner, xcodebuild und testmanagerd, `simulator-log.txt` der letzten 10 Minuten), beendet die Prozessgruppe von `xcodebuild` (TERM, nach 10 s KILL) samt Nachkommen, fährt den eigenen Pool-Simulator herunter und endet mit Status 124; `test-all.sh` meldet `HUNG in stage: …` und wiederholt einen Hänger nicht. Der Start des Simulators (`simctl boot`, `bootstatus -b`), das Auslesen der Bundle-ID und das Erteilen der Berechtigungen haben eigene Limits (`TAGWERK_BOOT_TIMEOUT_SECONDS`, 300 s; 180 s; 120 s) und zeigen ihre Ausgabe. Scheitert der Start, weil `simctl` den Simulator als „unavailable, runtime profile not found“ führt (die Laufzeit ist kurz nach dem Start eines CI-Runners noch nicht eingebunden, Lauf 48539158618), wartet `scripts/test-env.sh` `TAGWERK_RUNTIME_SETTLE_SECONDS` (Standard 60 s), listet die Laufzeiten ins Log und startet ein zweites Mal; jeder andere Fehler beim Start endet sofort (Test: `scripts/tests/test-env-boot-runtime.zsh`). Anlass: Lauf 45362527642 (PR #303), zwei UI-Jobs blieben nach „build succeeded“ 100 Minuten stumm. Zusätzlich liest `scripts/ui-hang-sampler.py` das Log mit: Meldet XCTest, dass die App nicht antwortet (`Checking existence of … (retry 2)` oder `Failed to get matching snapshots: Timed out`), schreibt es einmal je Test ein `sample` des App-Prozesses nach `hang-*.txt` im Log-Ordner (er sieht aber nur diese beiden Zeilen, nicht die stumme Phase davor). **Zeitbudget:** `TAGWERK_RUN_BUDGET_SECONDS` begrenzt die Laufzeit des ganzen Skripts (CI: 185 Minuten für Pull Requests, 245 für den Gesamtlauf, 110 für eine gezielte Auswahl, 40 für den Build nach einem Merge, jeweils 5 Minuten unter dem Limit des Test-Schritts): Jeder `xcodebuild`-Aufruf bekommt höchstens die Restzeit als Zeitlimit, ein Aufruf mit weniger als 30 s Rest startet nicht, und die Wiederholung fehlgeschlagener UI-Tests entfällt bei weniger als 600 s Rest. Anlass: UI-Shard 1 in Lauf 47409781710 (PR #370) schöpfte die 85 Minuten des Test-Schritts aus, der Schritt wurde ohne Diagnose abgebrochen, „Write job summary“ hing danach 10 Minuten auf dem ausgehungerten Runner, und das Job-Limit beendete den Job ohne Logs. Der Schritt „Stop leftover processes and pack the logs“ (Limit 5 Minuten) läuft deshalb direkt nach dem Test-Schritt, vor der Zusammenfassung (Limit 3 Minuten).
- **Stand des Branches vor der Bewertung:** Der Lauf prüft den Merge des Branches in `main`, aber ein Branch hinter `main` hat Korrekturen von `main` nicht (die Rezept-Befunde der Audits stammten aus Branches ohne den Bestätigungsdurchlauf). Vor der Bewertung eines roten Laufs `main` in den Branch holen (`git fetch origin && git merge origin/main`, dann pushen und den neuen Lauf bewerten). Die Zusammenfassung „Changes“ eines PR-Laufs nennt, wie viele Commits der Branch hinter `main` liegt.
- **Bestätigungsdurchläufe der Audits:** Ein Audit-Befund lässt einen Test nur scheitern, wenn ihn mehrere Durchläufe melden: Dynamic Type bei Standardgröße drei, alle anderen Typen zwei (`app/TagwerkUITests/AuditConfirmation.swift`, Unit-Test `AuditConfirmationTests`). Weitere Durchläufe laufen nur, wenn der vorige etwas gemeldet hat. Befunde, die ein späterer Durchlauf nicht wiederholt, stehen als `Unconfirmed audit finding` im Log.
- **Welche Jobs laufen:** Der Job `Changes` (Linux-Runner) übergibt die geänderten Dateien des PR an `scripts/ci-changes.py` (Test: `scripts/tests/test_ci_changes.py`). Bei Änderungen ausschließlich unter `docs/**`, `website/**` oder an Markdown-Dateien überspringt die App-CI die Tests. Die Pflichtprüfungen laufen weiter. Für die Website gilt der separate Workflow. Änderungen unter `app/**`, an `.github/**` und an den Skripten, die der Testlauf selbst nutzt (`scripts/test-env.sh`, `ui-hang-sampler.py`, `ui-test-log.py`, `ui-test-shards.py`, `ui-watchdog.py`, `ci-restore-mtimes.py`, `ci-collect-artifacts.sh`, `ci-changes.py`, `ci-dispatch-plan.py`, `ci-shard-gate.py`, `stress-report.py`, `run-script-tests.sh`): Fast, UI und Skript-Tests. Nur Skripte der String-Catalog-Stufe (`check-strings.py`, `check-colors.py`, `sync-strings.sh`, `catalog_format.py`, `translations/**`): Fast und Skript-Tests, keine UI-Tests. Alle anderen Skripte unter `scripts/**`: nur Skript-Tests. Jeder andere Pfad (Wurzeldateien, `spike/`, …) lässt alles laufen (sicherer Standard). Ein Test prüft, dass jedes Skript, das `test-all.sh`, `test-env.sh`, `sync-strings.sh` oder der Workflow aufrufen, nicht als „nur Skript-Tests“ eingestuft ist. Der Filter sitzt im Job und nicht in `on.paths`, damit die Pflicht-Checks immer ein Ergebnis melden und nicht hängen bleiben. Die Zusammenfassung von `Changes` nennt Entscheidung und Grund.
- **XcodeGen** wird in der festgelegten Version 2.46.0 aus dem GitHub-Release geladen und per SHA-256 geprüft.
- **Fehlerfall und Artefakte:** Nach dem Testschritt läuft immer (`if: always()`, also auch nach Zeitlimit und Abbruch) der Schritt „Stop leftover processes and pack the logs“ (`scripts/ci-collect-artifacts.sh`): Er beendet, was der Testlauf zurückgelassen hat (`xcodebuild`, UI-Test-Runner, Sampler, `DTServiceHub`, den Simulator des Jobs; der Runner gehört dem Job allein), und packt Log-Ordner und `.xcresult`-Bundles in ein einziges `tar.gz`. Vorher schrieben die verwaisten Prozesse weiter in den Ordner, während `upload-artifact` ihn zippte (Zip-Fehler im Lauf 45362527642). Das Artefakt `test-failure-fast` bzw. `test-failure-ui-shard-<n>` (7 Tage) wird hochgeladen, wenn der Job fehlschlug oder abgebrochen wurde (ein Zeitlimit zählt als Fehlschlag), und auch dann, wenn der Lauf Hänger-Diagnosen erzeugt hat. Das Artefakt ist bei einem öffentlichen Repository für angemeldete GitHub-Nutzer abrufbar; die Logs enthalten nur Build- und Testausgaben, keine privaten Daten. Ein `.xcresult` lässt sich in Xcode öffnen.
- **Build-Cache:** Der kalte Build dominiert die Laufzeit, deshalb wird DerivedData je Job (`fast`, `ui`) mit `actions/cache` zwischengespeichert: der App-Build (`~/Library/Developer/Tagwerk/DerivedData-ci`, der Workflow setzt `TAGWERK_TEST_DERIVED_DATA` dorthin, sodass der Pfad nicht vom Checkout-Schlüssel abhängt) und der Standardordner `~/Library/Developer/Xcode/DerivedData`, in dem die Paketstufen bauen. Damit Xcode unveränderte Dateien nicht neu kompiliert, setzt `scripts/ci-restore-mtimes.py` nach dem Checkout (`fetch-depth: 0`, rund 8 MB Verlauf, unter einer Sekunde) bei jeder Datei die Änderungszeit auf den Zeitpunkt des letzten Commits, der sie geändert hat; ohne das erhielte jede Datei beim Checkout die aktuelle Zeit.
  - **Schlüssel:** `derived-<Job>-<Xcode-Build>-<Image-Version>-<Hash aus project.yml, Package.swift, Package.resolved>-<Commit>`. Der Commit macht den Schlüssel eindeutig; die Wiederherstellung nutzt `restore-keys` mit abnehmender Genauigkeit (gleiche Manifeste, gleiches Image, gleiches Xcode). Ein anderes Xcode stellt nie einen fremden Cache her.
  - **Wann der Cache aufgefrischt wird:** Nach jedem Merge auf `main` bauen `Build cache (fast)` und `Build cache (ui)` denselben Stand wie die PR-Jobs, ohne Tests, und speichern den Cache. Ein PR startet damit von einem Cache, der höchstens einen Merge alt ist, statt vom letzten nächtlichen Lauf. Zusätzlich speichern die nächtlichen und manuellen Läufe auf `main` ihren Cache (siehe unten).
    - **Gleicher Build wie im PR-Job:** Der Cache-Build ist dieselbe Matrix wie der Testjob (`fast`, `ui`), mit `TAGWERK_BUILD_ONLY=1` statt der Tests. `app/test-all.sh` ruft dann statt `xcodebuild test` `xcodebuild build-for-testing` auf, mit denselben Schemata (Pakete, `Tagwerk`, `TagwerkUITests`), demselben Ziel (macOS bzw. Simulator, je Paket) und denselben DerivedData-Ordnern. Die App- und die UI-Stufe bauen auch im Testlauf mit demselben `build-for-testing`-Aufruf (danach `test-without-building`), die Pakete mit `xcodebuild test`, das aus `build-for-testing` und anschließendem Testlauf besteht; der Build ist also derselbe, nur der Testlauf entfällt. Dieselben Schritte davor (Änderungszeiten, Xcode 27.2, XcodeGen), derselbe Schlüssel (er enthält weder Ereignis noch Modus) und derselbe Pfad stellen sicher, dass ein PR den Cache so wiederherstellt wie jeden anderen von `main`. Der Simulator wird nicht gestartet, es werden keine Berechtigungen erteilt, die String-Catalog-Prüfung entfällt, `TAGWERK_UI_TEST_SET`, `TAGWERK_UI_TEST_RETRIES` und `TAGWERK_UI_ONLY` haben keine Wirkung.
    - **Dokumentation und Website:** Ein Push, der nur `docs/**`, `website/**` oder `*.md` ändert, startet den App-Workflow nicht (`paths-ignore` am `push`-Trigger), weil der Cache dann weiterhin zum Quellstand passt. Anders als bei PRs darf der Filter hier im Trigger stehen: Auf `main` verlangt kein Pflicht-Check ein Ergebnis, und GitHub wertet den Filter über alle Commits des Pushes aus (Merge, Rebase, Squash), während ein Vergleich nur des letzten Commits im Job `changes` frühere Commits desselben Pushes übersehen könnte. Jede andere Änderung (Code, `project.yml`, `Package.swift`, Skripte, der Workflow selbst) löst den Build aus.
    - **Abbruch und Dauer:** Die Gruppe für `push` bricht einen laufenden Cache-Build ab, sobald ein neuer Merge eintrifft (ein abgebrochener Lauf speichert keinen Cache). Folgen mehrere Merges schneller aufeinander als der Build dauert, wird der Cache erst nach dem letzten Merge der Serie aufgefrischt; PRs nutzen bis dahin den vorherigen. Der Lauf hat die Gruppe `Tests-push-refs/heads/main` und blockiert weder den nächtlichen noch einen manuellen Lauf (und umgekehrt); je Lauf belegt er zwei der fünf gleichzeitigen macOS-Jobs. Limit: 55 Minuten (Schritt 45), ausgelegt auf einen kalten Build. Mit warmem Cache ist nur der Unterschied seit dem letzten Cache zu bauen; geschätzt rund 10 bis 20 Minuten je Job inklusive Wiederherstellen und Speichern des Caches (Schätzung, noch nicht gemessen; nach den ersten Läufen mit Cache hier nachtragen).
  - **Speichern nur auf `main`:** Cache-Builds nach einem Merge sowie nächtliche und manuelle Läufe auf `main` speichern den Cache (auch nach fehlgeschlagenen Tests, sonst bliebe der `ui`-Cache bei einem roten Audit leer). Pull Requests stellen nur wieder her, und zwar den neuesten Cache von `main`, und bauen nur den Unterschied. Ein Cache, den ein PR schreibt, wäre nur für diesen PR sichtbar und würde bei jedem Push einen weiteren Eintrag zum Limit von 10 GB je Repository addieren. Vor dem Speichern werden `Index.noindex` und `Logs` entfernt. Der Job `Prune build caches` (Linux, eigene Berechtigung `actions: write`) behält je Job die neuesten zwei Caches von `main` (gleich ob aus einem Merge-Build, dem nächtlichen oder einem manuellen Lauf); zusätzlich verdrängt GitHub bei Überschreiten des Limits die am längsten nicht benutzten Einträge, und Einträge ohne Zugriff verfallen nach 7 Tagen.
  - **Start:** Bis zum ersten Lauf auf `main` (Merge, nächtlich oder `workflow_dispatch` auf `main`) gibt es keinen Cache, PRs bauen dann kalt. Auch der Merge dieser Änderung löst bereits einen Cache-Build aus.
  - **Nachweis:** Die Zusammenfassung jedes Jobs nennt den wiederhergestellten Cache, die Größe der Ordner und die Zahl der Kompilierschritte je Stufe. Bei warmem Cache sollten es nur wenige sein; liegt die Zahl nahe am kalten Lauf, greift die Änderungszeit-Methode nicht (z. B. weil Xcode mehr als die Änderungszeit auswertet) und der Cache bringt nichts.
  - **Nicht verwendet:** Xcodes Kompilier-Cache (`COMPILATION_CACHE_ENABLE_CACHING`, inhaltsbasiert, ab Xcode 26). Für Xcode 27.2 liegt keine geprüfte Apple-Quelle zu Umfang und Einstellungen vor (die Treffer stammen aus Drittdokumentation und Foren); er wäre die Ausweichlösung, falls der DerivedData-Cache mit Änderungszeiten nicht greift. Die einzigen externen Abhängigkeiten (swift-markdown, swift-cmark) sind klein.

### Lange Läufe auf GitHub (Regel für Agenten)

**Regel:** Der Mac (M4, 16 GB) ist der Engpass, und `app/test-all.sh` lässt nur eine UI-Teststufe gleichzeitig zu (UI-Sperre in `scripts/test-env.sh`). Deshalb laufen volle UI-Läufe, Testklassen, die Minuten dauern, und alle Wiederholungsserien für wackelige Tests **auf GitHub Actions**, ausgelöst mit `scripts/ci-remote-test.py`. Lokal bleiben nur Builds (`TAGWERK_BUILD_ONLY=1` bzw. `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`) und kurze gezielte UI-Tests (`TAGWERK_UI_ONLY=Klasse/Test`). Der volle lokale UI-Lauf ist nur der Notnagel bei einem GitHub-Ausfall.

```
scripts/ci-remote-test.py AssistantCardUITests                      # eine Klasse, ein Lauf (kein Wiederholen bei Fehlschlag)
scripts/ci-remote-test.py NotesUITests/testNoteInsert --repeat 8    # Serie: 8 Läufe, auf bis zu 4 macOS-Jobs verteilt
scripts/ci-remote-test.py A B --repeat 4 --collect-all              # Audit-Befunde sammeln (wie stress-audits.sh --collect-all)
scripts/ci-remote-test.py AgendaLayoutUITests --screenshots         # Planansichten mit Demodaten prüfen
scripts/ci-remote-test.py --full --timeout 300                      # alle UI-Tests in vier Shards
scripts/ci-remote-test.py --attach 12345678                         # auf einen früher gestarteten Lauf warten, Ergebnis ausgeben
```

- **Voraussetzung:** Der Branch ist gepusht und steht auf demselben Commit wie sein Remote-Branch (geprüft mit `git ls-remote`; ungepusht, hinterher oder auseinandergelaufen lehnt das Skript ab, Exit 3), `gh` ist angemeldet. Getestet wird der gepushte Commit, nicht der Arbeitsstand. Dieselbe Prüfung der Eingaben, die der Workflow macht (`scripts/ci-dispatch-plan.py`), läuft vorher lokal: Eine unbekannte Klasse oder Methode oder eine Serie, die nicht ins Zeitbudget eines Jobs passt, scheitert in Sekunden und nicht erst nach dem Build.
- **Eingaben von `workflow_dispatch`** (alle optional, ohne Eingaben bleibt der Lauf wie bisher): `selection` (`Klasse` oder `Klasse/testMethode`, durch Leerzeichen oder Komma getrennt; leer = alle UI-Tests in Shards), `repeat` (Wiederholungen, Standard 1, auf bis zu 4 UI-Jobs verteilt, braucht eine Auswahl), `fast` (`auto` = Fast-Job bei vollem Lauf ja, bei Auswahl nein; `yes`; `no`), `collect` (`none`, `collect`, `collect-all`: Audit-Sammelmodus wie `scripts/stress-audits.sh`), `screenshots` (Standard `false`), `token` (setzt das Skript).
- **Sichtprüfung mit Demodaten.** Bei einem manuellen Lauf mit `--screenshots` speichert der UI-Test bei einem Layout- oder Barrierefreiheitscheck die sichtbare App-Ansicht als PNG. Die Dateien stehen auf GitHub pro Job zwei Tage lang im Artefakt `layout-screens-<Nummer>`. Ein Test ohne Aufnahme liefert kein Bild. Die Option setzt den Ausführungsort auf GitHub und lässt sich mit `--full` kombinieren. Aufnahmen erfordern die Testumgebung `-TagwerkUITest` und die App im Vordergrund. Bei Pull Requests und automatischen Läufen bleibt der Export ausgeschaltet.
- **Den eigenen Lauf wiederfinden.** Wenn `gh workflow run` die Adresse des Laufs zurückgibt, prüft das Skript die darin enthaltene Lauf-ID und den Commit direkt. Sonst sucht es bis zu zehn Minuten nach dem eindeutigen Token im Titel (`Tests [rt-…]`) und prüft auch hier den Commit. Unter Last kann der Titel erst nach mehreren Minuten erscheinen. Mit `scripts/ci-remote-test.py --attach RUN_ID` kannst du das Warten fortsetzen, ohne den Lauf ein zweites Mal zu starten.
- **Wiederholungsserien:** `app/test-all.sh` führt die Auswahl `TAGWERK_UI_REPEAT`-mal aus (je Wiederholung ein eigener `xcodebuild`-Aufruf mit eigenem Log `iteration-<n>.log`, ohne Wiederholen bei Fehlschlag, ohne Abbruch beim ersten Fehler; ein wackelnder Test zeigt sich als fehlgeschlagen). Die Läufe sind über alle Jobs fortlaufend nummeriert (`TAGWERK_UI_REPEAT_OFFSET`). Auch eine Auswahl mit `--repeat 1` wiederholt nie: Das PR-Gate wiederholt einmal, ein Diagnoselauf zeigt die Wahrheit. Der Job `UI report` (Linux) fügt die Logs aller UI-Jobs zusammen und führt `scripts/stress-report.py` aus (derselbe Bericht wie bei `scripts/stress-audits.sh`: Läufe, Fehlschläge und Abbrüche je Test, Audit-Timeouts, gruppierte Fehlermeldungen, im Sammelmodus die Befunde nach Zahl der Wiederholungen). Fehlen Logs eines Jobs (Zeitlimit, Abbruch), stehen seine Wiederholungen als `MISSING` im Bericht und zählen als fehlgeschlagen. Der Bericht liegt als Job-Zusammenfassung und als Artefakt `ui-report`.
- **Zeitbudget:** Ein Job eines manuellen Laufs hat 6600 s (`TAGWERK_RUN_BUDGET_SECONDS`). Der Plan schätzt eine Wiederholung als Summe der Gewichte aus `app/TagwerkUITests/ui-test-durations.txt` (eine einzelne Methode als Klassengewicht geteilt durch die Zahl ihrer Tests) mal 1,3 für einen belasteten Runner, dazu 900 s für Build und Simulator-Start, und lehnt eine Serie ab, die nicht passt (mit der größten passenden Zahl in der Meldung). Reicht das Budget zur Laufzeit trotzdem nicht (kalter Build), startet die Schleife keine Wiederholung, die nicht mehr passt, und der Job scheitert laut mit `INCOMPLETE REPETITION SERIES: k of m repetitions … ran`, statt abgeschnitten zu werden. Größere Serien teilt man auf mehrere Läufe auf.
- **Ergebnis:** Das Skript wartet (mit `--full` standardmäßig bis zu 300 Minuten, sonst 150 Minuten, einstellbar über `--timeout`), gibt je Job Ergebnis und Dauer, den Bericht der Serie, die fehlgeschlagenen Tests aus den Job-Logs (`FAILED TESTS …`), die wiederholten Tests eines vollen Laufs (`RETRIED UI TESTS`) und die Namen der Artefakte aus und nennt `gh run download <ID> -D <Ordner>` für Logs und Ergebnisbündel (`test-failure-ui-shard-<n>`, 7 Tage). Zusammenfassungen von Jobs bietet GitHub nicht über die API an, deshalb liest das Skript den Bericht aus dem Artefakt und die Tests aus den Job-Logs. Exit-Codes: 0 alle Jobs grün, 1 ein Job fehlgeschlagen, 2 falsche Aufrufargumente, 3 abgelehnt vor dem Dispatch, 4 Zeitlimit des Wartens (der Lauf läuft weiter, `--attach`), 5 Lauf nicht gefunden, 6 abgebrochen.
- **Tests der Skripte:** `scripts/tests/test_ci_remote_test.py` (Lauf-Suche, Branch-Prüfung gegen ein temporäres Repository mit Remote, ganzer Ablauf mit einem `gh`-Stub), `test_ci_dispatch_plan.py`, `test_stress_report.py` und `test-all-ui-repeat.zsh` (Schleife mit Stubs).
- **Lokaler Ausweichlauf (`--where auto`, Standard):** GitHub gibt dem Repository fünf macOS-Jobs gleichzeitig; sind sie belegt, wartet ein manueller Lauf Stunden. Deshalb entscheidet `scripts/ci-remote-test.py` vor dem Dispatch (Logik: `scripts/ci_local_fallback.py`):
  1. **Belegung von GitHub:** Alle offenen Läufe (`queued`, `in_progress`, `waiting`, `pending`, `requested`) und deren Jobs mit dem Label `xcode-27` werden gezählt (laufende + wartende; ein Lauf, dessen Job `Changes` noch nicht fertig ist und dessen Matrix deshalb noch fehlt, zählt als ein Job). Läuft der neue Lauf sofort an (belegt + benötigte Jobs ≤ 5; benötigt sind UI-Jobs + Fast-Job + Skript-Tests), geht er an GitHub. Ein Fehler beim Lesen der Warteschlange bedeutet ebenfalls GitHub.
  2. **Sonst, wenn das Gate vor dem Start offen ist, läuft er lokal;** ist es zu, wird er wie bisher auf GitHub in die Warteschlange gestellt. `--full`, `--no-wait` und Läufe, deren Schätzung (600 s für Worktree, kalten Build und Simulator-Start, gemessen rund 210 s auf dem M4, + Wiederholungen × Schätzung von `scripts/ci-dispatch-plan.py` × 1,3, mit `--fast yes` + 1200 s) das lokale Budget von 30 Minuten übersteigt, laufen nie lokal.
  3. `--where github` verhält sich wie früher (keine zusätzlichen API-Aufrufe), `--where local` erzwingt lokal (zu, wenn das Gate geschlossen ist, Exit 3 mit den Gründen; `--ignore-load` hebt nur das Gate vor dem Start auf, die Überwachung während des Laufs bleibt), `--explain` gibt Entscheidung, Messwerte und Schwellen aus und startet nichts.

  **Das Gate und warum es so aussieht.** Gemessen auf dem Mac des Besitzers (M4, 10 logische CPUs: 4 Performance- und 6 Effizienzkerne, 16 GB) bei normaler Arbeit: Lastdurchschnitt 11,9 / 9,2 / 7,5 (später 23,9), Speicherdruck Stufe 1 (normal), Swap 7,05 von 8 GB belegt. Daraus folgt:

  | Signal | Vor dem Start | Während des Laufs | Begründung |
  |---|---|---|---|
  | Speicherdruck (`kern.memorystatus_vm_pressure_level`: 1 normal, 2 Warnung, 4 kritisch) | nur bei 1 | ab 2 über 60 s: Umzug | Das Signal, mit dem macOS selbst entscheidet, dass Apps Speicher abgeben müssen; direkt auf „der Mac wird zäh“ bezogen |
  | Swap | nur angezeigt | Wachstum über den Wert vom Start um mehr als 1,5 GB über 60 s: Umzug | Swap bleibt nach dem Druck stundenlang belegt (7 GB bei Druck 1), eine absolute Grenze würde nie öffnen; das Wachstum zeigt, dass der Lauf selbst Speicher verdrängt |
  | Lastdurchschnitt (1 min) | unter 1,5 × CPUs (15) | nie | Zählt lauffähige Threads inklusive Effizienzkernen und I/O-Wartenden; macOS gibt interaktiver Arbeit eine höhere Dienstgüte, eine Last von 12 auf 10 CPUs fühlt sich nicht träge an. Nur ein grobes Startkriterium; während des Laufs erzeugen `xcodebuild` und der Simulator die Last selbst, sie würde jeden Lauf abbrechen |
  | Netzteil (`pmset -g batt`) | Netzbetrieb (`TAGWERK_CI_REQUIRE_AC=0` erlaubt Akku) | nicht geprüft | Ein Lauf entlädt einen Akku in Minuten |
  | Freier Platz | mindestens 25 GB | nicht geprüft | Kalter Build, DerivedData und Simulator brauchen rund 10 GB |
  | UI-Sperre (`ui-stage.lock`) und Sperre des Ausweichlaufs (`local-ci.flock`, `flock`) | beide frei | – | Nie warten: Eine belegte Sperre schließt das Gate; `test-all.sh` läuft mit `TAGWERK_UI_LOCK_WAIT_SECONDS=0` und `TAGWERK_SLOT_WAIT_SECONDS=0`, sein Exit-Code 2 (Sperre oder Simulator-Platz belegt) schickt den Lauf an GitHub |

  Ein Wert, der nicht gelesen werden kann, schließt das Gate vor dem Start; während des Laufs ist er kein Grund zum Umzug.

  **Ablauf eines lokalen Laufs.** Worktree am gepushten Commit (`git worktree add --detach ~/Library/Developer/Tagwerk/local-ci/<Token>/src <SHA>`), eigenes DerivedData in `…/<Token>/DerivedData`, danach `app/test-all.sh` mit den Eingaben des Workflow-Jobs: immer `TAGWERK_UI_ONLY`, `TAGWERK_UI_REPEAT` (auch bei einer Wiederholung, damit ein Auswahllauf wie auf GitHub nie wiederholt), `TAGWERK_UI_REPEAT_OFFSET=0`, `TAGWERK_UI_COLLECT` bei `--collect`; mit `--fast yes` zuerst ein Aufruf mit `TAGWERK_SKIP_UI_TESTS=1` (bei Fehlschlag entfällt die UI-Stufe). Das Skript läuft in eigener Sitzung mit `taskpolicy -c utility`. Alle 15 s wird gemessen (Datei `gate-samples.txt`). Bleibt das Gate 60 s zu (oder dauert der Lauf mehr als das Doppelte des Budgets), geht `SIGTERM` an die Prozessgruppe: Die Falle von `test-all.sh` stoppt den Watchdog (der `xcodebuild` in einer eigenen Sitzung beendet), fährt den Pool-Simulator herunter und gibt die Sperren frei (`tagwerk_cleanup_run`). Erst nach bis zu 150 s ohne Ende folgt `SIGKILL`, und übrig gebliebene Prozesse werden nur über den eindeutigen Ordner des Laufs in ihrer Kommandozeile gefunden, nie über den Namen; der Simulator wird nur heruntergefahren, wenn er zum Pool gehört (`Tagwerk Tests Slot N`) und die ID aus der Ausgabe des Laufs stammt. Danach wird derselbe Lauf auf GitHub gestartet („MOVED TO GITHUB: <Grund>“). Worktree und DerivedData werden in jedem Fall entfernt; die Logs bleiben sieben Tage unter `~/Library/Developer/Tagwerk/local-ci-logs/<Token>/` (`ui/` bzw. `fast/` mit `local-run.log`, den `xcodebuild`-Logs und `ui-repetition-report.txt`).
  **Priorität, ehrlich:** `taskpolicy -c utility` wirkt auf den Teil, der von `test-all.sh` gestartet wird, nicht auf den Simulator: CoreSimulator startet `launchd_sim`, die App und den XCTest-Runner, sie behalten ihre normale Priorität. Im Messlauf (`priority-snapshot.txt` im Log-Ordner) zeigten `xcodebuild`, der Watchdog und die Compiler (`swift-frontend`) `nice 5`, das Skript `test-all.sh` selbst, seine Unterprozesse in der Testphase und `launchd_sim` `nice 0`. Der Testlauf wird also nicht gebremst (er hat eigene Zeitlimits), der Build läuft mit etwas geringerer Priorität; wie stark das den Besitzer entlastet, ist nicht gemessen. `TAGWERK_CI_PRIORITY=background` (`taskpolicy -b`) würde zusätzlich I/O drosseln und die Arbeit auf Effizienzkerne legen und dadurch Zeitüberschreitungen in UI-Tests riskieren.
  **Schwellen** (Umgebungsvariablen, Standard in Klammern): `TAGWERK_CI_WHERE` (`auto`), `TAGWERK_CI_LOAD_FACTOR` (1,5), `TAGWERK_CI_SWAP_GROWTH_GB` (1,5), `TAGWERK_CI_DISK_FREE_GB` (25), `TAGWERK_CI_REQUIRE_AC` (1), `TAGWERK_CI_GATE_GRACE_SECONDS` (60), `TAGWERK_CI_GATE_INTERVAL_SECONDS` (15), `TAGWERK_CI_LOCAL_BUDGET_MINUTES` (30), `TAGWERK_CI_MACOS_JOB_LIMIT` (5), `TAGWERK_CI_PRIORITY` (`utility`; `background`, `nice`, `none`), `TAGWERK_CI_TERMINATE_WAIT_SECONDS` (150), `TAGWERK_CI_LOCAL_OVERHEAD_SECONDS` (600) und `TAGWERK_CI_LOCAL_FAST_SECONDS` (1200) für die Schätzung. Nur für Tests: `TAGWERK_CI_TEST_GATE=open;close-on=TEXT` ersetzt die Messung durch gute Werte und lässt den Speicherdruck ab der ersten Ausgabezeile mit TEXT kritisch lesen. Die Pull-Request-Checks sind davon nicht betroffen.

Zusätzliche Umgebungsvariablen von `app/test-all.sh` und `scripts/test-env.sh` (ohne Angabe bleibt das lokale Verhalten unverändert):

- `TAGWERK_DEVELOPER_DIR` wählt ein anderes Xcode statt `/Applications/Xcode.app` (auch für `scripts/sync-strings.sh`).
- `TAGWERK_ONLY_UI_TESTS=1` führt nur die Stufe „app UI tests“ aus (keine Pakettests, keine App-Tests, keine Katalogprüfung).
- `TAGWERK_BUILD_ONLY=1` baut nur und testet nicht: Jede Stufe, die Tests ausführen würde, ruft `xcodebuild build-for-testing` mit denselben Schemata, demselben Ziel und denselben DerivedData-Ordnern auf. Zusammen mit `TAGWERK_SKIP_UI_TESTS=1` (Pakete und App) oder `TAGWERK_ONLY_UI_TESTS=1` (App und UI-Test-Runner) wählt man die Stufen wie in den CI-Jobs. Der Simulator wird nicht gestartet, die String-Catalog-Prüfung entfällt, die Variablen zur Testauswahl haben keine Wirkung. CI nutzt das nach jedem Merge auf `main`, um den Build-Cache aufzufrischen.
- `TAGWERK_KEEP_SIMULATOR=1`, `TAGWERK_SIMULATOR_SLOTS`, `TAGWERK_SLOT_WAIT_SECONDS`, `TAGWERK_UI_LOCK_WAIT_SECONDS` und `TAGWERK_LOCK_DIR` steuern den Simulator-Pool und die Sperren (siehe oben).
- `TAGWERK_TEST_LOG_DIR` setzt den Ordner für die Logs, `TAGWERK_TEST_RESULTS_DIR` legt die `.xcresult`-Bundles dort ab: eines je Stufe für die Tests (`<Stufe>.xcresult`) und eines für den Build einer getrennt gebauten Stufe (`<Stufe>-build.xcresult`).
- `TAGWERK_UI_TEST_SET` wählt den UI-Testsatz: `full` (Standard) führt alle UI-Tests aus, `pr` lässt die Tests aus `nightly-only.txt` aus. Fehlt die Datei, bricht die Stufe mit einer Meldung ab.
- `TAGWERK_UI_ONLY` führt nur die genannten UI-Testklassen oder `Klasse/Test`-Einträge aus (durch Leerzeichen getrennt, übersetzt in `-only-testing:`). Die Variable setzt implizit `TAGWERK_ONLY_UI_TESTS=1`, gilt vor `TAGWERK_UI_TEST_SET` und lässt sich nicht mit `TAGWERK_SKIP_UI_TESTS=1` kombinieren.
- `TAGWERK_UI_TEST_RETRIES` steuert die gezielte Wiederholung fehlgeschlagener UI-Tests (siehe „Wiederholung“ oben): `1` oder nicht gesetzt (Standard, auch lokal) wiederholt, `0` oder leer nicht. Die wiederholten Tests stehen unter `RETRIED UI TESTS` (zusätzlich in `<Log-Ordner>/retried-ui-tests.md`). Nur die UI-Stufe wiederholt.
- `TAGWERK_UI_REPEAT=N` führt die Auswahl von `TAGWERK_UI_ONLY` N-mal hintereinander aus (Wiederholungsserie, siehe „Lange Läufe auf GitHub“): je Lauf ein eigenes Log `iteration-<n>.log` und Ergebnisbündel, kein Wiederholen bei Fehlschlag, kein Abbruch beim ersten Fehler, am Ende der Bericht von `scripts/stress-report.py` (auch in `<Log-Ordner>/ui-repetition-report.txt`). `TAGWERK_UI_REPEAT_OFFSET` verschiebt die Nummern (für Serien, die auf mehrere Jobs verteilt sind), `TAGWERK_UI_COLLECT=collect|collect-all` schaltet den Audit-Sammelmodus ein. Nicht kombinierbar mit `TAGWERK_UI_SHARD`.
- `TAGWERK_UI_SHARD=I/N` führt nur Shard I von N der UI-Testklassen aus (Shard 1 bis N-1 mit `-only-testing`, der letzte Shard als Rest mit `-skip-testing` für alle Klassen der anderen, sodass eine vom Skript nicht erkannte Klasse im letzten Shard läuft und nicht in keinem; siehe „Jobs und Pflicht-Checks“ oben; die Shards zusammen sind der Satz von `TAGWERK_UI_TEST_SET`; schließt `TAGWERK_UI_ONLY` aus). `scripts/ui-test-shards.py plan 2 --set pr` zeigt die Aufteilung.
- Watchdog: `TAGWERK_UI_SILENCE_SECONDS`, `TAGWERK_UI_MAX_SECONDS`, `TAGWERK_STAGE_SILENCE_SECONDS`, `TAGWERK_STAGE_MAX_SECONDS`, `TAGWERK_HEARTBEAT_SECONDS` (siehe „Hänger“ oben; `0` schaltet ein Limit ab) und `TAGWERK_BOOT_TIMEOUT_SECONDS` (Start des Simulators vor den UI-Tests). Dazu `TAGWERK_RUN_BUDGET_SECONDS` (Zeitbudget des ganzen Laufs) und `TAGWERK_SIMULATOR_QUIET=0` (Hintergrunddienste des Simulators laufen lassen).

Einen CI-Lauf lokal nachstellen (jeweils eine Stufengruppe wie im Workflow):

```zsh
TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh   # entspricht „Tests (fast)“
TAGWERK_ONLY_UI_TESTS=1 TAGWERK_UI_TEST_SET=pr app/test-all.sh   # entspricht beiden „UI shard“-Jobs des PR-Laufs zusammen (Wiederholung ist der Standard)
TAGWERK_ONLY_UI_TESTS=1 TAGWERK_UI_TEST_SET=pr TAGWERK_UI_SHARD=1/2 app/test-all.sh   # nur „UI shard (1/2)“
scripts/run-script-tests.sh   # entspricht „Script tests“
TAGWERK_ONLY_UI_TESTS=1 app/test-all.sh   # entspricht „Tests (ui)“ im nächtlichen Lauf (alle UI-Tests, ein Wiederholungsversuch)
TAGWERK_UI_ONLY="TaskFlowUITests SearchUITests/testFoo" app/test-all.sh   # nur einzelne UI-Klassen oder -Tests
TAGWERK_BUILD_ONLY=1 TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh   # entspricht „Build cache (fast)“ nach einem Merge (nur bauen)
TAGWERK_BUILD_ONLY=1 TAGWERK_ONLY_UI_TESTS=1 app/test-all.sh   # entspricht „Build cache (ui)“ nach einem Merge (nur bauen)
TAGWERK_ONLY_UI_TESTS=1 TAGWERK_TEST_RESULTS_DIR=/tmp/tagwerk-results app/test-all.sh   # zusätzlich mit .xcresult-Bundle
```

Die Sperrlogik des Simulator-Pools und der UI-Stufe (Vergabe, Warten, Übernahme verwaister Sperren, Herunterfahren auch nach SIGTERM) prüft `zsh scripts/tests/test-env-locks.zsh`, das Zusammenspiel in `app/test-all.sh` (Platz, UI-Sperre, Herunterfahren) `zsh scripts/tests/test-all-simulator-pool.zsh`, das Aufräumskript (Probelauf, `--apply`, geschützte Einträge) `zsh scripts/tests/clean-test-env.zsh`; beide arbeiten mit Attrappen für `xcrun` und `git`. Die Auswahl der UI-Tests und die Auswertung der Wiederholungen prüft `zsh scripts/tests/test-all-ui-selection.zsh` ohne Simulator, den Ablauf der gezielten Wiederholung (zweiter Aufruf, Grenze von fünf Tests, Schalter) `zsh scripts/tests/test-all-ui-retry.zsh` mit Attrappen; die Aufrufe des Build-only-Modus prüft `zsh scripts/tests/test-all-build-only.zsh` mit Attrappen für `xcodebuild`, `xcodegen` und `xcrun` (es wird nichts gebaut). Das Entfernen und Prüfen der eingebetteten Ressourcen-Bundles (auch in den App-Erweiterungen) prüft `zsh scripts/tests/test-all-resource-bundles.zsh` an einem nachgebauten Produktordner.

Den Workflow selbst prüft `actionlint` (Homebrew: `brew install actionlint`, Aufruf im Repository-Root); `.github/actionlint.yaml` ergänzt das Label `xcode-27`, das die mitgelieferte Labelliste noch nicht kennt.

```zsh
app/test-all.sh          # Swift package tests (on the Mac where possible), app tests in the simulator
scripts/install-dev.sh   # Install the current checkout using the local device configuration
```
