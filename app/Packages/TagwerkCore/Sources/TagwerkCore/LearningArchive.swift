import Foundation
import zlib

/// A read-only import boundary. Returns regular files only, with NFC relative paths.
/// Supports single-disk stored/deflated ZIP and plain TAR records. Rejects extension records that can
/// redefine paths or file types. TAR only provides a header checksum.
/// A single gzip member yields its original name or "content". A gzipped TAR is unpacked once.
public enum LearningArchive {
    public enum ReadError: Error, Equatable {
        case invalidArchive, unsupportedFeature, unsafePath, duplicatePath, limitExceeded
    }

    public struct Limits: Sendable {
        public let maximumInputBytes: Int
        /// Aggregate file bytes for ZIP/TAR. For gzip this includes any TAR headers and padding.
        public let maximumExpandedBytes: Int
        public let maximumEntries: Int

        public init(maximumInputBytes: Int = 128 * 1024 * 1024,
                    maximumExpandedBytes: Int = 256 * 1024 * 1024,
                    maximumEntries: Int = 20_000) {
            self.maximumInputBytes = maximumInputBytes
            self.maximumExpandedBytes = maximumExpandedBytes
            self.maximumEntries = maximumEntries
        }
    }

    public static func read(_ data: Data) throws -> [String: Data] {
        try read(data, limits: Limits())
    }

    public static func read(_ data: Data, limits: Limits) throws -> [String: Data] {
        guard data.count <= limits.maximumInputBytes, limits.maximumExpandedBytes >= 0,
              limits.maximumEntries >= 0 else { throw ReadError.limitExceeded }
        var contents = Contents(limits: limits)
        if data.starts(with: [0x1f, 0x8b]) {
            let name = try gzipName(data)
            let payload = try expanded(data, gzip: true, limit: limits.maximumExpandedBytes)
            if name.lowercased().hasSuffix(".tar") || payload.dropFirst(257).starts(with: "ustar".utf8)
                || (payload.count >= 1024 && payload.prefix(1024).allSatisfy({ $0 == 0 })) {
                try contents.readTAR(payload)
            } else {
                try contents.add(name, directory: false, size: payload.count) { payload }
            }
        } else if data.starts(with: [80, 75, 3, 4]) || data.starts(with: [80, 75, 5, 6]) {
            try contents.readZIP(data)
        } else {
            try contents.readTAR(data)
        }
        return try contents.result()
    }
}

private typealias Failure = LearningArchive.ReadError

private struct Contents {
    private var remainingBytes: Int
    private var remainingEntries: Int
    private var files: [String: Data] = [:]
    private var paths: [String: Bool] = [:]

    init(limits: LearningArchive.Limits) {
        remainingBytes = limits.maximumExpandedBytes
        remainingEntries = limits.maximumEntries
    }

    mutating func add(_ name: String, directory: Bool, size: Int, load: () throws -> Data) throws {
        guard remainingEntries > 0, size <= remainingBytes else { throw Failure.limitExceeded }
        remainingEntries -= 1
        remainingBytes -= size
        guard !directory || size == 0 else { throw Failure.invalidArchive }
        let path = try relativePath(name, directory: directory)
        let folded = path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let key = folded.precomposedStringWithCanonicalMapping + "/"
        guard paths.updateValue(directory, forKey: key) == nil else { throw Failure.duplicatePath }
        let bytes = try load()
        guard bytes.count == size else { throw Failure.invalidArchive }
        if !directory { files[path] = bytes }
    }

    func result() throws -> [String: Data] {
        // Sorting slash-terminated keys places a file immediately before its first descendant.
        let keys = paths.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        for (key, next) in zip(keys, keys.dropFirst()) where paths[key] == false && next.utf8.starts(with: key.utf8) {
            throw Failure.duplicatePath
        }
        return files
    }
}

private func relativePath(_ raw: String, directory: Bool) throws -> String {
    guard !raw.isEmpty, raw.utf8.count <= 4096, raw.utf8.first != 47,
          !raw.utf8.contains(92), !raw.utf8.contains(58),
          raw.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.unsafePath }
    // Split bytes so combining marks cannot hide a separator in a Swift Character.
    var bytes = raw.utf8[...]
    if directory && bytes.last == 47 { bytes = bytes.dropLast() }
    while bytes.starts(with: [46, 47]) { bytes = bytes.dropFirst(2) }
    if directory && bytes.elementsEqual([46]) { return "" }
    guard !bytes.isEmpty else { throw Failure.unsafePath }
    for component in bytes.split(separator: 47, omittingEmptySubsequences: false) {
        // A trailing dot or space can alias another component, including "." and "..".
        guard !component.isEmpty, component.last != 46, component.last != 32 else {
            throw Failure.unsafePath
        }
    }
    return String(decoding: bytes, as: UTF8.self).precomposedStringWithCanonicalMapping
}

