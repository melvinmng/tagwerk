import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct AutomaticBackupStoreTests {
    @Test(arguments: ["json", "tagwerk"])
    func cleanupProtectsFoldersAndLinksAfterClockRollback(fileExtension: String) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: folder) }
        let store = AutomaticBackupStore(folder: folder)
        let directory = folder.appendingPathComponent("Tagwerk-Sicherung-2020-01-01-0800.\(fileExtension)")
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let target = directory.appendingPathComponent("keep.txt")
        let content = Data("keep".utf8)
        try content.write(to: target)
        let link = folder.appendingPathComponent("Tagwerk-Sicherung-2020-01-02-0800.\(fileExtension)")
        let dangling = folder.appendingPathComponent("Tagwerk-Sicherung-2040-01-03-0800.\(fileExtension)")
        let hardLink = folder.appendingPathComponent("Tagwerk-Sicherung-2020-01-04-0800.\(fileExtension)")
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        try manager.createSymbolicLink(atPath: dangling.path, withDestinationPath: "missing")
        try manager.linkItem(at: target, to: hardLink)
        let future = (1...8).map { "Tagwerk-Sicherung-2030-01-0\($0)-0800.\(fileExtension)" }
        for name in future { try content.write(to: folder.appendingPathComponent(name)) }

        for entry in [directory, link, dangling, hardLink] {
            #expect(throws: CocoaError.self) { try store.write(Data(), named: entry.lastPathComponent) }
            #expect(try store.summary().count == 8)
        }
        let current = "Tagwerk-Sicherung-2026-01-01-0800.\(fileExtension)"
        try store.write(Data([1]), named: current)
        try store.write(Data([2]), named: current)
        #expect(try Data(contentsOf: folder.appendingPathComponent(current)) == Data([2]))
        let summary = try store.summary()
        #expect(summary.count == 7 && summary.bytes == 6 * content.count + 1)
        let expected = Array(future.suffix(6)) + [current, directory.lastPathComponent, link.lastPathComponent,
                                                  dangling.lastPathComponent, hardLink.lastPathComponent]
        #expect(try Set(manager.contentsOfDirectory(atPath: folder.path)) == Set(expected))
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try manager.destinationOfSymbolicLink(atPath: dangling.path) == "missing")
        #expect(try Data(contentsOf: target) == content)
        #expect(try Data(contentsOf: hardLink) == content)
    }
}
