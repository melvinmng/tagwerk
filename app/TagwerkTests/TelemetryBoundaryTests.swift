import Foundation
import Testing
@testable import Tagwerk

struct TelemetryBoundaryTests {
    @Test func bothSearchSurfacesOpenThePrivacyPage() {
        for query in ["Telemetrie", "Nutzungsstatistik", "Fehlerdiagnose", "Widerruf", "Datenschutz"] {
            let hit = SettingsSearchIndex.hits(for: query).first { $0.id == "page.telemetry" }
            #expect(hit?.target.path == [.privacy, .telemetry])
            #expect(SettingsSearchIndex.searchItems(for: query).contains { $0.id == "page.telemetry" })
        }
    }

    @Test func collectionIsRestrictedToReviewedCallSites() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Tagwerk", directoryHint: .isDirectory)
        let allowed: Set<String> = [
            "AI/AIPlanner.swift", "App/TagwerkApp.swift", "Planning/DayPlanner.swift", "Planning/EventEditSheet.swift",
            "Tasks/TaskListModel.swift", "Tasks/NewTaskSheet.swift", "Telemetry/AppTelemetry.swift",
            "Telemetry/TelemetrySettingsView.swift"
        ]
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var found: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            if source.contains("AppTelemetry") || source.contains("import TagwerkTelemetry") {
                found.insert(String(file.path.dropFirst(root.path.count + 1)))
            }
        }
        #expect(found == allowed)
    }

    @Test @MainActor
    func localInspectionRequiresAnExplicitRequestAndDoesNotPersistNewRuns() throws {
        let name = "telemetry-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let local = PlanningDiagnostics(defaults: defaults)
        let run = PlanningRunLog(date: .now, scope: "day", tasksSent: 1, omitted: 0, freeMinutes: 45,
                                 inputCharacters: 80, model: "test", seconds: 1, retried: false, blocks: 1,
                                 assignments: 0, moves: 0, dayChanges: 0, addedP1: 0, violations: [:], overbookedBefore: 0)
        #expect(local.begin() == nil)
        local.requestNext()
        let first = try #require(local.begin())
        #expect(local.begin() == nil)
        local.finish(first, run: run)
        #expect(local.runs == [run])
        #expect(defaults.data(forKey: PlanningDiagnostics.key) == nil)
        local.requestNext()
        let late = try #require(local.begin())
        local.endSession()
        local.finish(late, run: run)
        #expect(local.runs.isEmpty)
        defaults.set(try JSONEncoder().encode([run]), forKey: PlanningDiagnostics.key)
        #expect(local.runs.first?.id == run.id)
        local.clear()
        #expect(local.runs.isEmpty)
    }
}
