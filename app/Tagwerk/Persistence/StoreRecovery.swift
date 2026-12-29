import Foundation

/// Preserves and resets a SwiftData store that could not be opened on launch.
enum StoreRecovery {
    /// Returns the primary store file and any SQLite sidecars (`-wal`, `-shm`) that exist on disk.
    static func existingStoreFiles(for storeURL: URL, fileManager: FileManager = .default) -> [URL] {
        let candidates = [
            storeURL,
            URL(fileURLWithPath: storeURL.path + "-wal"),
            URL(fileURLWithPath: storeURL.path + "-shm"),
        ]
        return candidates.filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// Copies the store and its sidecar files into a timestamped folder for sharing or inspection.
    static func prepareExportFolder(storeURL: URL, into baseDirectory: URL = FileManager.default.temporaryDirectory,
                                    now: Date = .now, fileManager: FileManager = .default) throws -> URL {
        let files = existingStoreFiles(for: storeURL, fileManager: fileManager)
        guard !files.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        let folder = baseDirectory.appendingPathComponent("Tagwerk-Recovery-\(stamp(now))", isDirectory: true)
        if fileManager.fileExists(atPath: folder.path) { try fileManager.removeItem(at: folder) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            try fileManager.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }
        return folder
    }

    /// Moves the broken store files into a preserved recovery folder before a fresh database is created.
    @discardableResult
    static func archiveAndReset(storeURL: URL, recoveryRoot: URL = defaultRecoveryRoot,
                                now: Date = .now, fileManager: FileManager = .default) throws -> URL? {
        let files = existingStoreFiles(for: storeURL, fileManager: fileManager)
        guard !files.isEmpty else { return nil }
        let archiveFolder = recoveryRoot.appendingPathComponent("store-\(stamp(now))", isDirectory: true)
        try fileManager.createDirectory(at: archiveFolder, withIntermediateDirectories: true)
        for file in files {
            let destination = archiveFolder.appendingPathComponent(file.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
            try fileManager.moveItem(at: file, to: destination)
        }
        return archiveFolder
    }

    static var defaultRecoveryRoot: URL {
        URL.applicationSupportDirectory.appending(path: "TagwerkRecovery", directoryHint: .isDirectory)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
