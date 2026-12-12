import Foundation
import Testing

/// The boundary of the finance area: nothing of it reaches the AI, the search, the intents, the widgets, the share and watch targets
/// or the shared core, and the area writes nothing to the system log. The tests read the source files through `#filePath`, like
/// `ConsentFollowUpTextTests`, so a later change that wires finance data into one of these places fails here.
struct FinanceBoundaryTests {
    /// `.../app/TagwerkTests/<this file>` -> `.../app`
    private static var appRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every `.swift` file below a folder of the app, as (path relative to the app folder, content).
    private static func sources(below folder: String) throws -> [(path: String, text: String)] {
        let root = appRoot.appendingPathComponent(folder)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory)
        try #require(exists && isDirectory.boolValue, "the folder \(folder) is missing; the boundary test would pass without reading anything")
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            result.append((String(url.path.dropFirst(appRoot.path.count + 1)), text))
        }
        return result
    }

    /// The folders that talk to the AI, the system search, Siri and Shortcuts, the widgets, the share extension and the watch, and the
    /// package every target shares. Finance data have no business in any of them.
    private static let foldersWithoutFinance = [
        "Tagwerk/AI", "Tagwerk/Search", "Tagwerk/Intents", "Tagwerk/Widget", "Tagwerk/Watch",
        "TagwerkWidget", "TagwerkShare", "TagwerkWatch", "TagwerkWatchWidget",
        "Packages/TagwerkCore/Sources", "Packages/AIKit/Sources",
    ]

    @Test func aiSearchIntentsAndExtensions_neverMentionFinance() throws {
        var scanned = 0
        for folder in Self.foldersWithoutFinance {
            let files = try Self.sources(below: folder)
            #expect(!files.isEmpty, "no source files found below \(folder)")
            scanned += files.count
            for file in files {
                #expect(!file.text.localizedCaseInsensitiveContains("finance"), "\(file.path) mentions finance")
            }
        }
        #expect(scanned > 50, "the scan read suspiciously few files: \(scanned)")
    }

    /// Amounts and titles must not end up in the system log, so the folder of the area has no logging at all.
    @Test func financeFolder_doesNotLog() throws {
        let files = try Self.sources(below: "Tagwerk/Finance")
        #expect(files.count >= 3, "the finance folder holds fewer files than expected: \(files.count)")
        let forbidden = [#"Logger\("#, #"\bos_log\b"#, #"\bprint\("#, #"\bNSLog\("#, #"\bdebugPrint\("#, #"\bdump\("#, #"import OSLog"#]
        for file in files {
            for pattern in forbidden {
                #expect(file.text.range(of: pattern, options: .regularExpression) == nil, "\(file.path) matches \(pattern)")
            }
        }
    }
}
