import Foundation
import TagwerkCore

/// File operations inside the folder already opened by BackupService.
struct AutomaticBackupStore {
    let folder: URL

    func summary() throws -> (count: Int, bytes: Int) {
        let files = try backups()
        return (files.count, files.values.reduce(0, +))
    }

    func write(_ data: Data, named name: String) throws {
        guard BackupRules.isOwnFile(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let destination = folder.appendingPathComponent(name, isDirectory: false)
        // A missing target or a regular backup from the same minute is safe to write.
        _ = try regularFileSize(at: destination)
        try data.write(to: destination, options: .atomic)

        guard let files = try? backups(), files[name] != nil else { return }
        for old in BackupRules.filesToDelete(names: Array(files.keys), justWritten: name) {
            let url = folder.appendingPathComponent(old, isDirectory: false)
            guard (try? regularFileSize(at: url)) != nil else { continue }
            // Never recurse into a directory, even if the entry changed since the last check.
            url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return }
                _ = unlink(path)
            }
        }
    }

    private func backups() throws -> [String: Int] {
        var files: [String: Int] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where BackupRules.isOwnFile(name) {
            let url = folder.appendingPathComponent(name, isDirectory: false)
            files[name] = try? regularFileSize(at: url)
        }
        return files
    }

    /// Return nil only for a missing entry. Inspect links themselves, including dangling links.
    private func regularFileSize(at url: URL) throws -> Int? {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw CocoaError(.fileReadInvalidFileName) }
            var info = stat()
            guard lstat(path, &info) == 0 else {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadUnknown)
            }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else {
                throw CocoaError(.fileWriteFileExists)
            }
            return Int(info.st_size)
        }
    }
}
