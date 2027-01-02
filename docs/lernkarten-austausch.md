# Eigene Lernkarten austauschen

## Sammlung und Fälligkeit

`RecallLibrary` enthält ausschließlich eigene Decks und Karten. Die mitgelieferten Advice-Karten bleiben getrennt. `addDeck` und `addCard` liefern UUIDs zurück und akzeptieren beim Wiederaufbau vorhandene IDs. Namen und Karteninhalte dürfen mehrfach vorkommen. Name, Vorder- und Rückseite müssen jeweils mehr als Leerraum enthalten. Der eingegebene Text bleibt unverändert. Es gibt keine feste Mengenbegrenzung. Sammlung, Verlauf und Austauschdatei müssen in den Arbeitsspeicher passen.

`RecallSource` verweist über `kind` (`note` oder `book`) und `id` auf eine Quelle. Die optionale `page` zählt ab 1. Der Austausch enthält nur den Verweis. Ob die Quelle auf dem Zielgerät existiert und geöffnet werden darf, muss die App prüfen.

`dueCards(on:deckID:)` liefert in Einfügereihenfolge alle ungesehenen und bis zum angegebenen Tag fälligen Karten. Ohne Deck-ID gilt die Auswahl für die gesamte Sammlung. Der Aufrufer bildet den lokalen `PlanDay` mit einem gregorianischen Kalender in der gewünschten Zeitzone.

Für jede bewusste Bewertung einmal ein `RecallReview` erzeugen und mit `review(cardID:event:)` anwenden. Bei Wiederholung desselben Vorgangs dieselbe Ereignis-ID verwenden. Bereits verwendete IDs werden in der gesamten Sammlung mit `duplicateReview` abgewiesen, auch nach einem Archivimport. Die Ausführung muss der Aufrufer auf einer gemeinsamen Sammlung serialisieren. Zwei unabhängige Kopien erkennen gegenseitige Änderungen nicht.

Gleiche Tage sind zulässig, rückdatierte Ereignisse vor der letzten Bewertung der Karte werden abgewiesen. Das gilt auch bei Reisen über die Datumsgrenze. Nach einem Fehler bleiben Zustand und Ereignis-IDs unverändert. `card(id:)` liefert den aktuellen Stand.

## Vollständiger Austausch in Version 1

`RecallExchange.encode(_:as:)` und `decode(_:as:)` verwenden UTF-8. Beim Lesen ist eine führende UTF-8-Byteordnungsmarke zulässig. Die Formate `.json`, `.csv` und `.markdown` erhalten Decks einschließlich leerer Decks, Karten, Reihenfolge, IDs, Quellen und Bewertungen. Aus den Bewertungen wird der Lernstand mit `RecallSchedule` Version 1 neu berechnet. Bei Änderungen des Algorithmus muss dieses Verfahren für alte Archive erhalten bleiben.

Eine Datei beschreibt eine eigenständige Sammlung. Erst nach vollständiger Prüfung steht ein neuer Wert zur Verfügung. Unbekannte Versionen, fehlende Decks, doppelte IDs innerhalb einer Objektart, ungültige Tage und fehlerhafte Felder brechen den Import ab. Ein syntaktisch vollständiger, aber verkürzter Bestand lässt sich ohne externen Sollbestand nicht erkennen. Vor dem Ersetzen vorhandener Daten Inhalt und Umfang prüfen. Es gibt keine automatische Zusammenführung. Alle Formate sind unverschlüsselter Klartext.

### JSON

Die Wurzel enthält `version` als Zahl sowie die Listen `decks` und `cards`. Jede Karte hat eine Liste `reviews` in Bewertungsreihenfolge, anfangs `[]`. Zulässige Bewertungen sind `again`, `hard` und `easy`. Optionale Felder wie `source` und `page` bei fehlendem Wert weglassen. Zusätzliche oder doppelte Schlüssel und explizite Nullwerte sind unzulässig.

```json
{
  "version": 1,
  "decks": [{"id":"00000000-0000-4000-8000-000000000001","name":"Geografie"}],
  "cards": [{
    "id":"00000000-0000-4000-8000-000000000002",
    "deckID":"00000000-0000-4000-8000-000000000001",
    "front":"Hauptstadt von Österreich?",
    "back":"Wien",
    "source":{"kind":"book","id":"00000000-0000-4000-8000-000000000003","page":17},
    "reviews":[{
      "id":"00000000-0000-4000-8000-000000000004",
      "day":{"year":2028,"month":2,"day":28},
      "rating":"hard"
    }]
  }]
}
```

