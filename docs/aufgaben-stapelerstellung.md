# Bestätigte Aufgaben aus Meetings und Playbooks

Diese Schnittstellen stehen in `AppEnvironment` bereit. Die aufrufende Ansicht übernimmt Vorschau, Auswahl, Freigabe und Rückfragen. Ein Neustart löst keinen Schreibvorgang in einer Aufgabenquelle aus.

## Bestätigen und fortsetzen

1. Für ein Meeting die Zuordnung zur Nachbereitung lokal speichern. Beim Playbook zuerst relative Fristen, freie Tage und mögliche Duplikate prüfen. Für jeden Lauf und jeden ausgewählten Schritt eine stabile UUID vergeben. Die Lauf-ID vor dem Start beim zugehörigen Vorgang auf diesem Gerät sichern.
2. Nur freigegebene Aufgabenfelder in `ConfirmedTaskBatch.Step` aufnehmen. Keine Teilnehmeradressen, gesperrten Notizen, Rohprotokolle oder Zugangsdaten übernehmen. Die Vorschau zeigt das konkrete Konto, die Liste oder das Projekt, den Inhalt von `step.draft` sowie die lokale Last. Die Checkliste steht als Text in der Notiz.
3. Nach ausdrücklicher Bestätigung `createConfirmedTasks` aufrufen. Der Dienst prüft alle Ziele, speichert zuerst die lokale Gruppe und verarbeitet danach die externen Schritte in der bestätigten Reihenfolge. `progress.active` nennt die gerade bearbeiteten Schritt-IDs.
4. Über `stageLocal` kann die Meeting-Nachbereitung im selben SwiftData-Kontext wie die lokalen Aufgaben ihre Zuordnung von Schritt-ID zu TaskID und den Abschluss vormerken. Der Aufrufer speichert den Kontext nie selbst. Bei ausschließlich externen Aufgaben muss der Aufrufer den lokalen Abschluss separat einmalig speichern. Bei einer erneuten lokalen Ausführung denselben Hook mitgeben.
5. Beim erneuten Öffnen `restoreTaskBatch` mit der gespeicherten Lauf-ID aufrufen. `DeviceTaskBatchJournal.batchIDs()` liefert die lokalen IDs auch dann, wenn der Navigationsverweis fehlt. Eine fehlende oder unlesbare Datei erfordert eine Prüfung. Keinen Ersatzlauf anlegen.
6. Für `resumeTaskBatch` nur erneut bestätigte IDs aus `pendingIDs` und `retryableIDs` wählen. Eine fehlgeschlagene lokale Gruppe kann nur gemeinsam wiederholt werden. Ein externer Wiederholungsversuch wiederholt den lokalen Abschluss nie.

## Nachbereitung im Termin

Unter „Nachbereiten“ erzeugt „Lokal abschließen“ eine eigene Entscheidungsnotiz, die gewählten lokalen Aufgaben und auf Wunsch Wartevermerke mit Nachfasstermin sowie einen Kontakteintrag für den Termintag. Ein Wartevermerk gehört zu einer neuen lokalen Aufgabe. Die manuelle Kontaktauswahl nennt Name und Freundeskreis. Gleichnamige Personen im selben Kreis sind bis zur eindeutigen Zuordnung ausgeblendet. Eine bereits vermerkte Begegnung am selben Tag bleibt erhalten. Die Nachbereitung liest keine vorhandenen Notiztexte und verändert weder den Termin noch die Einladung.

Der bisherige SwiftData-Speicher erhält die zusätzliche Tabelle `MeetingFollowUpRecord`. Für frühere Termine wird kein Abschluss abgeleitet. Pro Kalender und Termininstanz identifiziert ein Hash den lokalen Beleg. Für Serientermine zählt der ursprüngliche Zeitpunkt zusammen mit der externen Serienkennung, ersatzweise der lokalen Basis-ID. Ältere Belege werden beim Öffnen über die bisherige Termin-ID zugeordnet. Er verknüpft die Lauf-ID mit der Notiz-ID und den lokalen Aufgaben-IDs. Ein reiner Notizabschluss benötigt kein Journal. Für lokale Aufgaben bleiben die lokalen Eingaben bis zum erfolgreichen Speichern als ausstehend im Beleg. Derselbe Speichervorgang legt die Ergebnisse an, entfernt diese Eingaben und setzt die Abschlusszeit. Der Beleg gehört weder zur App-Sicherung noch zum privaten Abgleich.

