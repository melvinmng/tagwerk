import Darwin
import Foundation
import TagwerkCore

/// Read only the selected object. Descend using directory descriptors so a replaced
/// directory or a symbolic link cannot redirect a read outside the selected tree.
enum LearningTransferFiles {
    typealias Source = LearningTransfer.Source

    static func preview(_ url: URL, folder: Bool) throws -> Source {
        let entries = try read(url, folder: folder)
        if folder { return try Source(entries: entries) }
        guard let data = entries[url.lastPathComponent] else { throw LearningImport.Failure.invalidData }
        return try Source(data: data, filename: url.lastPathComponent)
    }

    static func digest(_ url: URL, folder: Bool) throws -> Data {
        Source.fingerprint(try read(url, folder: folder))
    }

    static func writeReport(_ data: Data, to folder: URL) throws {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let url = folder.appending(path: "Tagwerk-Import-\(UUID().uuidString).json")
        try data.write(to: url, options: .withoutOverwriting)
    }

    private static func read(_ url: URL, folder: Bool) throws -> [String: Data] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL else { throw LearningArchive.ReadError.unsafePath }
        let limits = LearningArchive.Limits()
        var remaining = folder ? limits.maximumExpandedBytes : limits.maximumInputBytes
        var visited = 0
        var entries: [String: Data] = [:]
        let flags = O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC

        func visit(_ current: URL, path: String, descriptor: Int32, root: Bool) throws {
            guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            let directory = (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
            guard !root || directory == folder else { throw LearningArchive.ReadError.unsafePath }
            if directory {
                let children = try FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: nil,
                                                                           options: .skipsHiddenFiles)
                visited += children.count
                guard visited <= limits.maximumEntries else { throw LearningArchive.ReadError.limitExceeded }
                for child in children {
                    let name = child.lastPathComponent
                    let relative = path.isEmpty ? name : path + "/" + name
                    guard !name.utf8.contains(47), LearningImport.validPath(relative) else {
                        throw LearningArchive.ReadError.unsafePath
                    }
                    try visit(child, path: relative, descriptor: openat(descriptor, name, flags), root: false)
                }
                return
            }
            guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { throw LearningArchive.ReadError.unsafePath }
            guard info.st_size >= 0, info.st_size <= remaining else { throw LearningArchive.ReadError.limitExceeded }
            var data = Data()
            while let chunk = try handle.read(upToCount: min(remaining + 1, 1024 * 1024)), !chunk.isEmpty {
                guard chunk.count <= remaining else { throw LearningArchive.ReadError.limitExceeded }
                remaining -= chunk.count
                data.append(chunk)
            }
            guard data.count == info.st_size else { throw RecallStore.Failure.changed }
            guard entries.updateValue(data, forKey: path) == nil else { throw LearningArchive.ReadError.duplicatePath }
        }
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, flags) } ?? -1
        }
        try visit(url, path: folder ? "" : url.lastPathComponent, descriptor: descriptor, root: true)
        return entries
    }
}
