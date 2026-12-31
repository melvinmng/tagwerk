# Namen in der Freundesliste ändern

Öffne unter **Freunde** eine manuell angelegte Person und tippe unter ihrem Namen auf **Name ändern**. Korrigiere den Vornamen, den Nachnamen oder beide Felder. Ein einzelner Name genügt. **Sichern** wird aktiv, sobald sich der Name nach Entfernen äußerer Leerzeichen geändert hat. **Abbrechen** verwirft den Entwurf.

Die Person behält ihre ID, ihren Verlauf, ihre Notiz, ihren Geburtstag, ihren Kreis und ihren Rhythmus. Die Liste sortiert sich neu. Die Suche verwendet den neuen Namen. Bei einem aktiven Filter auf den alten Namen kann die Person deshalb aus der Trefferliste verschwinden.

Für importierte Personen bleibt **Aus Kontakten aktualisieren** der Weg zur Namensänderung.

## Regressionstests

- `FriendNameTests` prüft die Namensregeln, den Datenerhalt, die Sortierung, beide Suchquellen, die Kontaktaktualisierung und veraltete Entwürfe.
- `FriendNameUITests` prüft das Abbrechen und Sichern im Detail, die anschließende Suche und die verfügbaren Aktionen für importierte Personen.
