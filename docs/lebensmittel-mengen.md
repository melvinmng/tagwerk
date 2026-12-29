# Mengen beim Hinzufügen von Lebensmitteln

`FoodValue.amountText` formatiert Stück, Gramm und Milliliter mit bis zu zwei Nachkommastellen. Der Zahlentext folgt der Region, die Einheit der App-Sprache. So übernimmt `MealItem.amount` beispielsweise „0,25 Stück“ oder „1.75 pc.“. Ganze Mengen wie „180 g“ und „200 ml“ bleiben ohne Dezimalstellen. Auch das Grammgewicht je Stück nutzt dieses Zahlenformat.

Nur der Text wird gerundet. Energie und Nährwerte basieren auf der eingegebenen Menge. Bereits gespeicherte Mengentexte bleiben unverändert.
