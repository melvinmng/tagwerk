import Foundation
import TagwerkCore

/// Read only the scalar fields used by Anki's package and notetype messages.
/// https://github.com/ankitects/anki/tree/main/proto/anki
struct AnkiProtobuf {
    private static let invalid = LearningImport.Failure.invalidData

    enum Value {
        case number(UInt64)
        case bytes(Data)
        case fixed
    }

    private var fields: [Int: Value] = [:]

    /// The fields we consume are singular. Never silently choose between conflicting values.
    init(_ data: Data, retaining numbers: Set<Int>) throws {
        try Self.visit(data) { number, value in
            if numbers.contains(number), fields.updateValue(value, forKey: number) != nil {
                throw Self.invalid
            }
        }
    }

    func integer(_ number: Int) throws -> Int? {
        guard let field = fields[number] else { return nil }
        guard case let .number(value) = field, value <= UInt32.max else { throw Self.invalid }
        return Int(value)
    }

    func bytes(_ number: Int) throws -> Data? {
        guard let field = fields[number] else { return nil }
        guard case let .bytes(value) = field else { throw Self.invalid }
        return value
    }

    func string(_ number: Int) throws -> String? {
        guard let data = try bytes(number) else { return nil }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw Self.invalid }
        return text
    }

    /// Keep repeated entries in wire order. Skip unrelated config fields without recursion.
    static func visit(_ data: Data, body: (Int, Value) throws -> Void) throws {
        var input = data
        var remaining = 65_536
        while !input.isEmpty {
            guard remaining > 0 else { throw LearningArchive.ReadError.limitExceeded }
            remaining -= 1
            let key = try varint(&input)
            guard key >= 8, key <= UInt32.max else { throw invalid }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                try body(number, .number(varint(&input)))
            case 2:
                let length = try varint(&input)
                guard length <= UInt64(input.count) else { throw invalid }
                try body(number, .bytes(input.prefix(Int(length))))
                input = input.dropFirst(Int(length))
            case 1, 5:
                let length = key & 7 == 1 ? 8 : 4
                guard input.count >= length else { throw invalid }
                try body(number, .fixed)
                input = input.dropFirst(length)
            default:
                throw invalid
            }
        }
    }

    private static func varint(_ input: inout Data) throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard let byte = input.first, shift < 63 || byte <= 1 else { throw invalid }
            input = input.dropFirst()
            value |= UInt64(byte & 0x7f) << shift
            if byte < 128 { return value }
        }
        throw invalid
    }
}
