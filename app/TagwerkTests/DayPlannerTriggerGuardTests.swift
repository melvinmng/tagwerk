import Foundation
import Testing

/// The rule-based day planner runs only on a tap (day planner design §6.1, acceptance test AT-14). `DayPlanner.propose` and
/// `DayPlanner.recompute` need a `UserTap`, which only `DayPlanBar.swift` can make; these tests read the sources and fail when anything
/// else calls the planner: a view appearing, a notification, a background task, an intent, a tool of the assistant, a widget.
struct DayPlannerTriggerGuardTests {
    /// The folder `app/` of the repository.
    private static var appRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every Swift file of the app and its extensions, but not the test targets (they have no finger and use `simulatedForTests`).
    private static func sources() throws -> [(path: String, text: String)] {
        let root = appRoot
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let relative = String(url.path.dropFirst(root.path.count + 1))
            let top = relative.split(separator: "/").first.map(String.init) ?? ""
            guard !top.hasSuffix("Tests"), !relative.contains("/.build/"), !relative.contains("/Tests/") else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            result.append((relative, text))
        }
        return result
    }

    /// The files whose text matches `pattern`.
    private static func files(matching pattern: String) throws -> [String] {
        let expression = try NSRegularExpression(pattern: pattern)
        return try sources().filter { source in
            expression.firstMatch(in: source.text, range: NSRange(source.text.startIndex..., in: source.text)) != nil
        }.map(\.path).sorted()
    }

    @Test func sourcesAreFound() throws {
        let sources = try Self.sources()
        #expect(sources.contains { $0.path == "Tagwerk/Planning/DayPlanBar.swift" })
        #expect(sources.contains { $0.path == "Tagwerk/Planning/DayPlanner.swift" })
    }

    @Test func onlyTheBarCallsProposeAndRecompute() throws {
        let callers = try Self.files(matching: #"\.(propose|recompute)\(day:"#)
        #expect(callers == ["Tagwerk/Planning/DayPlanBar.swift"], "unexpected callers of the planner: \(callers)")
    }

    @Test func onlyTheBarMakesAUserTap() throws {
        let makers = try Self.files(matching: #"\bUserTap\(\)"#)
        #expect(makers == ["Tagwerk/Planning/DayPlanBar.swift"], "unexpected places that make a UserTap: \(makers)")
    }

    @Test func theTestHelperIsOnlyDefinedNeverUsedInTheApp() throws {
        let users = try Self.files(matching: #"simulatedForTests"#)
        #expect(users == ["Tagwerk/Planning/DayPlanBar.swift"], "the test helper of UserTap is used in the app: \(users)")
    }

    @Test func onlyTheDayPlannerRunsThePlanningFunction() throws {
        // The free function of TagwerkCore: not a method (`AIPlanner.planDay(`, `planning.planDay(for:`) and not a declaration.
        let callers = try Self.files(matching: #"(?<!func )(?<![.\w])planDay\((?!for:|_ )"#).filter { $0.hasPrefix("Tagwerk/") }
        #expect(callers == ["Tagwerk/Planning/DayPlanner.swift"], "unexpected callers of planDay: \(callers)")
    }

    @Test func backgroundWorkIntentsToolsAndWidgetsNeverTouchThePlanner() throws {
        let forbidden = #"\b(dayPlanner|DayPlanner|DayPlanBar|UserTap)\b"#
        let expression = try NSRegularExpression(pattern: forbidden)
        let guarded = ["Tagwerk/Notifications/", "Tagwerk/Intents/", "Tagwerk/AI/AppTools", "TagwerkWidget/", "TagwerkWatch", "TagwerkShare/"]
        for source in try Self.sources() where guarded.contains(where: { source.path.hasPrefix($0) }) {
            let hit = expression.firstMatch(in: source.text, range: NSRange(source.text.startIndex..., in: source.text)) != nil
            #expect(!hit, "\(source.path) refers to the day planner")
        }
    }
}
