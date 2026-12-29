# „Später“ bei Freunden vorzeitig beenden

Öffne unter **Freunde** die Kontaktdetails einer Person. Solange „Später“ den Meldetermin noch verschiebt, erscheint dort **Verschiebung aufheben**. Die Melde-Ampel wird sofort anhand des bisherigen Kontaktverlaufs und des eingestellten Rhythmus neu berechnet. Die Freundesliste und der Vorschlag im Tagesstart berücksichtigen den aktualisierten Status.

Der Kontaktverlauf und eine bestehende Pause bleiben erhalten. Bei einer pausierten Person kann die Verschiebung ebenfalls aufgehoben werden. Die Person bleibt bis zum Antippen von **Fortsetzen** pausiert.

## Prüfung

- `FriendSuggestionTests` prüft die sofortige Rückkehr in „Jetzt melden“ und den Tagesstart, den unveränderten Verlauf, das Aufheben bei bestehender Pause und die Behandlung einer abgelaufenen Verschiebung.
- `FriendsManageUITests/testCancelPostponementUpdatesTheOpenDetail` prüft den Wechsel der Aktion und die Statusanzeige direkt in der geöffneten Kontaktansicht.
