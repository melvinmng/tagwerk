import Foundation

enum CounterCloud {
    static let version = 6
    static let prefix = CounterRow.modelName + "/"

    static func decode(_ rows: CloudRows) throws -> [String: CounterRow] {
        var result: [String: CounterRow] = [:]
        let decoder = JSONDecoder()
        guard rows[CounterRow.modelName] == nil else { throw CloudFailure.invalidData }
        for (key, data) in rows where key.hasPrefix(prefix) {
            guard let value = try? decoder.decode(CounterRow.self, from: data),
                  prefix + value.id.uuidString == key else { throw CloudFailure.invalidData }
            result[key] = value
        }
        try CounterRow.validate(Array(result.values))
        return result
    }

    /// Keep a deletion or reset together with concurrent changes on the other device.
    static func conflicts(_ local: CloudRows, _ remote: CloudRows, _ baseline: CloudRows?) throws -> Set<String> {
        let left = try decode(local), right = try decode(remote)
        let keys = Set(left.keys).union(right.keys).filter { local[$0] != remote[$0] }
        let base = baseline ?? [:]
        func changed(_ rows: CloudRows) -> Set<String> {
            keys.filter { rows[$0].map(CloudSnapshot.digest) != base[$0] }
        }
        let here = changed(local), there = changed(remote)
        func boundaries(_ changes: Set<String>, _ side: [String: CounterRow], _ peer: [String: CounterRow]) -> Set<UUID> {
            Set(changes.compactMap { key in
                if let row = side[key], row.kind == .reset { return row.owner }
                if side[key] == nil, let row = peer[key], row.kind == .counter { return row.owner }
                return nil
            })
        }
        func owners(_ changes: Set<String>) -> Set<UUID> {
            Set(changes.compactMap { (left[$0] ?? right[$0])?.owner })
        }
        let affected = boundaries(here, left, right).intersection(owners(there))
            .union(boundaries(there, right, left).intersection(owners(here)))
        return keys.filter { key in
            guard let value = left[key] ?? right[key] else { return false }
            return affected.contains(value.owner)
        }
    }
}
