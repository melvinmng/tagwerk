import Foundation
import Testing
@testable import TagwerkCore

/// All tests use a temporary folder and invented data.
final class ShareInboxTests {
    private let root: URL
    private let inboxDirectory: URL
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ShareInboxTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        inboxDirectory = root.appending(path: "inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func makeInbox() -> ShareInbox {
        ShareInbox(directory: inboxDirectory, now: { [unowned self] in clock })
    }

    private func item(_ title: String, at date: Date? = nil, target: ShareTarget = .task) -> ShareInboxItem {
        ShareInboxItem(createdAt: date ?? clock, target: target, title: title)
    }

    private func makeSourceFile(_ name: String, bytes: Int = 16) throws -> URL {
        let url = root.appending(path: name)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    @Test func writeThenPending_roundTrips() throws {
        let inbox = makeInbox()
        var written = item("Seite lesen")
        written.text = "Notiz"
        written.url = URL(string: "https://example.com/a")
        written.mail = MailMessage(subject: "Hallo", senderName: "Erika Muster", messageID: "abc@example.com", bodyText: "Text")
        try inbox.write(written)
        #expect(inbox.pending() == [written])
    }

    @Test func pageTitle_roundTrips_andItemsWithoutOneStillDecode() throws {
        let inbox = makeInbox()
        var written = item("Seite")
        written.url = URL(string: "https://example.com/a")
        written.pageTitle = "Guter Artikel"
        try inbox.write(written)
        #expect(inbox.pending().first?.pageTitle == "Guter Artikel")
        // An item written before the field existed has no such key.
        let encoded = try JSONEncoder().encode(item("alt"))
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "pageTitle")
        let old = try JSONDecoder().decode(ShareInboxItem.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.pageTitle == nil && old.title == "alt")
    }

    @Test func reopeningPartialShoppingImportKeepsOnlyRemainingLines() throws {
        let inbox = makeInbox()
        let stored = try inbox.write(item("Test", target: .shopping))
        try inbox.retainShoppingLines(["A", "B"], for: stored.id)
        inbox.markOffered(stored.id)
        #expect(makeInbox().pending().first?.text == "A\nB")
    }

    @Test func retryRestoresOnlyFailedFilesAndOriginalDestination() throws {
        let inbox = makeInbox()
        let files = try ["a.txt", "b.txt"].map { name in
            ShareInboxSource(url: try makeSourceFile(name), name: name, typeIdentifier: "public.plain-text")
        }
        let stored = try inbox.write(item("Test", target: .note), copying: files)
        let noteID = UUID()
        try inbox.retainFailedFiles([stored.files[1].relativePath], for: stored.id, noteID: noteID)
        inbox.markOffered(stored.id)
        let restored = try #require(makeInbox().pending().first)
        #expect(restored.importedNoteID == noteID)
        #expect(restored.files == [stored.files[1]])
        #expect(inbox.fileURL(for: restored.files[0], in: restored) != nil)
    }

    @Test func pending_sortsByCreation() throws {
        let inbox = makeInbox()
        try inbox.write(item("zweite", at: clock.addingTimeInterval(-10)))
        try inbox.write(item("dritte", at: clock.addingTimeInterval(-5)))
        try inbox.write(item("erste", at: clock.addingTimeInterval(-20)))
        #expect(inbox.pending().map(\.title) == ["erste", "zweite", "dritte"])
    }

    @Test func oldItems_areDropped() throws {
        let inbox = makeInbox()
        let old = item("alt", at: clock.addingTimeInterval(-15 * 24 * 3600))
        try inbox.write(old, copying: [ShareInboxSource(url: try makeSourceFile("a.txt"), name: "a.txt", typeIdentifier: "public.plain-text")])
        try inbox.write(item("frisch"))
        #expect(inbox.pending().map(\.title) == ["frisch"])
        #expect(!FileManager.default.fileExists(atPath: inboxDirectory.appending(path: old.id.uuidString).path))
        #expect(!FileManager.default.fileExists(atPath: inboxDirectory.appending(path: "\(old.id.uuidString).json").path))
    }

