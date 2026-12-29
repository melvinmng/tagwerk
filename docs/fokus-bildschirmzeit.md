# App-Sperre mit „Immer erlaubt“ auf dem iPhone prüfen

**Offen.** Der Schalter, der Bildschirmzeit-Zugriff und die tatsächlich erreichbaren Apps sind drei verschiedene Prüfpunkte. Das Ziel ist, Ausnahmen ausschließlich in iOS zu pflegen. Die Prüfung gilt jeweils für die getestete iOS-Version und den signierten Build.

## Voraussetzungen

- Einen signierten Tagwerk-Build mit der Änderung aus #521 und der zugehörigen Fokus-Erweiterung auf einem Test-iPhone verwenden. Buildnummer, iOS-Version und Datum notieren. Keine Neuinstallation auf einem produktiv genutzten Gerät.
- Zwei entbehrliche, gewöhnlich sperrbare Apps A und B ohne weitere aktive Limits auswählen. Den Ausgangszustand notieren. Beide müssen vor dem Test geöffnet werden können. Wichtige Apps und Systemdienste sind ungeeignet.
- Unter **Einstellungen → Bildschirmzeit → Immer erlaubt** nur für dieses Testpaar A zulassen und B nicht zulassen. Alle anderen Einträge unverändert lassen.
- In Tagwerk unter **Einstellungen → Fokus-Timer → App-Sperre** prüfen, dass der Schalter bei einer unkonfigurierten Installation an ist. Vor der Freigabe und vor der Bestätigung dürfen beide Apps weiterhin öffnen. Bildschirmzeit freigeben. Auf einer bislang unkonfigurierten Testinstallation **Ohne eigene Ausnahmen fortfahren** einmal ausdrücklich bestätigen. Keine eigenen Ausnahmen auswählen. Eine vorhandene persönliche Liste nicht zum Test löschen.
- Nur zu einem Zeitpunkt testen, an dem eine vorübergehende Sperre aller sperrbaren Apps vertretbar ist. Bei unerwarteter Sperre Fokus in Tagwerk sofort beenden.

## Zwei Durchläufe

Für jeden Durchlauf eine kurze Fokuszeit starten. A und B in jeder Phase tatsächlich öffnen. Nach Durchlauf 1 nur in iOS die Zuordnung von A und B vertauschen. Die Tagwerk-Einstellungen unverändert lassen. Einen neuen Fokus starten.

| Phase | Durchlauf 1 · nur A immer erlaubt | Durchlauf 2 · nur B immer erlaubt |
| --- | --- | --- |
| Vor Beginn | Beide frei | Beide frei |
| Arbeitsphase | A frei, B gesperrt | A gesperrt, B frei |
| Pause | Beide frei | Beide frei |
| Fortsetzen | A frei, B gesperrt | A gesperrt, B frei |
| Ende | Beide frei | Beide frei |

Anschließend die ursprüngliche iOS-Auswahl wiederherstellen. Keine personenbezogenen Daten, App-Namen oder Bildschirmfotos der Ausnahmeliste erfassen. Als Beleg genügen Build, iOS-Version und pro Phase das beobachtete Ergebnis für A und B.

**Bestanden auf diesem Gerät** nur bei vollständiger Übereinstimmung beider Durchläufe. Sind beide Apps gesperrt, ist das Ziel der einmaligen Pflege nicht erreicht. Sind beide frei, ist die Sperrwirkung nicht nachgewiesen. Bleibt immer dieselbe App frei, ist eine dynamische Übernahme nicht belegt. Eine lokale Auswahlliste kann als Ersatz dienen, erfüllt aber das ursprüngliche Ziel nicht.

## Technische Grenze

Tagwerk setzt in `FocusShieldStore.live()` die Richtlinie `.all(except: exceptions)` im eigenen Store. Bei obigem Test ist die Ausnahmemenge leer. [Apple beschreibt die ausdrücklich übergebenen Ausnahmen](https://developer.apple.com/documentation/managedsettings/shieldsettings/activitycategorypolicy/all%28except%3A%29). Die automatische Berücksichtigung von „Immer erlaubt“ ist dort nicht zugesichert. In den öffentlichen Schnittstellen von FamilyControls, ManagedSettings und DeviceActivity im geprüften iOS-27.2-SDK ist kein Zugriff auf diese Systemliste ausgewiesen. Der Test prüft deshalb die Wirkung auf dem Gerät. Er belegt keinen Import der Liste.