Bei Aufgaben beginnt der Lauf mit einem verschlüsselten Journal aus ausschließlich ausstehenden Schritten. Der erste Aufruf über `resumeTaskBatch` umfasst nur die lokale Gruppe. Externe Ziele dürfen offline bleiben. Das Öffnen des Belegs sendet nichts. Erst „Zum Senden freigeben“ und „Jetzt senden“ bestätigen genau eine externe Aufgabe. Der Dienst vergleicht bei Erinnerungen Liste und EventKit-Quelle, bei GitHub Anmeldung und stabile Benutzer-ID, bei Jira Konto und standortgebundene Projekt-ID. Das zusätzliche optionale Feld `sourceAccountID` lässt ältere Journale lesbar. Ein fehlendes Journal bei vorhandenem Aufgabenbeleg blockiert die Ausführung.

## Unklare Ergebnisse abgleichen

Den ursprünglichen Dienst im bestätigten Konto aktualisieren. Bei Erinnerungen die genaue Liste öffnen, bei GitHub im Repository und bei Jira im betreffenden Projekt suchen. Titel, Notiz, Checkliste, Fälligkeit, Erstellzeit und gegebenenfalls die Projektzuordnung vergleichen.

| Ergebnis | Vorgehen |
| --- | --- |
| `created` mit Warnung | Die bestehende Aufgabe öffnen und fehlende Felder oder Last prüfen. Die Aufgabe bleibt erstellt. |
| `jiraCreated` | Jira hat die Erstellung angenommen. Den gespeicherten Vorgangsschlüssel oder die numerische ID prüfen. |
| `unconfirmed` | Die Quelle kann den Schreibvorgang bereits angenommen haben. Bei GitHub kann beispielsweise nur die Projektzuordnung fehlgeschlagen sein. |
| Eindeutiger Treffer | Nach ausdrücklicher Bestätigung das aktuell geladene Element an `confirmTaskBatchMatch` übergeben. Die Zuordnung aktualisiert nur den lokalen Beleg. |
| Kein eindeutiger oder sichtbarer Treffer | Offen lassen. Fehlende Rechte, Filter und verzögerte Suchergebnisse können eine vorhandene Aufgabe verbergen. Es gibt keine Freigabe zum erneuten Senden. |

Lokale Aufgaben erkennt der Dienst nach einer Unterbrechung an vorab reservierter ID und Erstellzeit. Fehlt der Nachweis, bleibt der Schritt ungeklärt. Eine Ausnahme gilt bei einer noch ausstehenden Nachbereitung desselben Laufs. Beim erneuten Öffnen prüft die App, ob jede lokale Aufgabe reserviert und noch ungeklärt ist. Fehlen alle diese Aufgaben im Speicher und stehen alle externen Schritte noch aus, kann der Nutzer den lokalen Abschluss manuell wiederholen. Ein abgeschlossener Beleg schließt das auch nach einer späteren Löschung aus. Bei einem Fehler nach dem Schreiben enthält `TaskBatchError.checkpoint` den letzten bekannten Stand. Diesen nur in der geschützten Ansicht behandeln.

## Lokale Sammelrücknahme

`previewTaskBatchUndo` liefert die aktuell rücknehmbaren Aufgaben. Die Ansicht zeigt die Liste und weist auf die verbleibenden Aufgaben hin. Nach Bestätigung genau diese Vorschau an `undoConfirmedTasks` übergeben. Veraltete Vorschauen verwerfen und neu bestätigen lassen. Bei ungespeicherten Änderungen im Hauptkontext zuerst den laufenden Bearbeitungsvorgang abschließen.

Die Rücknahme prüft Identität, Revision, Inhalt, offenen Status, Last einschließlich Änderungszeit sowie Verknüpfungen erneut. Sie entfernt die bestätigten lokalen Aufgaben, ihre Lastwerte und die zugehörigen Erstellungsaktivitäten in einem Speichervorgang. Ändert sich ein ausgewählter Eintrag, bleibt die gesamte Auswahl erhalten. Erinnerungen, GitHub und Jira bleiben unberührt. Nach einer Rücknahme sind weitere Erstellungen dieses Laufs gesperrt. Ein unterbrochener Löschvorgang wird beim Öffnen ausschließlich abgeglichen.

## Lokaler Speicher

Das Journal speichert pro Bestätigung einen mit AES-GCM verschlüsselten Stand in Application Support. Die Lauf-ID ist an die Datei gebunden. Der Schlüssel bleibt im gerätegebundenen Schlüsselbund. Der Ordner ist von Gerätesicherungen ausgeschlossen, die Dateien unterliegen vollständigem Dateischutz. Es gibt keinen Sync, Export oder Telemetrieversand des Journals. Die regulären Aufgaben unterliegen weiterhin den Regeln ihrer jeweiligen Quelle. Die Lauf-ID und das Journal gelten nur auf diesem Gerät. Es gibt keine automatische Bereinigung der Belege.
