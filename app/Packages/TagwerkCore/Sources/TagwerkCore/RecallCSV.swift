import Foundation

/// Strict CSV for user archives. Work on bytes so combining marks cannot hide delimiters.
enum RecallCSV {
    private static let header = ["tagwerk-recall-v1", "id", "deckID", "nameOrFront", "back", "source", "reviews"]

    private static let extendedHeader = ["tagwerk-recall-v2"] + Array(header.dropFirst()) + ["metadata"]

    static func write(_ rows: [RecallRow], extended: Bool = false) -> String {
        let header = extended ? extendedHeader : Self.header
        var result = header.joined(separator: ",") + "\r\n"
        for row in rows {
            var fields = [row.kind, row.id, row.deckID, row.nameOrFront, row.back, row.source, row.reviews]
            if extended { fields.append(row.metadata) }
            result += fields.map { field in
                "\"" + field.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
            }.joined(separator: ",") + "\r\n"
        }
        return result
    }

    static func read(_ data: Data, consume: (RecallRow, Int) throws -> Void) throws {
        enum State { case start, plain, quoted, closed }
        var state = State.start
        var record = 0
        var header = Self.header
        var malformed: RecallExchangeError { record == 0 ? .invalidHeader : .invalidRecord(record) }
        var row: [String] = []
        var field: [UInt8] = []

        func append(_ byte: UInt8) throws {
            if record == 0, field.count == header[row.count].utf8.count {
                throw RecallExchangeError.invalidHeader
            }
            field.append(byte)
        }

        func finishField() throws {
            guard let value = String(validating: field, as: UTF8.self) else {
                throw RecallExchangeError.invalidUTF8
            }
            if record == 0, row.isEmpty, value == extendedHeader[0] { header = extendedHeader }
            if record == 0, value != header[row.count] { throw RecallExchangeError.invalidHeader }
            row.append(value)
            field.removeAll(keepingCapacity: true)
            state = .start
        }

        func finishRow() throws {
            try finishField()
            guard row.count == header.count else {
                throw malformed
            }
            if record > 0 {
                let value = RecallRow(kind: row[0], id: row[1], deckID: row[2], nameOrFront: row[3],
                                      back: row[4], source: row[5], reviews: row[6],
                                      metadata: row.count == 8 ? row[7] : "", extended: row.count == 8)
                try consume(value, record)
            }
            record += 1
            row.removeAll(keepingCapacity: true)
        }

        // Decode one field at a time so even UTF-8 validation stops at the first invalid record.
        var bytes = data.dropFirst(data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0).makeIterator()
        while let byte = bytes.next() {
            if state == .quoted {
                if byte == 34 { state = .closed }
                else { try append(byte) }
                continue
            }
            switch byte {
            case 34:
                guard state != .plain else { throw malformed }
                if state == .closed { try append(byte) }
                state = .quoted
            case 44:
                guard row.count < header.count - 1 else {
                    throw malformed
                }
                try finishField()
            case 10, 13:
                if byte == 13, bytes.next() != 10 { throw malformed }
                try finishRow()
            default:
                guard state != .closed else { throw malformed }
                try append(byte)
                state = .plain
            }
        }
        guard state != .quoted else { throw malformed }
        if state != .start || !row.isEmpty { try finishRow() }
        guard record > 0 else { throw RecallExchangeError.invalidHeader }
    }
}