### CSV

Die erste Zeile ist fest vorgegeben. Jede weitere Zeile hat sieben Felder. Ein Deck muss vor seinen Karten stehen. Bei Decks sind nur Typ, ID und Name belegt. Bei Karten enthält die vierte Spalte die Vorderseite. Die Quelle bleibt leer oder enthält ein JSON-Objekt, der Verlauf enthält immer eine JSON-Liste.

```csv
tagwerk-recall-v1,id,deckID,nameOrFront,back,source,reviews
deck,00000000-0000-4000-8000-000000000001,,Geografie,,,
card,00000000-0000-4000-8000-000000000002,00000000-0000-4000-8000-000000000001,"Stadt, Land","Wien, Österreich",,[]
```

Komma trennt Felder, LF oder CRLF trennt Datensätze. Felder mit Komma, Zeilenumbruch oder Anführungszeichen in doppelte Anführungszeichen setzen und jedes enthaltene Anführungszeichen verdoppeln. Leerzeilen außerhalb von Feldern sind ungültig. Beim Öffnen in Tabellenprogrammen alle Spalten als Text importieren, da Karteninhalte wie Formeln aussehen können.

### Markdown

Die Überschriften, Reihenfolge und Leerzeilen entsprechen dem folgenden Beispiel. Jeder Feldwert ist ein um vier Leerzeichen eingerückter Codeblock. Weitere Zeilen einschließlich leerer Inhaltszeilen ebenfalls einrücken. Ein Deck muss vor seinen Karten stehen. Für eine fehlende Quelle steht ein einzelnes Minuszeichen. Quelle und Verlauf verwenden ansonsten dieselben JSON-Werte wie in CSV.

```markdown
# Tagwerk Recall v1

## Deck 00000000-0000-4000-8000-000000000001

### Name

    Geografie

## Card 00000000-0000-4000-8000-000000000002

### Deck

    00000000-0000-4000-8000-000000000001

### Front

    Hauptstadt von Österreich?

### Back

    Wien

### Source

    -

### Reviews

    []
```

Ein Zeilenwechsel im Feld ergibt LF. Für ein wörtliches & steht `&amp;`, für einen Wagenrücklauf `&#13;`. So bleiben auch ursprüngliche CRLF-Zeilenenden erhalten. Automatisches Entfernen von Leerzeichen am Zeilenende kann Inhalte verändern.

## Einfacher Text für RemNote und Anki

`RecallStudyText.exportSides(from:deckID:)` gibt ausschließlich die Seiten eines einzelnen Decks aus. `importSides(_:deckName:)` erstellt ein neues Deck mit neuen IDs und ungesehenen Karten. Der Deckname wird beim Import angegeben. Quellen, Bewertungen, IDs und Termine können in diesem Format nicht übertragen werden. Wiederholte Importe erzeugen neue Karten.

- **RemNote** (`.remNote`) verwendet pro Zeile `Hauptstadt von Österreich? >> Wien` mit je einem Leerzeichen um `>>`. Die Seiten dürfen weder `>>` noch `<<` enthalten.
- **Anki** (`.anki`) verwendet pro Zeile zwei Felder mit einem echten Tabulator dazwischen. Die erste Spalte der Vorderseite und die zweite der Rückseite zuordnen. Als reinen Text ohne HTML verarbeiten. Doppelte Anführungszeichen sind in diesem einfachen Profil ausgeschlossen.

```text
Hauptstadt von Österreich?	Wien
Hauptstadt von Frankreich?	Paris
```

Beide Profile verwenden UTF-8 und LF oder CRLF, ohne Kopfzeile, Kommentare, leere Zeilen, Tabulatoren innerhalb einer Seite, mehrzeilige Seiten oder Leerraum an den Seitenrändern. Die Vorderseite darf nicht mit # oder einer Byteordnungsmarke beginnen. Leere Decks, nicht darstellbare Karten oder fehlerhafte Zeilen führen zum Abbruch. Für komplexe Inhalte eines der vollständigen Formate wählen. Die Profile behandeln keine Paketdateien, Medien, Hierarchien oder speziellen Kartentypen. Die Verarbeitung in den jeweiligen Fremdprogrammen ist separat zu prüfen.
