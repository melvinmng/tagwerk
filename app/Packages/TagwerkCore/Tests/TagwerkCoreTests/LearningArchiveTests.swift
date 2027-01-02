import Foundation
import Testing
@testable import TagwerkCore

struct LearningArchiveTests {
    private typealias Failure = LearningArchive.ReadError
    private let hello = Data("hello".utf8)

    @Test func readsStoredAndDeflatedZIPIncludingNonzeroDataIndex() throws {
        let zip = makeZIP(["notes/a.md", "notes/b.md"], deflated: true)
        let slice = (Data([0]) + zip).dropFirst()
        #expect(try LearningArchive.read(slice) == ["notes/a.md": hello, "notes/b.md": hello])
        #expect(try LearningArchive.read(makeZIP(["a"])) == ["a": hello])
        #expect(try LearningArchive.read(makeZIP([])).isEmpty)
    }

    @Test func streamingZIPChecksDescriptorAndBoundsActualOutput() throws {
        // Python zipfile, non-seekable output, dynamic Huffman coding, archive comment.
        let zip = try #require(Data(base64Encoded: """
            UEsDBBQACAAIAD19Il4AAAAAAAAAAAAAAAAEAAAAbi5tZO3BMQEAAADCoKzrX8IaHkABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAArwZQSwcIh/riG3MAAACghgEAUEsBAhQDFAAIAAgAPX0iXof64htzAAAAoIYBAAQAAAAAAAAAAAAAAIABAAAAAG4ubWRQSwUGAAAAAAEAAQAyAAAApQAAAAQAdGVzdA==
            """))
        let files = try LearningArchive.read(zip, limits: .init(maximumExpandedBytes: 100_000))
        #expect(files == ["n.md": Data(repeating: 97, count: 100_000)])
        var damaged = zip
        damaged[153] ^= 1 // Descriptor CRC
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        var understated = zip
        for offset in [161, 165 + 24] { // Descriptor and central size
            understated.replaceSubrange(offset..<(offset + 4), with: [1, 0, 0, 0])
        }
        #expect(throws: Failure.limitExceeded) {
            try LearningArchive.read(understated, limits: .init(maximumExpandedBytes: 10))
        }
    }

    @Test func validatesUnsignedDescriptorAndLocalPlaceholders() throws {
        var zip = makeZIP(["a"])
        zip[6] |= 8
        zip[36 + 8] |= 8
        let descriptor = Data(zip[14..<26])
        zip.replaceSubrange(14..<26, with: Data(repeating: 0, count: 12))
        zip.insert(contentsOf: descriptor, at: 36)
        zip[zip.count - 6] = 48
        #expect(try LearningArchive.read(zip) == ["a": hello])
        for offset in [14, 18, 22, 36, 40, 44] {
            var damaged = zip
            damaged[offset] ^= 1
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        zip.removeSubrange(36..<48)
        zip[zip.count - 6] = 36
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(zip) }
    }

    @Test func rejectsOverlapsGapsAndInvalidDirectoryBounds() throws {
        // Two 36-byte local records and two 47-byte directory records in reverse order.
        let zip = makeZIP(["a", "b"])
        var reversed = zip
        reversed.replaceSubrange(72..<166, with: zip[119..<166] + zip[72..<119])
        #expect(try LearningArchive.read(reversed) == ["a": hello, "b": hello])
        for offset: UInt8 in [0, 35, 37, 72, 255] {
            var damaged = zip
            damaged[119 + 42] = offset
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        for offset in [72 + 42, 166 + 12, 166 + 16] {
            var damaged = zip
            damaged.replaceSubrange(offset..<(offset + 4), with: [254, 255, 255, 255])
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
    }

    @Test func checksZIPDirectoryTypesAndExtraFields() throws {
        var directory = makeZIP(["d/"], mode: 0o040755)
        directory.removeSubrange(32..<37)
        directory[directory.count - 6] = 32
        for offset in [14, 32 + 16] {
            directory.replaceSubrange(offset..<(offset + 12), with: Data(repeating: 0, count: 12))
        }
        #expect(try LearningArchive.read(directory, limits: .init(maximumExpandedBytes: 0)).isEmpty)
        #expect(throws: Failure.limitExceeded) {
            try LearningArchive.read(directory, limits: .init(maximumEntries: 0))
        }
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(makeZIP(["d"], mode: 0o040755)) }
        for extra: [UInt8] in [[0x6e, 0x75, 0, 0], [0x75, 0x70, 0, 0], [13, 0, 0, 0]] {
            var zip = makeZIP(["a"])
            zip[28] = 4
            zip.insert(contentsOf: extra, at: 31)
            zip[zip.count - 6] = 40
            #expect(throws: Failure.unsupportedFeature) { try LearningArchive.read(zip) }
        }
    }

    @Test func readsTARAndGzippedTAR() throws {
        let tar = makeTAR([("./", 53), ("./folder/", 53), ("./folder/a.md", 48)])
        #expect(try LearningArchive.read(tar) == ["folder/a.md": hello])
        // Python tarfile (ustar), compressed with gzip.
        let compressed = try #require(Data(base64Encoded: """
            H4sIAAAAAAAA/+3OuQ2DUBAEUEqhAkBcrgcJJAccEuD++XZii8wBR/BeMqtNZsZp7Za0SYY2OkwW1GX5yWCfQfVzv/+PusijODtu0tdrWZs5VJ7RdUPPru+nq0cAAAAAAAAAAADwtw0Su2ZcACgAAA==
            """))
        #expect(try LearningArchive.read(compressed) == ["notes/a.md": hello])
        #expect(throws: Failure.limitExceeded) {
            try LearningArchive.read(compressed, limits: .init(maximumExpandedBytes: 5))
        }
    }

    @Test func validatesTARPrefixOctalFieldsAndRecordBoundaries() throws {
        var tar = makeTAR([("a.md", 48)])
        tar.replaceSubrange(345..<350, with: "notes".utf8)
        updateTARChecksum(&tar)
        #expect(try LearningArchive.read((Data([0]) + tar).dropFirst()) == ["notes/a.md": hello])
        for offset in [124, 129, 135] {
            var damaged = tar
            damaged[offset] = 56
            updateTARChecksum(&damaged)
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        for offset in [517, 1024 + 512, 2047] {
            var damaged = tar
            damaged[offset] = 1
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(tar.dropLast(512)) }
        tar.replaceSubrange(345..<350, with: "../..".utf8)
        updateTARChecksum(&tar)
        #expect(throws: Failure.unsafePath) { try LearningArchive.read(tar) }
    }

    @Test func singleGzipUsesValidatedOriginalNameOrFallback() throws {
        #expect(try LearningArchive.read(gzip()) == ["content": hello])
        #expect(try LearningArchive.read(gzip(name: "a.md")) == ["a.md": hello])
        #expect(throws: Failure.unsafePath) { try LearningArchive.read(gzip(name: "../a.md")) }
        #expect(throws: Failure.limitExceeded) {
            try LearningArchive.read(gzip(), limits: .init(maximumExpandedBytes: 4))
        }
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(gzip() + gzip()) }
    }

    @Test(arguments: [
        "../x", "/x", "./../x", "a/../x", "a//x", "C:/x", "a\\x", "a/..", "a\nx", "a/\u{301}/../x",
        "a/./x", "a/.. /x", "a./x", "a /x"
    ])
    func rejectsUnsafeNames(path: String) {
        #expect(throws: Failure.unsafePath) { try LearningArchive.read(makeZIP([path])) }
        #expect(throws: Failure.unsafePath) { try LearningArchive.read(makeTAR([(path, 48)])) }
    }

    @Test func rejectsAliasesAndFileDirectoryConflictsInEitherOrder() {
        for paths in [["a", "a"], ["é.md", "e\u{301}.md"], ["./A", "a"], ["a", "A/b"], ["a/b", "a"]] {
            #expect(throws: Failure.duplicatePath) { try LearningArchive.read(makeZIP(paths)) }
            #expect(throws: Failure.duplicatePath) { try LearningArchive.read(makeTAR(paths.map { ($0, 48) })) }
        }
        #expect(throws: Failure.duplicatePath) { try LearningArchive.read(makeTAR([("x/", 53), ("x", 48)])) }
        #expect(throws: Failure.unsafePath) { try LearningArchive.read(makeZIP(["a\0b"])) }
    }

    @Test func rejectsLinksAndSpecialEntries() {
        for flag: UInt8 in [49, 50, 51, 52, 54, 75, 76, 103, 120] {
            #expect(throws: Failure.unsupportedFeature) { try LearningArchive.read(makeTAR([("a", flag)])) }
        }
        #expect(throws: Failure.unsupportedFeature) { try LearningArchive.read(makeZIP(["a"], mode: 0o120777)) }
    }

    @Test func validatesZIPHeadersAndPayload() {
        // One stored file with a one-byte name and a five-byte payload.
        for offset in [14, 18, 22, 30, 31, 36 + 16, 36 + 42] {
            var damaged = makeZIP(["a"])
            damaged[offset] ^= 1
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        var encrypted = makeZIP(["a"])
        encrypted[6] |= 1
        encrypted[36 + 8] |= 1
        #expect(throws: Failure.unsupportedFeature) { try LearningArchive.read(encrypted) }
    }

    @Test func rejectsTruncatedAndOverlongDeflateStreamsWithMatchingHeaders() {
        for length in [6, 8] {
            var zip = makeZIP(["a"], deflated: true)
            zip.replaceSubrange(31..<38, with: (Data(zip[31..<38]) + Data([0])).prefix(length))
            let directory = 31 + length
            zip[18] = UInt8(length)
            zip[directory + 20] = UInt8(length)
            zip[zip.count - 6] = UInt8(directory)
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(zip) }
        }
    }

    @Test func rejectsCorruptionTruncationAndTrailingData() {
        var tar = makeTAR([("a", 48)])
        tar[0] ^= 1
        #expect(throws: Failure.invalidArchive) { try LearningArchive.read(tar) }
        for offset in [8, 4] {
            var damaged = gzip()
            damaged[damaged.count - offset] ^= 1
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(damaged) }
        }
        for data in [makeZIP(["a"]), makeTAR([("a", 48)]), gzip()] {
            for length in [0, 1, 2, data.count / 2, data.count - 1] {
                #expect(throws: Failure.invalidArchive) { try LearningArchive.read(data.prefix(length)) }
            }
            #expect(throws: Failure.invalidArchive) { try LearningArchive.read(data + Data([1])) }
        }
    }

    @Test func enforcesAggregateBudgetsAcrossFiles() throws {
        for data in [makeZIP(["a", "b"], deflated: true), makeTAR([("a", 48), ("b", 48)])] {
            let exact = try LearningArchive.read(data, limits: .init(maximumExpandedBytes: 10, maximumEntries: 2))
            #expect(exact.count == 2)
            #expect(throws: Failure.limitExceeded) { try LearningArchive.read(data, limits: .init(maximumExpandedBytes: 9)) }
            #expect(throws: Failure.limitExceeded) { try LearningArchive.read(data, limits: .init(maximumEntries: 1)) }
            #expect(throws: Failure.limitExceeded) { try LearningArchive.read(data, limits: .init(maximumInputBytes: 1)) }
        }
    }
}

private func gzip(name: String? = nil) -> Data {
    var data = Data([31, 139, 8, 0, 0, 0, 0, 0, 0, 255])
    if let name {
        data[3] = 8
        data.append(contentsOf: name.utf8)
        data.append(0)
    }
    data.append(contentsOf: [203, 72, 205, 201, 201, 7, 0, 134, 166, 16, 54, 5, 0, 0, 0])
    return data
}

private func makeZIP(_ names: [String], deflated: Bool = false, mode: UInt16 = 0o100644) -> Data {
    let payload = deflated ? Data([203, 72, 205, 201, 201, 7, 0]) : Data("hello".utf8)
    var local = Data()
    var directory = Data()
    for name in names {
        let offset = local.count
        let fields = Data([20, 0, 0, 8, deflated ? 8 : 0, 0, 0, 0, 0, 0, 134, 166, 16, 54,
                           UInt8(payload.count), 0, 0, 0, 5, 0, 0, 0, UInt8(name.utf8.count), 0, 0, 0])
        local.append(contentsOf: [80, 75, 3, 4])
        local.append(fields)
        local.append(contentsOf: name.utf8)
        local.append(payload)
        directory.append(contentsOf: [80, 75, 1, 2, 20, 3])
        directory.append(fields)
        directory.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0, UInt8(mode & 255), UInt8(mode >> 8), UInt8(offset), 0, 0, 0])
        directory.append(contentsOf: name.utf8)
    }
    let count = UInt8(names.count)
    let end = Data([80, 75, 5, 6, 0, 0, 0, 0, count, 0, count, 0, UInt8(directory.count), 0, 0, 0, UInt8(local.count), 0, 0, 0, 0, 0])
    return local + directory + end
}

private func makeTAR(_ entries: [(String, UInt8)]) -> Data {
    var result = Data()
    for (name, type) in entries {
        var header = Data(repeating: 0, count: 512)
        header.replaceSubrange(0..<name.utf8.count, with: name.utf8)
        let size = type == 48 ? "00000000005" : "00000000000"
        header.replaceSubrange(124..<135, with: size.utf8)
        header[156] = type
        header.replaceSubrange(257..<265, with: "ustar\000".utf8)
        updateTARChecksum(&header)
        result.append(header)
        if type == 48 {
            result.append(contentsOf: "hello".utf8)
            result.append(Data(repeating: 0, count: 507))
        }
    }
    return result + Data(repeating: 0, count: 1024)
}

private func updateTARChecksum(_ data: inout Data) {
    data.replaceSubrange(148..<156, with: "        ".utf8)
    let sum = data.prefix(512).reduce(0) { $0 + Int($1) }
    data.replaceSubrange(148..<156, with: (String(format: "%06o", sum) + "\0 ").utf8)
}
