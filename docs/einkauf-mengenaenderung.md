# Geänderte Einkaufsmengen

Steht „1 l Milch“ auf der Liste und wird „2 l Milch“ eingegeben, melden Eingabezeile und Siri nach dem Speichern „Menge für Milch auf 2 l geändert“. Bei mehreren Angaben zum selben Artikel zählt die zuletzt erfolgreich gespeicherte Menge.

Maßgeblich ist die sichtbare erste Notizzeile vor und nach dem Speichern. Gleiche oder fehlende Mengen und geschützte mehrzeilige Notizen bleiben bei „steht schon drauf“. Bei einem Schreibfehler bleibt die fehlgeschlagene Eingabe im Entwurf.

`AddReport.alreadyOnList` enthält weiterhin alle erfolgreich verarbeiteten offenen Treffer in Eingabereihenfolge. `quantityChanges` ergänzt die geänderten Mengen. `update_shopping` gibt sie bei Bedarf als `quantity_changes` mit `name` und `quantity` aus. Wieder geöffnete Artikel und Mengenerhöhungen aus Rezepten bleiben eigene Fälle.
