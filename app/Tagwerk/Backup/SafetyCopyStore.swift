import Foundation
import TagwerkCore

/// One safety copy, the state of the data before a restore replaced it.
struct SafetyCopy: Identifiable, Equatable {
    /// The file name identifies one copy across both storage locations.
    let id: String
    /// A retry must never target a different backup folder with a matching file name.
    let directory: URL
    let createdAt: Date
    let bytes: Int
    /// Days until the copy is deleted (30 for a new one).
    let daysLeft: Int
    /// Whether the copy lies in the hidden folder of the backup folder, otherwise in the app documents of this iPhone.
    let isInBackupFolder: Bool

    /// Number only ambiguous minutes, starting with the oldest visible copy.
    static func numbersByID(newestFirst copies: [SafetyCopy]) -> [String: Int] {
        var numbers: [String: Int] = [:]
        for group in Dictionary(grouping: copies, by: \.createdAt).values where group.count > 1 {
            for (index, copy) in group.reversed().enumerated() { numbers[copy.id] = index + 1 }
        }
        return numbers
    }

    var isEncrypted: Bool { id.hasSuffix("." + BackupRules.encryptedFileExtension) }
}

/// Where the safety copies live and how many stay (DS7c). Copies go into the hidden folder ".Sicherheitskopien" of the backup folder
/// the user chose (the Files app and Finder hide folders that start with a dot), so no iCloud container and no entitlement is
/// needed. Without a reachable backup folder they stay in `localDirectory`, as before, and nothing is deleted. With one, the newest
/// three stay and none longer than 30 days. The caller holds the security scope of the backup folder while the store works.
@MainActor
final class SafetyCopyStore {
    static let hiddenFolderName = ".Sicherheitskopien"

    private let localDirectory: URL
    private let hiddenDirectory: URL?
    private let now: () -> Date
    private let calendar: Calendar
    private let fileManager = FileManager.default

    /// `hiddenDirectory` is `<backup folder>/.Sicherheitskopien`, resolved from the backup folder bookmark; `nil` without a reachable
    /// backup folder, then copies keep today's behaviour in `localDirectory`.
    init(localDirectory: URL, hiddenDirectory: URL?, now: @escaping () -> Date, calendar: Calendar) {
        self.localDirectory = localDirectory
        self.hiddenDirectory = hiddenDirectory
        self.now = now
        self.calendar = calendar
    }

    var storesInBackupFolder: Bool { hiddenDirectory != nil }

    /// Writes a copy and prunes. The hidden folder comes first; when it cannot be written (folder gone, offline), the copy goes to
    /// `localDirectory` instead: a restore never goes ahead without a safety copy somewhere.
    @discardableResult
    func write(_ data: Data) throws -> SafetyCopy {
        let date = now()
        let encrypted = BackupCrypto.isEncrypted(data)
        let bareName = BackupRules.safetyCopyName(for: date, calendar: calendar, encrypted: encrypted)
        let stem = bareName.prefix { $0 != "." }
        let sameMinute = places.flatMap { names(in: $0.directory) }.filter { $0.hasPrefix(stem) }
        // A disconnected folder may already contain the bare name. Always qualify local writes, even in an empty directory.
        let qualifiedName = nextName(for: date, encrypted: encrypted, existing: sameMinute)
        let preferredName = sameMinute.isEmpty ? bareName : qualifiedName
        let name: String
        let directory: URL
        let inBackupFolder: Bool
        if let hiddenDirectory, (try? writeFile(data, named: preferredName, into: hiddenDirectory, protected: false)) != nil {
            directory = hiddenDirectory
            name = preferredName
            inBackupFolder = true
        } else {
            try writeFile(data, named: qualifiedName, into: localDirectory, protected: true)
            directory = localDirectory
            name = qualifiedName
            inBackupFolder = false
        }
        prune()
        return entry(named: name, in: directory, isInBackupFolder: inBackupFolder)
            ?? SafetyCopy(id: name, directory: directory, createdAt: now(), bytes: data.count,
                          daysLeft: BackupRules.safetyCopyRetentionDays, isInBackupFolder: inBackupFolder)
    }

    /// All copies of both places, newest first; a name that is in both places is listed once, the hidden one.
    func list() -> [SafetyCopy] {
        var result: [String: SafetyCopy] = [:]
        for (directory, inBackupFolder) in places.reversed() {
            for name in names(in: directory) {
                if let copy = entry(named: name, in: directory, isInBackupFolder: inBackupFolder) { result[name] = copy }
            }
        }
        return result.values.sorted { $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt }
    }

