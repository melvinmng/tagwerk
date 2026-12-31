# Hinweis bei Links zu deaktivierten Modulen

Ein Link oder Kurzbefehl zu einem deaktivierten Modul öffnet „Module verwalten“. Die Liste scrollt einmal zur betroffenen Zeile. Dort bleibt der Hinweis nach dem Scrollen sichtbar. Erst eine ausdrückliche Aktivierung schaltet das Modul ein.

Ein weiterer Link ersetzt Hinweis und Scrollziel. Eine gewöhnliche Einstellungsnavigation verwirft den Hinweis auch dann, wenn die Suche zur selben Zeile führt. Beim Verlassen der Seite über den Navigationspfad verfallen Hinweis und ausstehendes Scrollziel. So bleibt auch bei schnellem Zurückgehen kein Auftrag für das nächste Öffnen übrig.

## Prüfung auf iOS

1. Notizen und Erfassen deaktivieren. Über einen Notizen-Link die Modulverwaltung öffnen. Hinweis und ausgeschalteten Schalter für Notizen zusammen prüfen.
2. Bei offener Seite einen Link zu Erfassen aufrufen. Die Liste soll zu Erfassen scrollen und nur dort einen Hinweis zeigen.
3. Zurückgehen und „Routinen und Module“ → „Module verwalten“ öffnen. Beide Schalter bleiben aus, beide Hinweise fehlen.
4. Den Link erneut öffnen und über die Suche dieselbe oder eine andere Modulzeile auswählen. Nur das Suchziel soll fokussiert werden. Auch nach einer Suche nach einer anderen Einstellungsseite darf kein Hinweis wiederkehren.
5. Bei ausstehender Finanzfreigabe die Aktivierung abbrechen. Finanzen bleibt aus. Bei aktivem Wecker muss das Ausschalten des Weckermoduls weiterhin blockiert sein.

Die Suite `DisabledModuleNavigationTests` prüft die Navigationszustände und die Finanzfreigabe. Den Weckerschutz deckt `ModuleControllerTests.activeAlarmsBlockDisablingAlarmModule` ab. Sichtbarkeit und Scrollposition sind auf iOS zu prüfen.