// MARK: - Checked binary fields

private struct Cursor {
    var bytes: Data

    mutating func take(_ count: Int) throws -> Data {
        guard count >= 0, count <= bytes.count else { throw Failure.invalidArchive }
        let part = bytes.prefix(count)
        bytes = bytes.dropFirst(count)
        return part
    }

    mutating func short() throws -> Int {
        try take(2).withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self))) }
    }

    mutating func word() throws -> UInt32 {
        try take(4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
    }

    mutating func size() throws -> Int {
        guard let value = Int(exactly: try word()) else { throw Failure.limitExceeded }
        return value
    }

    mutating func name(_ length: Int) throws -> String {
        guard length <= 4096, let name = String(validating: try take(length), as: UTF8.self) else {
            throw Failure.unsafePath
        }
        return name
    }
}

// MARK: - gzip and raw DEFLATE

private func gzipName(_ data: Data) throws -> String {
    var cursor = Cursor(bytes: data)
    let header = try cursor.take(10)
    let flags = header[header.startIndex + 3]
    if flags & 4 != 0 {
        let length = try cursor.short()
        _ = try cursor.take(length)
    }
    guard flags & 8 != 0 else { return "content" }
    let field = cursor.bytes.prefix(4097).prefix { $0 != 0 }
    guard field.count < cursor.bytes.count, field.count <= 4096 else { throw Failure.invalidArchive }
    guard let name = String(validating: field, as: UTF8.self) ?? String(data: field, encoding: .isoLatin1) else {
        throw Failure.unsafePath
    }
    return try relativePath(name, directory: false)
}

private func expanded(_ data: Data, gzip: Bool, limit: Int) throws -> Data {
    guard let inputCount = uInt(exactly: data.count) else { throw Failure.limitExceeded }
    var stream = z_stream()
    // zlib verifies the gzip header, CRC and ISIZE. ZIP carries a raw stream and its own CRC.
    let windowBits: Int32 = gzip ? 31 : -15
    guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
        throw Failure.invalidArchive
    }
    defer { inflateEnd(&stream) }
    return try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
        stream.avail_in = inputCount
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        return try buffer.withUnsafeMutableBufferPointer { chunk in
            while true {
                // At the exact limit, allow a one-byte probe for stream termination.
                let remaining = limit - output.count
                let capacity = min(chunk.count, remaining > 0 ? remaining : 1)
                stream.next_out = chunk.baseAddress
                stream.avail_out = uInt(capacity)
                let status = inflate(&stream, Z_NO_FLUSH)
                let count = capacity - Int(stream.avail_out)
                guard count <= remaining else { throw Failure.limitExceeded }
                output.append(contentsOf: chunk.prefix(count))
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else { throw Failure.invalidArchive }
                    return output
                }
                guard status == Z_OK else { throw Failure.invalidArchive }
            }
        }
    }
}

// MARK: - ZIP

private extension Contents {
    mutating func readZIP(_ data: Data) throws {
        let endRecord = try zipEndRecord(data)
        var end = Cursor(bytes: endRecord.dropFirst(4))
        guard try end.short() == 0, try end.short() == 0 else { throw Failure.unsupportedFeature }
        let count = try end.short()
        guard try end.short() == count else { throw Failure.invalidArchive }
        guard count <= remainingEntries else { throw Failure.limitExceeded }
        let directorySize = try end.size()
        let directoryOffset = try end.size()

        // Consume bounded slices instead of adding attacker-controlled sizes to absolute indices.
        var archive = Cursor(bytes: data)
        var records = Cursor(bytes: try archive.take(directoryOffset))
        var directory = Cursor(bytes: try archive.take(directorySize))
        guard archive.bytes.count == endRecord.count else { throw Failure.invalidArchive }
        var entries: [ZIPEntry] = []
        for _ in 0..<count {
            entries.append(try ZIPEntry(directory: &directory))
        }
        guard directory.bytes.isEmpty else { throw Failure.invalidArchive }

        // Local records may appear in a different order. Every byte must belong to exactly one.
        let ordered = entries.sorted { $0.offset < $1.offset }
        for (index, entry) in ordered.enumerated() {
            let next = index + 1 < count ? ordered[index + 1].offset : directoryOffset
            guard entry.offset == directoryOffset - records.bytes.count,
                  next > entry.offset else { throw Failure.invalidArchive }
            let record = try records.take(next - entry.offset)
            let payload = try entry.payload(in: record)
            try add(entry.name, directory: entry.isDirectory, size: entry.size) {
                try entry.decode(payload)
            }
        }
        guard records.bytes.isEmpty else { throw Failure.invalidArchive }
    }
}