    func data(of copy: SafetyCopy) throws -> Data {
        // The folder may have reconnected and adopted a local copy since the list was displayed.
        let local = localDirectory.appendingPathComponent(copy.id)
        if !copy.isInBackupFolder, fileManager.fileExists(atPath: local.path) { return try Data(contentsOf: local) }
        guard let hiddenDirectory else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: hiddenDirectory.appendingPathComponent(copy.id))
    }

    func delete(_ copy: SafetyCopy) throws {
        guard let directory = copy.isInBackupFolder ? hiddenDirectory : localDirectory,
              directory.standardizedFileURL == copy.directory.standardizedFileURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        let file = directory.appendingPathComponent(copy.id)
        do {
            // Never recursively remove a folder that has replaced the file.
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileWriteUnknown)
            }
            try fileManager.removeItem(at: file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            // A missing parent also yields "no such file". Only a readable listing can confirm deletion.
            let names = try fileManager.contentsOfDirectory(atPath: directory.path)
            if names.contains(copy.id) { throw error }
        }
    }

    /// Removes what the rules name, from both places. Without a backup folder nothing is ever deleted: the copies stay where they
    /// are, as they did before, until the user deletes them in the list.
    func prune() {
        guard hiddenDirectory != nil else { return }
        let all = Set(places.flatMap { names(in: $0.directory) })
        for name in BackupRules.safetyCopiesToDelete(names: Array(all), now: now(), calendar: calendar) {
            for (directory, _) in places { try? fileManager.removeItem(at: directory.appendingPathComponent(name)) }
        }
    }

    /// Moves copies from the old visible folder "Dokumente/Sicherungen" once and removes the folder when it is empty.
    /// Targets the hidden folder of the backup folder when available, otherwise `localDirectory` (Application Support).
    /// A copy that already exists in the target folder is not overwritten.
    func adoptLegacyCopies(from directory: URL) {
        let targetDirectory = hiddenDirectory ?? localDirectory
        guard directory.standardizedFileURL != targetDirectory.standardizedFileURL else { return }
        let protected = hiddenDirectory == nil
        for name in names(in: directory) {
            let source = directory.appendingPathComponent(name)
            let target = targetDirectory.appendingPathComponent(name)
            if fileManager.fileExists(atPath: target.path) {
                try? fileManager.removeItem(at: source)
                continue
            }
            guard let data = try? Data(contentsOf: source),
                  (try? writeFile(data, named: name, into: targetDirectory, protected: protected)) != nil else { continue }
            try? fileManager.removeItem(at: source)
        }
        if let rest = try? fileManager.contentsOfDirectory(atPath: directory.path), rest.isEmpty {
            try? fileManager.removeItem(at: directory)
        }
        prune()
    }

    // MARK: Files

    private var places: [(directory: URL, isInBackupFolder: Bool)] {
        (hiddenDirectory.map { [($0, true)] } ?? []) + [(localDirectory, false)]
    }

    private func names(in directory: URL) -> [String] {
        ((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []).filter(BackupRules.isSafetyCopy)
    }

    private func entry(named name: String, in directory: URL, isInBackupFolder: Bool) -> SafetyCopy? {
        guard let createdAt = BackupRules.safetyCopyDate(name, calendar: calendar) else { return nil }
        let size = (try? directory.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return SafetyCopy(id: name, directory: directory, createdAt: createdAt, bytes: size,
                          daysLeft: BackupRules.safetyCopyDaysLeft(createdAt: createdAt, now: now()), isInBackupFolder: isInBackupFolder)
    }

    private func nextName(for date: Date, encrypted: Bool, existing: [String]) -> String {
        // Physical write time orders copies across offline periods even when the restore clock is fixed.
        let timestamp = UInt64(Date.now.timeIntervalSince1970 * 1_000_000)
        let latest = existing.compactMap(BackupRules.safetyCopyWriteID).max() ?? 0
        let writeID = latest >= timestamp && latest < UInt64.max ? latest + 1 : timestamp
        return BackupRules.safetyCopyName(for: date, calendar: calendar, encrypted: encrypted, writeID: writeID)
    }

    private func writeFile(_ data: Data, named name: String, into directory: URL, protected: Bool) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("." + UUID().uuidString)
        defer { try? fileManager.removeItem(at: temporary) }
        try data.write(to: temporary, options: protected ? [.withoutOverwriting, .completeFileProtection] : [.withoutOverwriting])
        try fileManager.moveItem(at: temporary, to: directory.appendingPathComponent(name))
    }
}
