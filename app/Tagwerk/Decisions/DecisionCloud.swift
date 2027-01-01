import Foundation

enum DecisionCloud {
    static let preference = "settings/decisionsModuleEnabled"
    static let prefix = DecisionBackup.modelName + "/"

    static func rows(for records: [DecisionBackup]) throws -> CloudRows {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var rows: CloudRows = [:]
        for record in records {
            let key = prefix + record.card.id.uuidString
            guard rows[key] == nil else { throw CloudFailure.invalidData }
            rows[key] = try encoder.encode(record)
        }
        return rows
    }

    /// Reject mismatched identities, unsupported payloads and non-portable fields before merging or publishing.
    static func records(in rows: CloudRows) throws -> [DecisionBackup] {
        guard rows[DecisionBackup.modelName] == nil, rows["settings/decisionLockEnabled"] == nil,
              rows["protection/decisions"] == nil else { throw CloudFailure.invalidData }
        if let value = rows[preference], (try? JSONDecoder().decode(Bool.self, from: value)) == nil {
            throw CloudFailure.invalidData
        }
        let incoming = rows.filter { $0.key.hasPrefix(prefix) }
        do {
            let records = try incoming.map { key, data in
                let record = try JSONDecoder().decode(DecisionBackup.self, from: data)
                let card = try record.validated()
                guard key == prefix + card.id.uuidString else { throw CloudFailure.invalidData }
                return record
            }
            guard try Self.rows(for: records) == incoming else { throw CloudFailure.invalidData }
            return records
        } catch DecisionBackup.Failure.newerVersion {
            throw CloudFailure.newerVersion
        } catch { throw CloudFailure.invalidData }
    }

    /// An older client had no opinion on the new switch. An absent group cannot delete known cards.
    static func migrate(remote: CloudRows, local: CloudRows, baseline: inout CloudRows?, defaults: CloudRows) throws -> CloudRows {
        var result = remote
        let records = try records(in: remote)
        if remote[preference] == nil {
            guard records.isEmpty, baseline?.keys.contains(where: { $0.hasPrefix(prefix) }) != true else {
                throw CloudFailure.invalidData
            }
            result[preference] = local[preference]
        }
        if baseline?[preference] == nil {
            baseline?[preference] = defaults[preference].map(CloudSnapshot.digest)
        }
        return result
    }
}