/// Only the declared comment may follow the end record.
private func zipEndRecord(_ data: Data) throws -> Data {
    let tail = data.suffix(22 + Int(UInt16.max))
    guard tail.count >= 22 else { throw Failure.invalidArchive }
    for index in tail.dropLast(21).indices.reversed() where tail[index] == 0x50 {
        let candidate = tail[index...]
        guard candidate.starts(with: [0x50, 0x4b, 5, 6]) else { continue }
        var comment = Cursor(bytes: candidate.dropFirst(20))
        let length = try comment.short()
        if length == comment.bytes.count { return candidate }
    }
    throw Failure.invalidArchive
}

private struct ZIPEntry {
    let name: String
    let isDirectory: Bool
    let offset: Int
    let size: Int
    private let compressedSize: Int
    private let checksum: UInt32
    private let flags: Int
    private let method: Int
    private let version: Int
    private let modified: UInt32

    init(directory: inout Cursor) throws {
        guard try directory.word() == 0x02014b50 else { throw Failure.invalidArchive }
        _ = try directory.short() // Creator
        version = try directory.short()
        flags = try directory.short()
        method = try directory.short()
        modified = try directory.word()
        checksum = try directory.word()
        compressedSize = try directory.size()
        size = try directory.size()
        let nameLength = try directory.short()
        let extraLength = try directory.short()
        let commentLength = try directory.short()
        guard try directory.short() == 0 else { throw Failure.unsupportedFeature }
        _ = try directory.short() // Internal attributes
        let attributes = try directory.word()
        offset = try directory.size()
        name = try directory.name(nameLength)
        try directory.skipZIPMetadata(extraLength)
        _ = try directory.take(commentLength)

        isDirectory = name.utf8.last == 47
        let allowedFlags = method == 8 ? 0x080e : 0x0808 // UTF-8, descriptor and DEFLATE tuning
        guard version <= 20, method == 0 || method == 8, flags & ~allowedFlags == 0 else {
            throw Failure.unsupportedFeature
        }
        guard method != 0 || compressedSize == size else { throw Failure.invalidArchive }

        // Honor Unix type bits even when the creator claims a different platform.
        let kind = (attributes >> 16) & 0o170000
        guard kind == 0 || kind == 0o100000 || kind == 0o040000,
              attributes & 0x0408 == 0 else { throw Failure.unsupportedFeature } // Reparse point or volume
        let markedDirectory = kind == 0o040000 || attributes & 0x10 != 0
        guard !markedDirectory || isDirectory, kind != 0o100000 || !isDirectory else {
            throw Failure.invalidArchive
        }
    }

    func payload(in record: Data) throws -> Data {
        var local = Cursor(bytes: record)
        guard try local.word() == 0x04034b50, try local.short() == version,
              try local.short() == flags, try local.short() == method,
              try local.word() == modified else { throw Failure.invalidArchive }
        let streaming = flags & 8 != 0
        let localCRC = try local.word()
        let compressed = try local.size()
        let uncompressed = try local.size()
        guard localCRC == checksum || (streaming && localCRC == 0),
              compressed == compressedSize || (streaming && compressed == 0),
              uncompressed == size || (streaming && uncompressed == 0) else {
            throw Failure.invalidArchive
        }
        let nameLength = try local.short()
        let extraLength = try local.short()
        guard try local.take(nameLength).elementsEqual(name.utf8) else { throw Failure.invalidArchive }
        try local.skipZIPMetadata(extraLength)
        let bytes = try local.take(compressedSize)
        if streaming {
            // The unsigned form can itself start with a CRC equal to the optional signature.
            if local.bytes.count == 16 {
                guard try local.word() == 0x08074b50 else { throw Failure.invalidArchive }
            }
            guard try local.word() == checksum, try local.size() == compressedSize,
                  try local.size() == size else { throw Failure.invalidArchive }
        }
        guard local.bytes.isEmpty else { throw Failure.invalidArchive }
        return bytes
    }