    @Test func unknownVersion_isDropped() throws {
        let inbox = makeInbox()
        var future = item("neu")
        future.version = ShareInboxItem.currentVersion + 1
        let source = ShareInboxSource(url: try makeSourceFile("a.txt"), name: "a.txt", typeIdentifier: "public.plain-text")
        try inbox.write(future, copying: [source])
        let broken = try inbox.write(item("Broken"), copying: [source])
        try Data("not json".utf8).write(to: inboxDirectory.appending(path: "\(broken.id.uuidString).json"))
        try inbox.write(item("gut"))
        #expect(inbox.pending().map(\.title) == ["gut"])
        // The broken files are gone, not just skipped.
        let remaining = try FileManager.default.contentsOfDirectory(atPath: inboxDirectory.path)
        #expect(remaining.count == 1)
    }

    @Test func unreadableManifestsProtectOldFoldersWithoutLimitingWrites() throws {
        let inbox = makeInbox()
        let manager = FileManager.default
        let source = ShareInboxSource(url: try makeSourceFile("a.txt"), name: "a.txt", typeIdentifier: "public.plain-text")
        let stored = try inbox.write(item("Protected", target: .note), copying: [source])
        let file = try #require(stored.files.first)
        let copy = try #require(inbox.fileURL(for: file, in: stored))
        let manifest = inboxDirectory.appending(path: "\(stored.id.uuidString).json")
        // A corrupt sibling claiming this ID must never cause deletion of the protected share.
        let duplicate = inboxDirectory.appending(path: "\(UUID().uuidString).json")
        try manager.copyItem(at: manifest, to: duplicate)
        let orphan = inboxDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: orphan, withIntermediateDirectories: true)
        let old = clock.addingTimeInterval(-ShareInbox.orphanAge - 1)
        for folder in [orphan, copy.deletingLastPathComponent()] {
            try manager.setAttributes([.modificationDate: old], ofItemAtPath: folder.path)
        }
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: manifest.path)
        #expect(inbox.pending().isEmpty)
        #expect(!manager.fileExists(atPath: orphan.path))
        #expect(!manager.fileExists(atPath: duplicate.path))
        for index in 1...24 {
            try inbox.write(item("n\(index)", at: clock.addingTimeInterval(Double(index))))
        }
        #expect(inbox.pending().count == 24)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
        let recovered = makeInbox().pending()
        #expect(recovered.count == 25)
        #expect(recovered.filter { $0.id == stored.id } == [stored])
        #expect(recovered.contains { $0.title == "n1" })
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source.url))
    }

    @Test func unreadableInboxStillAcceptsNewShares() throws {
        let inbox = makeInbox()
        let items = (0..<20).map { item("n\($0)") }
        for entry in items { try inbox.write(entry) }
        let manifests = items.map { inboxDirectory.appending(path: "\($0.id.uuidString).json") }
        for manifest in manifests {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: manifest.path)
        }
        #expect(throws: ShareInbox.Failure.duplicateID) { try inbox.write(items[0]) }
        let added = try inbox.write(item("Offline"))
        for manifest in manifests {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: manifest.path)
        }
        #expect(Set(inbox.pending()) == Set(items + [added]))
    }

    @Test(arguments: [3, 20, 25])
    func brokenSourceRollsBackOnlyTheNewShare(count: Int) throws {
        let inbox = makeInbox()
        let source = ShareInboxSource(url: try makeSourceFile("local.bin"), name: "local.bin", typeIdentifier: "public.data")
        let missing = ShareInboxSource(url: root.appending(path: "missing"), name: "missing", typeIdentifier: "public.data")
        let existing = try (0..<count).map { index in
            try inbox.write(item("n\(index)", at: clock.addingTimeInterval(Double(index))), copying: [source])
        }
        let manager = FileManager.default
        let before = try manager.contentsOfDirectory(atPath: inboxDirectory.path).sorted()
        let candidate = item("Incomplete")
        #expect(throws: ShareInbox.Failure.unreadableSource) {
            try inbox.write(candidate, copying: [source, missing])
        }
        #expect(try manager.contentsOfDirectory(atPath: inboxDirectory.path).sorted() == before)
        #expect(makeInbox().pending() == existing)
        for entry in existing {
            let copy = try #require(inbox.fileURL(for: entry.files[0], in: entry))
            #expect(try Data(contentsOf: copy) == Data(contentsOf: source.url))
        }
        let retry = try inbox.write(candidate, copying: [source])
        #expect(Set(makeInbox().pending()) == Set(existing + [retry]))
    }

    @Test func failedPublicationDoesNotRunExpiryCleanup() throws {
        let inbox = makeInbox()
        let source = ShareInboxSource(url: try makeSourceFile("old.bin"), name: "old.bin", typeIdentifier: "public.data")
        let old = try inbox.write(item("Old"), copying: [source])
        let manifest = inboxDirectory.appending(path: "\(old.id.uuidString).json")
        let bytes = try Data(contentsOf: manifest)
        clock = clock.addingTimeInterval(ShareInbox.maximumAge + 1)
        try FileManager.default.removeItem(at: source.url)
        #expect(throws: ShareInbox.Failure.unreadableSource) { try inbox.write(self.item("New"), copying: [source]) }
        #expect(try Data(contentsOf: manifest) == bytes)
        let copy = try #require(inbox.fileURL(for: old.files[0], in: old))
        #expect(try Data(contentsOf: copy) == Data(repeating: 7, count: 16))
        #expect(inbox.pending().isEmpty)
    }

    @Test(arguments: [false, true])
    func duplicateIDPreservesManifestAndUndoReservation(withFile: Bool) throws {
        let inbox = makeInbox()
        let source = ShareInboxSource(url: try makeSourceFile("original"), name: "original", typeIdentifier: "public.data")
        let original = try inbox.write(item("Original"), copying: withFile ? [source] : [])
        var duplicate = original
        duplicate.title = "Replacement"
        let manifest = inboxDirectory.appending(path: "\(original.id.uuidString).json")
        let bytes = try Data(contentsOf: manifest)
        #expect(throws: ShareInbox.Failure.duplicateID) { try inbox.write(duplicate) }
        #expect(throws: ShareInbox.Failure.duplicateID) { try inbox.write(duplicate, copying: [source]) }
        #expect(try Data(contentsOf: manifest) == bytes)

        let snapshot = try inbox.takeForUndo(original.id)
        #expect(throws: ShareInbox.Failure.duplicateID) { try inbox.write(duplicate, copying: [source]) }
        #expect(!FileManager.default.fileExists(atPath: manifest.path))
        #expect(inbox.pending().isEmpty)
        try inbox.restore(snapshot)
        #expect(makeInbox().pending() == [original])
        if let file = original.files.first {
            let copy = try #require(inbox.fileURL(for: file, in: original))
            #expect(try Data(contentsOf: copy) == Data(contentsOf: source.url))
        }
    }

    @Test func concurrentPublishersKeepDistinctSharesAndCommitOneDuplicate() async throws {
        let directory = inboxDirectory
        let timestamp = clock
        let sharedID = UUID()
        let source = ShareInboxSource(url: try makeSourceFile("offline"), name: "offline", typeIdentifier: "public.data")
        let committed = try await withThrowingTaskGroup(of: ShareInboxItem?.self) { group in
            for index in 0..<26 {
                group.addTask {
                    let inbox = ShareInbox(directory: directory, now: { timestamp })
                    let entry = ShareInboxItem(id: index < 2 ? sharedID : UUID(), createdAt: timestamp,
                                               target: .note, title: "Share \(index)", url: URL(string: "https://example.invalid/"))
                    do {
                        return try inbox.write(entry, copying: [source])
                    } catch ShareInbox.Failure.duplicateID {
                        return nil
                    }
                }
            }
            var entries: [ShareInboxItem] = []
            for try await entry in group {
                if let entry { entries.append(entry) }
            }
            return entries
        }
        #expect(committed.count == 25)
        #expect(committed.filter { $0.id == sharedID }.count == 1)
        let inbox = makeInbox()
        #expect(Set(inbox.pending()) == Set(committed))
        for entry in committed {
            let copy = try #require(inbox.fileURL(for: entry.files[0], in: entry))
            #expect(try Data(contentsOf: copy) == Data(contentsOf: source.url))
        }
    }

    @Test func remove_deletesFiles() throws {
        let inbox = makeInbox()
        let stored = try inbox.write(item("mit Datei", target: .note),
                                     copying: [ShareInboxSource(url: try makeSourceFile("b.pdf"), name: "b.pdf", typeIdentifier: "com.adobe.pdf")])
        let file = try #require(stored.files.first)
        #expect(inbox.fileURL(for: file, in: stored) != nil)
        inbox.remove(stored.id)
        #expect(inbox.pending().isEmpty)
        #expect(inbox.fileURL(for: file, in: stored) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inboxDirectory.path).isEmpty)
    }

    @Test func markOffered_increments() throws {
        let inbox = makeInbox()
        let stored = try inbox.write(item("x"))
        inbox.markOffered(stored.id)
        inbox.markOffered(stored.id)
        #expect(inbox.pending().first?.offeredCount == 2)
        inbox.markOffered(UUID())  // unknown ID: nothing happens
        #expect(inbox.pending().count == 1)
    }

    @Test func resetOffers_startsAgain() throws {
        let inbox = makeInbox()
        let stored = try inbox.write(item("x"))
        inbox.markOffered(stored.id)
        inbox.markOffered(stored.id)
        inbox.resetOffers(stored.id)
        #expect(inbox.pending().first?.offeredCount == 0)
    }

    @Test func filesAreCopiedNotMoved() throws {
        let inbox = makeInbox()
        let source = try makeSourceFile("c.png", bytes: 42)
        let stored = try inbox.write(item("Bild", target: .note), copying: [ShareInboxSource(url: source, name: "c.png", typeIdentifier: "public.png")])
        #expect(FileManager.default.fileExists(atPath: source.path))
        let file = try #require(stored.files.first)
        #expect(file.byteCount == 42)
        #expect(file.typeIdentifier == "public.png")
        let copy = try #require(inbox.fileURL(for: file, in: stored))
        #expect(try Data(contentsOf: copy).count == 42)
    }

    @Test func fileNames_areSafeAndUnique() throws {
        let inbox = makeInbox()
        let source = try makeSourceFile("d.txt")
        let stored = try inbox.write(item("Namen"), copying: [
            ShareInboxSource(url: source, name: "../../evil.txt", typeIdentifier: "public.plain-text"),
            ShareInboxSource(url: source, name: "evil.txt", typeIdentifier: "public.plain-text"),
            ShareInboxSource(url: source, name: ".hidden", typeIdentifier: "public.plain-text"),
        ])
        #expect(stored.files.map(\.name) == ["evil.txt", "evil 2.txt", "hidden"])
        #expect(stored.files.allSatisfy { $0.relativePath.hasPrefix(stored.id.uuidString + "/") })
    }

    @Test func unreadableSource_writesNothing() throws {
        let inbox = makeInbox()
        let missing = root.appending(path: "missing.bin")
        #expect(throws: ShareInbox.Failure.unreadableSource) {
            try inbox.write(self.item("kaputt"), copying: [ShareInboxSource(url: missing, name: "missing.bin", typeIdentifier: "public.data")])
        }
        #expect(inbox.pending().isEmpty)
    }

    @Test func inboxFolder_isExcludedFromBackup() throws {
        let inbox = makeInbox()
        try inbox.write(item("x"))
        let values = try inboxDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func dotJsonAndNonUuidFiles_doNotDeleteInboxOrSiblings() throws {
        let currentNow = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        let inbox = ShareInbox(directory: inboxDirectory, now: { currentNow })
        let stored = try inbox.write(item("keep", at: currentNow), copying: [ShareInboxSource(url: try makeSourceFile("keep.txt"), name: "keep.txt", typeIdentifier: "public.plain-text")])
        let siblingFolder = inboxDirectory.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: siblingFolder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: inboxDirectory.appending(path: ".json"))
        try Data("{}".utf8).write(to: inboxDirectory.appending(path: "other.json"))
        let pending = inbox.pending()
        #expect(pending == [stored])
        #expect(!FileManager.default.fileExists(atPath: inboxDirectory.appending(path: ".json").path))
        #expect(!FileManager.default.fileExists(atPath: inboxDirectory.appending(path: "other.json").path))
        #expect(FileManager.default.fileExists(atPath: siblingFolder.path))
    }

    @Test func fileURL_rejectsPathTraversalOutsideItemFolder() throws {
        let inbox = makeInbox()
        let stored = try inbox.write(item("one"), copying: [ShareInboxSource(url: try makeSourceFile("a.txt"), name: "a.txt", typeIdentifier: "public.plain-text")])
        let outside = root.appending(path: "secret.txt")
        try Data("secret".utf8).write(to: outside)
        let evil = ShareInboxFile(name: "secret.txt", relativePath: "../secret.txt", typeIdentifier: "public.plain-text", byteCount: 6)
        #expect(inbox.fileURL(for: evil, in: stored) == nil)
    }
}
