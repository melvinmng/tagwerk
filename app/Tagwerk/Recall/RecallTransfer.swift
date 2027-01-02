import Foundation
import TagwerkCore

enum RecallFileFormat: String, CaseIterable {
    case json, markdown, csv, anki, remNote

    var archive: RecallExchange.Format? {
        switch self {
        case .json: .json
        case .markdown: .markdown
        case .csv: .csv
        case .anki, .remNote: nil
        }
    }

    var fileExtension: String {
        switch self {
        case .json, .csv: rawValue
        case .markdown: "md"
        case .anki, .remNote: "txt"
        }
    }

    var textProfile: RecallStudyText { self == .anki ? .anki : .remNote }

    func decode(_ data: Data, name: String) throws -> RecallLibrary {
        if let archive { return try RecallExchange.decode(data, as: archive) }
        return try textProfile.importSides(data, deckName: name)
    }
}

/// Keep only a summary and fingerprint across the confirmation and the system folder picker.
struct RecallPreview {
    let format: RecallFileFormat
    let digest: Data
    let decks: [String]
    let count: Int
    let reviews: Int
    let linked: Bool
    let sample: String?

    init(data: Data, library: RecallLibrary, format: RecallFileFormat, importing: Bool) {
        self.format = format
        digest = CloudSnapshot.digest(data)
        decks = library.decks.map(\.name)
        count = library.cards.count
        reviews = library.cards.reduce(0) { $0 + $1.reviews.count }
        linked = library.cards.contains { $0.source != nil }
        sample = importing ? library.cards.first(where: { $0.source == nil }).map {
            String($0.front.prefix(120)) + " → " + String($0.back.prefix(120))
        } : nil
    }

    func verify(_ data: Data) throws {
        guard CloudSnapshot.digest(data) == digest else { throw RecallStore.Failure.changed }
    }
}

extension RecallStore {
    func previewImport(_ data: Data, format: RecallFileFormat, name: String) throws -> RecallPreview {
        let incoming = try format.decode(data, name: name)
        try validateAppend(incoming)
        return RecallPreview(data: data, library: incoming, format: format, importing: true)
    }

    func confirmImport(_ data: Data, preview: RecallPreview) throws {
        try preview.verify(data)
        if let archive = preview.format.archive {
            try importArchive(data, as: archive)
        } else {
            guard let name = preview.decks.first else { throw RecallExchangeError.emptyDeck }
            try importSides(data, as: preview.format.textProfile, deckName: name)
        }
    }

    func transferData(format: RecallFileFormat, deckID: UUID?) throws -> Data {
        if let archive = format.archive { return try exportArchive(as: archive) }
        guard let deckID else { throw RecallExchangeError.emptyDeck }
        return try exportSides(deckID: deckID, as: format.textProfile)
    }
}

func recallMessage(_ error: Error) -> String {
    switch error {
    case LearningArchive.ReadError.limitExceeded:
        String(localized: "Zu viele Kartendaten. Teile den Text auf. Der bisherige Lernstand bleibt erhalten.")
    case RecallStore.Failure.sourceUnavailable:
        String(localized: "Quelle gesperrt, nicht verfügbar oder nicht für den Export freigegeben. Prüfe Module und Zugriffsrechte.")
    case RecallStore.Failure.changed:
        String(localized: "Der Stand hat sich geändert oder Karten sind verborgen. Öffne die Ansicht oder Vorschau erneut.")
    case RecallLibraryError.emptyName:
        String(localized: "Gib einen Stapelnamen ein.")
    case RecallLibraryError.emptySide:
        String(localized: "Fülle Vorder- und Rückseite aus.")
    case RecallLibraryError.duplicateCard, RecallLibraryError.duplicateDeck, RecallLibraryError.duplicateReview:
        String(localized: "Eine Kennung ist doppelt oder bereits vorhanden. Nichts wurde überschrieben.")
    case RecallLibraryError.invalidPage:
        String(localized: "Die Seitenzahl der Quelle ist ungültig.")
    case RecallLibraryError.missingDeck, RecallLibraryError.missingCard:
        String(localized: "Stapel oder Karte fehlt. Prüfe die Datei oder öffne die Ansicht erneut.")
    case RecallLibraryError.outOfOrderReview, is RecallSchedule.ScheduleError:
        String(localized: "Datum oder Reihenfolge der Bewertungen ungültig.")
    case RecallExchangeError.invalidRecord(let number):
        String(localized: "Ungültiger Datensatz: \(number). Prüfe Felder und Trennzeichen.")
    case RecallExchangeError.invalidUTF8:
        String(localized: "Speichere die Datei als UTF-8.")
    case RecallExchangeError.emptyDeck:
        String(localized: "Für den Textaustausch ist mindestens eine Karte erforderlich.")
    case RecallExchangeError.unrepresentableCard:
        String(localized: "Dieses Textformat kann die Seiten nicht verlustfrei speichern. Verwende ein Archiv.")
    case RecallExchangeError.unsupportedVersion:
        String(localized: "Diese Archivversion wird nicht unterstützt.")
    case RecallExchangeError.invalidIdentifier, RecallExchangeError.invalidHeader,
         RecallExchangeError.invalidJSON, is DecodingError:
        String(localized: "Ungültiges Lernkartenarchiv. Prüfe Format, Kopfzeile und Kennungen.")
    case is CocoaError:
        String(localized: "Lesen oder Speichern fehlgeschlagen. Prüfe Zugriff und Speicherplatz.")
    default:
        String(localized: "Vorgang fehlgeschlagen. Prüfe die Daten und versuche es erneut.")
    }
}
