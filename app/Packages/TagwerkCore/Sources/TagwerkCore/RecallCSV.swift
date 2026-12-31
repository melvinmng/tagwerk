import Foundation

/// Strict CSV for user archives. Work on bytes so combining marks cannot hide delimiters.
enum RecallCSV {
    private static let header = ["tagwerk-recall-v1", "id", "deckID", "nameOrFront", "back", "source", "reviews"]

    static func write(_ rows: [RecallRow]) -> String {
        var result = header.joined(separator: ",") + "\r\n"
        for row in rows {
            let fields = [row.kind, row.id, row.deckID, row.nameOrFront, row.back, row.source, row.reviews]
            result += fields.map { field in
                "\"" + field.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
            }.joined(separator: ",") + "\r\n"
        }
        return result
    }

    static func read(_ text: String) throws -> [RecallRow] {
        enum State { case start, plain, quoted, closed }
        var state = State.start
        var rows: [[String]] = []
        var row: [String] = []
        var field: [UInt8] = []
        var pendingLF = false

        func finishField() {
            row.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            state = .start
        }

        func finishRow() {
            finishField()
            rows.append(row)
            row = []
        }

        for byte in text.utf8 {
            if pendingLF {
                guard byte == 10 else { throw RecallExchangeError.invalidRecord(rows.count) }
                pendingLF = false
                continue
            }
            if state == .quoted {
                if byte == 34 { state = .closed }
                else { field.append(byte) }
                continue
            }
            switch byte {
            case 34:
                guard state != .plain else { throw RecallExchangeError.invalidRecord(rows.count) }
                if state == .closed { field.append(byte) }
                state = .quoted
            case 44:
                finishField()
            case 10, 13:
                finishRow()
                pendingLF = byte == 13
            default:
                guard state != .closed else { throw RecallExchangeError.invalidRecord(rows.count) }
                field.append(byte)
                state = .plain
            }
        }
        guard !pendingLF, state != .quoted else { throw RecallExchangeError.invalidRecord(rows.count) }
        if state != .start || !row.isEmpty { finishRow() }
        guard rows.first == header else { throw RecallExchangeError.invalidHeader }
        return try rows.dropFirst().enumerated().map { index, fields in
            guard fields.count == header.count else { throw RecallExchangeError.invalidRecord(index + 1) }
            return RecallRow(kind: fields[0], id: fields[1], deckID: fields[2], nameOrFront: fields[3],
                             back: fields[4], source: fields[5], reviews: fields[6])
        }
    }
}
