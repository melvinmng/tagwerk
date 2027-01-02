import Foundation

/// One conflict per profile. No row ever carries the device index or the active session.
enum FocusProfileCloud {
    static let modelName = "FocusProfile"
    // Version 3 is reserved for other private tables.
    static let snapshotVersion = 4
    static let catalogVersion = 1
    private static let prefix = modelName + "/"

    static func isProfile(_ key: String) -> Bool { key.hasPrefix(prefix) }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    static func rows(for catalog: FocusProfileCatalog) throws -> CloudRows {
        try catalog.validateImport()
        let encoder = encoder()
        var rows: CloudRows = [:]
        for profile in catalog.profiles {
            rows[prefix + profile.id.uuidString] = try encoder.encode(profile)
        }
        return rows
    }

    /// Check the exact portable representation before a merge can republish unknown fields.
    /// Preserve local display order and append newly discovered identities in a stable order.
    static func catalog(in rows: CloudRows, keepingOrderOf current: FocusProfileCatalog = .init()) throws -> FocusProfileCatalog {
        guard !rows.keys.contains(where: {
            ($0.hasPrefix(modelName) && !isProfile($0)) || $0.hasPrefix("FocusShield") || $0.hasPrefix("FamilyControls")
        }) else { throw CloudFailure.invalidData }
        let encoder = encoder()
        let decoder = JSONDecoder()
        var profiles: [UUID: FocusProfile] = [:]
        do {
            for (key, data) in rows where isProfile(key) {
                let profile = try decoder.decode(FocusProfile.self, from: data)
                guard key == prefix + profile.id.uuidString, try encoder.encode(profile) == data else {
                    throw CloudFailure.invalidData
                }
                profiles[profile.id] = profile
            }
            var ordered = current.profiles.compactMap { profiles.removeValue(forKey: $0.id) }
            ordered += profiles.values.sorted { $0.id.uuidString < $1.id.uuidString }
            let catalog = FocusProfileCatalog(profiles: ordered)
            try catalog.validateImport()
            return catalog
        } catch { throw CloudFailure.invalidData }
    }

    static func validateVersion(of snapshot: CloudSnapshot) throws {
        if let version = snapshot.focusProfilesVersion {
            guard version == catalogVersion else { throw CloudFailure.newerVersion }
            guard snapshot.version == snapshotVersion || snapshot.version == CloudSnapshot.combinedVersion || snapshot.version == CounterCloud.version
                    || snapshot.version == CloudSnapshot.learningSnapshotVersion else { throw CloudFailure.invalidData }
        } else if snapshot.version == snapshotVersion || snapshot.rows.keys.contains(where: isProfile) {
            throw CloudFailure.invalidData
        }
    }

    /// Older snapshots have no concept of a profile deletion, even after a newer local checkpoint.
    static func baseline(_ hashes: CloudRows?, for snapshot: CloudSnapshot) -> CloudRows? {
        snapshot.focusProfilesVersion == nil ? hashes?.filter { !isProfile($0.key) } : hashes
    }
}
