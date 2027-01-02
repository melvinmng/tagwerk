import Foundation
import SwiftData
import TagwerkCore

/// Keep the original local bytes for rollback. Only the typed template crosses a device boundary.
struct PlaybookBackup: BackupEntity {
    static let modelName = "PlaybookRecord"
    let id: UUID
    private let payload: Data

    private struct Archive: Codable {
        let version: Int
        let template: Fields
    }

    /// The local template uses a Set. Its order must never affect a cloud fingerprint.
    private struct Fields: Codable {
        let id: UUID
        let title: String
        let steps: [PlaybookStep]
        var holidays: [PlanDay]

        mutating func validate() throws {
            let days = Set(holidays)
            let template = PlaybookTemplate(id: id, title: title, steps: steps, holidays: days)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            guard template.isValid, days.count == holidays.count,
                  days.allSatisfy({ day in
                      (1...9999).contains(day.year) && (1...12).contains(day.month) && (1...31).contains(day.day)
                          && PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day
                  }) else { throw PlaybookTemplate.Failure.invalidTemplate }
            holidays.sort()
        }
    }

    init(_ record: PlaybookRecord) {
        id = record.id
        payload = record.payload
    }

    init(from decoder: Decoder) throws {
        let archive = try Archive(from: decoder)
        guard archive.version == 1 else { throw PlaybookTemplate.Failure.invalidTemplate }
        var fields = archive.template
        try fields.validate()
        try self.init(validated: fields)
    }

    private init(validated fields: Fields) throws {
        id = fields.id
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        payload = try encoder.encode(fields)
    }

    /// Match the decoded archive without changing the original bytes kept for recovery.
    func canonicalized() throws -> Self {
        try Self(validated: fields())
    }

    func encode(to encoder: Encoder) throws {
        try Archive(version: 1, template: fields()).encode(to: encoder)
    }

    private func fields() throws -> Fields {
        var fields = try JSONDecoder().decode(Fields.self, from: payload)
        guard fields.id == id else { throw PlaybookTemplate.Failure.invalidTemplate }
        try fields.validate()
        return fields
    }

    func makeRecord() -> PlaybookRecord {
        PlaybookRecord(id: id, payload: payload)
    }

    static func validate(_ values: [Self]) throws {
        var seen = Set<UUID>()
        for value in values {
            guard seen.insert(value.id).inserted else { throw PlaybookTemplate.Failure.invalidTemplate }
            _ = try value.fields()
        }
    }

    @MainActor
    static func collect(in context: ModelContext) throws -> [Self] {
        let records = try context.fetch(FetchDescriptor<PlaybookRecord>())
        let values = records.map(Self.init)
        try validate(values)
        return values
    }

    /// Stage changes in the caller's transaction. Keep existing identities when a template changes.
    @MainActor
    static func replace(_ values: [Self], in context: ModelContext,
                        updateExisting: (UUID) -> Bool = { _ in true }) throws {
        try validate(values)
        var incoming = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0) })
        for record in try context.fetch(FetchDescriptor<PlaybookRecord>()) {
            guard let value = incoming.removeValue(forKey: record.id) else {
                context.delete(record)
                continue
            }
            if updateExisting(record.id), record.payload != value.payload { record.payload = value.payload }
        }
        for value in incoming.values { context.insert(value.makeRecord()) }
    }
}
