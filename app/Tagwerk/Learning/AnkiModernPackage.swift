import CryptoKit
import Foundation
import libzstd
import TagwerkCore

/// Version 3 stores one Zstandard frame per entry, including a protobuf MediaEntries list.
/// https://github.com/ankitects/anki/blob/main/rslib/src/import_export/package/colpkg/export.rs
/// https://github.com/ankitects/anki/blob/main/proto/anki/import_export.proto
struct AnkiModernPackage {
    private typealias Failure = LearningImport.Failure
    private typealias ArchiveError = LearningArchive.ReadError

    let database: Data
    let media: [String: Data]

    init(files: inout [String: Data]) throws {
        let limits = LearningArchive.Limits()
        // The ZIP contents stay alive throughout preview. Charge both layers to one budget.
        var remaining = limits.maximumExpandedBytes - files.values.reduce(0) { $0 + $1.count }
        guard files.removeValue(forKey: "meta") == Data([8, 3]),
              let collection = files.removeValue(forKey: "collection.anki21b") else {
            throw Failure.unsupportedVersion
        }
        guard files["collection.anki21"] == nil else { throw Failure.ambiguousPackage }
        for suffix in ["-wal", "-shm", "-journal"] {
            guard files["collection.anki21b" + suffix] == nil else { throw Failure.invalidDatabase }
        }
        files.removeValue(forKey: "collection.anki2")
        database = try Self.expand(collection, limit: min(remaining, AnkiReader.maximumDatabaseBytes))
        remaining -= database.count

        guard let manifest = files.removeValue(forKey: "media") else {
            media = [:]
            return
        }
        let list = try Self.expand(manifest, limit: min(remaining, 16 * 1024 * 1024))
        remaining -= list.count
        var entries: [String: Data] = [:]
        try AnkiProtobuf.visit(list) { number, value in
            guard number == 1, case let .bytes(raw) = value else { throw Failure.invalidData }
            guard entries.count < limits.maximumEntries else { throw ArchiveError.limitExceeded }
            let entry = try AnkiProtobuf(raw, retaining: [1, 2, 3, 255])
            // legacy_zip_filename is reserved for importing older JSON manifests.
            guard try entry.integer(255) == nil, let name = try entry.string(1),
                  let checksum = try entry.bytes(3), checksum.count == 20 else { throw Failure.invalidData }
            guard LearningImport.validPath(name), !name.utf8.contains(47) else { throw ArchiveError.unsafePath }
            guard entries[name] == nil else { throw ArchiveError.duplicatePath }
            let size = try entry.integer(2) ?? 0
            guard size <= remaining, size <= 25 * 1024 * 1024 else { throw ArchiveError.limitExceeded }
            let index = String(entries.count)
            guard let compressed = files.removeValue(forKey: index) else {
                // Keep the ordinal and let the existing reference checks report missing media.
                entries[name] = Data()
                return
            }
            let bytes = try Self.expand(compressed, limit: size)
            // SHA-1 is the package's transport checksum. Attachment identities still use SHA-256.
            guard bytes.count == size, checksum.elementsEqual(Insecure.SHA1.hash(data: bytes)) else {
                throw Failure.invalidData
            }
            remaining -= bytes.count
            entries[name] = bytes
        }
        media = try LearningImport.validated(entries)
    }

    /// Anki's streaming encoder may omit the content size. Bound both the window and actual output.
    static func expand(_ data: Data, limit: Int) throws -> Data {
        guard limit >= 0 else { throw ArchiveError.limitExceeded }
        guard data.starts(with: [0x28, 0xb5, 0x2f, 0xfd]), let stream = ZSTD_createDStream() else {
            throw ArchiveError.invalidArchive
        }
        defer { ZSTD_freeDStream(stream) }
        guard ZSTD_isError(ZSTD_initDStream(stream)) == 0,
              ZSTD_isError(ZSTD_DCtx_setParameter(stream, ZSTD_d_windowLogMax, 23)) == 0 else {
            throw ArchiveError.unsupportedFeature
        }
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var input = ZSTD_inBuffer(src: bytes.baseAddress, size: bytes.count, pos: 0)
            var result = Data()
            var chunk = [UInt8](repeating: 0, count: max(1, min(limit, 64 * 1024)))
            return try chunk.withUnsafeMutableBufferPointer { buffer in
                while true {
                    let before = input.pos
                    var output = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                    let status = ZSTD_decompressStream(stream, &output, &input)
                    guard ZSTD_isError(status) == 0 else { throw ArchiveError.invalidArchive }
                    guard output.pos <= limit - result.count else { throw ArchiveError.limitExceeded }
                    result.append(contentsOf: buffer.prefix(output.pos))
                    if status == 0 {
                        guard input.pos == input.size else { throw ArchiveError.invalidArchive }
                        return result
                    }
                    guard input.pos > before || output.pos > 0 else { throw ArchiveError.invalidArchive }
                }
            }
        }
    }
}
