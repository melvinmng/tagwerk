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
}
