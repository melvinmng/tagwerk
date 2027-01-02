import Darwin
import Foundation
import TagwerkCore

/// Read only the selected object. Descend using directory descriptors so a replaced
/// directory or a symbolic link cannot redirect a read outside the selected tree.
enum LearningTransferFiles {
    typealias Source = LearningTransfer.Source

    static func single(_ url: URL) throws -> Data {
        guard let data = try read(url, folder: false)[url.lastPathComponent] else { throw LearningImport.Failure.invalidData }
        return data
    }

    enum Selection: Sendable {
        case external(Source)
        case standalone(LearningPackage, digest: Data)
    }

    static func selection(_ url: URL, folder: Bool) throws -> Selection {
        if folder { return .external(try preview(url, folder: true)) }
        let bytes = try single(url)
        if LearningPackage.recognizes(bytes) {
            return .standalone(try LearningPackage.decode(bytes), digest: Source.fingerprint([url.lastPathComponent: bytes]))
        }
        return .external(try Source(data: bytes, filename: url.lastPathComponent))
    }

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

        let root = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, flags) } ?? -1
        }
        guard root >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(root) }

        // Reopen from the selected root, without retaining one descriptor per directory depth.
        var work = 32 * 1024 * 1024
        func openEntry(_ path: String) throws -> Int32 {
            var descriptor = dup(root)
            guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
            for part in path.utf8.split(separator: 47) {
                let next = openat(descriptor, String(decoding: part, as: UTF8.self), flags)
                close(descriptor)
                guard next >= 0 else { throw CocoaError(.fileReadNoPermission) }
                descriptor = next
            }
            return descriptor
        }

        var pending = [""]
        while let path = pending.popLast() {
            try Task.checkCancellation()
            let descriptor = try openEntry(path)
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
            let directory = (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
            guard !path.isEmpty || directory == folder else { throw LearningArchive.ReadError.unsafePath }
            if directory {
                let copy = dup(descriptor)
                guard copy >= 0 else { throw CocoaError(.fileReadUnknown) }
                guard let stream = fdopendir(copy) else {
                    close(copy)
                    throw CocoaError(.fileReadUnknown)
                }
                defer { closedir(stream) }
                while true {
                    errno = 0
                    guard let entry = readdir(stream) else {
                        guard errno == 0 else { throw CocoaError(.fileReadUnknown) }
                        break
                    }
                    visited += 1
                    let name = withUnsafeBytes(of: &entry.pointee.d_name) { buffer in
                        String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8)
                    }
                    guard let name else { throw LearningArchive.ReadError.unsafePath }
                    if name == "." || name == ".." { visited -= 1; continue }
                    guard visited <= limits.maximumEntries else { throw LearningArchive.ReadError.limitExceeded }
                    if name.hasPrefix(".") { continue }
                    let relative = path.isEmpty ? name : path + "/" + name
                    work -= relative.utf8.count
                    guard work >= 0 else { throw LearningArchive.ReadError.limitExceeded }
                    guard !name.utf8.contains(47), LearningImport.validPath(relative) else {
                        throw LearningArchive.ReadError.unsafePath
                    }
                    pending.append(relative)
                }
                continue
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
            guard entries.updateValue(data, forKey: folder ? path : url.lastPathComponent) == nil else { throw LearningArchive.ReadError.duplicatePath }
        }
        return entries
    }
}