    func decode(_ payload: Data) throws -> Data {
        let bytes = method == 8 ? try expanded(payload, gzip: false, limit: size) : Data(payload)
        guard bytes.count == size, let length = uInt(exactly: size) else { throw Failure.invalidArchive }
        let actual = bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, length)
        }
        guard actual == uLong(checksum) else { throw Failure.invalidArchive }
        return bytes
    }
}

private extension Cursor {
    mutating func skipZIPMetadata(_ length: Int) throws {
        var fields = Cursor(bytes: try take(length))
        while !fields.bytes.isEmpty {
            let id = try fields.short()
            let size = try fields.short()
            _ = try fields.take(size)
            // Accept timestamps and ownership only. Other fields may override names, sizes or link targets.
            switch id {
            case 0x000a, 0x5455, 0x5855, 0x7855, 0x7875: continue
            default: throw Failure.unsupportedFeature
            }
        }
    }
}

// MARK: - TAR

private extension Contents {
    mutating func readTAR(_ data: Data) throws {
        guard data.count.isMultiple(of: 512) else { throw Failure.invalidArchive }
        var records = Cursor(bytes: data)
        while true {
            let header = try records.take(512)
            if header.allSatisfy({ $0 == 0 }) {
                // Two end blocks are mandatory. Additional record padding must also be zero.
                guard records.bytes.count >= 512, records.bytes.allSatisfy({ $0 == 0 }) else {
                    throw Failure.invalidArchive
                }
                return
            }
            let entry = try TAREntry(header: header)
            try add(entry.name, directory: entry.isDirectory, size: entry.size) {
                let payload = try records.take(entry.size)
                let padding = (512 - entry.size % 512) % 512
                guard try records.take(padding).allSatisfy({ $0 == 0 }) else { throw Failure.invalidArchive }
                return Data(payload)
            }
        }
    }
}

private struct TAREntry {
    let name: String
    let size: Int
    let isDirectory: Bool

    init(header: Data) throws {
        // TAR checksums cover the header only, with the checksum field treated as spaces.
        let sum = header.prefix(148).reduce(8 * 32) { $0 + Int($1) }
            + header.dropFirst(156).reduce(0) { $0 + Int($1) }
        var fields = Cursor(bytes: header)
        let filename = try fields.take(100)
        _ = try fields.take(24) // Mode, owner and group
        size = try tarOctal(fields.take(12))
        _ = try fields.take(12) // Modification time
        guard try tarOctal(fields.take(8)) == sum else { throw Failure.invalidArchive }
        let type = try fields.take(1)
        switch type.first {
        case 0, 48: isDirectory = false
        case 53: isDirectory = true
        default: throw Failure.unsupportedFeature
        }
        guard try fields.take(100).allSatisfy({ $0 == 0 }) else { throw Failure.unsupportedFeature }
        let format = try fields.take(8)
        let leaf = try tarString(filename)
        guard !leaf.isEmpty else { throw Failure.unsafePath }
        if format.elementsEqual("ustar\000".utf8) {
            _ = try fields.take(80) // Owner, group and device numbers
            let prefix = try tarString(fields.take(155))
            name = prefix.isEmpty ? leaf : prefix + "/" + leaf
        } else {
            // V7 and plain GNU records have no POSIX prefix. Reject sparse and extended layouts.
            guard format.allSatisfy({ $0 == 0 }) || format.elementsEqual("ustar  \0".utf8) else {
                throw Failure.unsupportedFeature
            }
            guard fields.bytes.dropFirst(80).allSatisfy({ $0 == 0 }) else { throw Failure.unsupportedFeature }
            name = leaf
        }
    }
}

private func tarString(_ field: Data) throws -> String {
    let bytes = field.prefix { $0 != 0 }
    guard field.dropFirst(bytes.count).allSatisfy({ $0 == 0 }),
          let value = String(validating: bytes, as: UTF8.self) else { throw Failure.unsafePath }
    return value
}

private func tarOctal(_ field: Data) throws -> Int {
    let trimmed = field.drop { $0 == 32 }
    let digits = trimmed.prefix { (48...55).contains($0) }
    guard !digits.isEmpty, trimmed.dropFirst(digits.count).allSatisfy({ $0 == 0 || $0 == 32 }),
          let value = Int(String(decoding: digits, as: UTF8.self), radix: 8) else { throw Failure.invalidArchive }
    return value
}
