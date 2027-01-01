import EventKitUI
import Foundation
import TagwerkTelemetry
import Testing
@testable import Tagwerk

struct TelemetryBoundaryTests {
    @Test @MainActor
    func standardAppCannotStartCollectionWithEitherPermission() throws {
        #expect(AppTelemetry.launch == nil)
        #if targetEnvironment(simulator)
        #expect(AppTelemetry.origin == nil)
        #endif
        let target = try #require(Bundle.main.url(forResource: "TelemetryTarget", withExtension: "plist"))
        let fields = try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: target))
        #expect(fields.isEmpty || Set(fields.keys) == ["host"])
        #expect(Bundle.main.url(forResource: "TelemetryPilot", withExtension: "plist") == nil)
        let client = AppTelemetry.client
        try #require(!client.available)
        client.setActive(true)
        for channel in TelemetryChannel.allCases {
            client.setEnabled(channel, true)
            #expect(client.begin() == nil)
            for outcome in TelemetryOutcome.allCases { client.record(outcome) }
        }
        for lane in [client.usage, client.diagnostics] {
            #expect(!lane.isEnabled)
            #expect(lane.pendingCount == 0)
            #expect(lane.lastReceipt == nil)
        }
    }

    @Test func systemCalendarDeletionsDoNotCountAsSavesOrCancellations() {
        #expect(EKEventEditViewAction.saved.telemetryOutcome == .calendarSystemSaved)
        #expect(EKEventEditViewAction.canceled.telemetryOutcome == .calendarCancelled)
        #expect(EKEventEditViewAction.deleted.telemetryOutcome == nil)
    }

    private var appRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test func bothSearchSurfacesOpenThePrivacyPage() {
        for query in ["Telemetrie", "Nutzungsstatistik", "Fehlerdiagnose", "Widerruf", "Datenschutz"] {
            let hit = SettingsSearchIndex.hits(for: query).first { $0.id == "page.telemetry" }
            #expect(hit?.target.path == [.privacy, .telemetry])
            #expect(SettingsSearchIndex.searchItems(for: query).contains { $0.id == "page.telemetry" })
        }
    }

    @Test func collectionIsRestrictedToReviewedCallSites() throws {
        let allowed: Set<String> = [
            "Tagwerk/AI/AIPlanner.swift",
            "Tagwerk/AI/AssistantButton.swift",
            "Tagwerk/Alarm/WakeViews.swift",
            "Tagwerk/App/PluginHome.swift",
            "Tagwerk/App/RootView.swift",
            "Tagwerk/App/TagwerkApp.swift",
            "Tagwerk/Backup/BackupSettingsView.swift",
            "Tagwerk/Editor/GitHubLabelPicker.swift",
            "Tagwerk/Editor/TaskEditorView.swift",
            "Tagwerk/Focus/FocusAccessoryBar.swift",
            "Tagwerk/Focus/FocusPlanButton.swift",
            "Tagwerk/Focus/FocusStartSheet.swift",
            "Tagwerk/Focus/FocusTimerView.swift",
            "Tagwerk/Jira/JiraInboxView.swift",
            "Tagwerk/Jira/JiraSettingsSection.swift",
            "Tagwerk/Planning/BlockDaySheet.swift",
            "Tagwerk/Planning/CalendarExchange.swift",
            "Tagwerk/Planning/DayGridScreen.swift",
            "Tagwerk/Planning/DayOverrideSheet.swift",
            "Tagwerk/Planning/DayPlanner.swift",
            "Tagwerk/Planning/DayView.swift",
            "Tagwerk/Planning/EntrySheet.swift",
            "Tagwerk/Planning/EventEditSheet.swift",
            "Tagwerk/Planning/EventProbeSheet.swift",
            "Tagwerk/Planning/FollowUpSection.swift",
            "Tagwerk/Planning/MonthView.swift",
            "Tagwerk/Planning/PlanHeader.swift",
            "Tagwerk/Planning/PlanView.swift",
            "Tagwerk/Planning/TravelOverrideView.swift",
            "Tagwerk/Planning/UnplannedDrawer.swift",
            "Tagwerk/Planning/WeekView.swift",
            "Tagwerk/Projects/ProjectBoardView.swift",
            "Tagwerk/Reminders/ReminderSelection.swift",
            "Tagwerk/Search/SearchSheet.swift",
            "Tagwerk/Settings/FocusSettingsView.swift",
            "Tagwerk/Settings/SettingsView.swift",
            "Tagwerk/Settings/SourceSelectionView.swift",
            "Tagwerk/Settings/GitHubSettingsSection.swift",
            "Tagwerk/Setup/SetupView.swift",
            "Tagwerk/Shopping/ShoppingInputBar.swift",
            "Tagwerk/Shopping/ShoppingListView.swift",
            "Tagwerk/Tasks/GitHubInboxView.swift",
            "Tagwerk/Tasks/GitHubPersonalInboxView.swift",
            "Tagwerk/Tasks/NewTaskSheet.swift",
            "Tagwerk/Tasks/TaskListModel.swift",
            "Tagwerk/Tasks/TaskListView.swift",
            "Tagwerk/Telemetry/AppTelemetry.swift",
            "Tagwerk/Telemetry/TelemetrySettingsView.swift",
            "Tagwerk/Waiting/WaitingSheet.swift",
        ]
        let folders = ["Tagwerk", "TagwerkShare", "TagwerkWidget", "TagwerkWatch", "TagwerkWatchWidget", "TagwerkFocusMonitor", "Packages"]
        let taskEntryPoints: Set<String> = [
            "Tagwerk/Tasks/TaskListView.swift",
            "Tagwerk/Projects/ProjectProgressDetailView.swift",
            "Tagwerk/Search/SearchSheet.swift"
        ]
        let editorEntryPoints: Set<String> = [
            "Tagwerk/Tasks/TaskListView.swift",
            "Tagwerk/Search/SearchSheet.swift",
            "Tagwerk/Projects/ProjectTaskEditor.swift",
            "Tagwerk/Tasks/GitHubInboxView.swift",
            "Tagwerk/Tasks/GitHubPersonalInboxView.swift",
        ]
        var projectEditors: Set<String> = []
        var measuredEditors: Set<String> = []
        var measuredTaskForms: Set<String> = []
        var found: Set<String> = []
        for folder in folders {
            let root = appRoot.appendingPathComponent(folder)
            let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))
            for case let file as URL in files where file.pathExtension == "swift" {
                let relative = String(file.path.dropFirst(appRoot.path.count + 1))
                if relative.contains("/Tests/") || relative.hasPrefix("Packages/TagwerkTelemetry/") { continue }
                let source = try String(contentsOf: file, encoding: .utf8)
                if source.contains("ProjectTaskEditor(") { projectEditors.insert(relative) }
                if (source.contains("TaskEditorView(") || source.contains("AppTaskEditorSheet("))
                    && (source.contains("measuresUsage: true") || source.contains(".measureTaskUsage(true)")) {
                    measuredEditors.insert(relative)
                }
                if source.contains("NewTaskSheet(") && source.contains("usageSource:") {
                    measuredTaskForms.insert(relative)
                }
                if source.contains("AppTelemetry") || source.contains("import TagwerkTelemetry") {
                    found.insert(relative)
                }
            }
        }
        #expect(found == allowed)
        #expect(measuredTaskForms == taskEntryPoints)
        #expect(measuredEditors == editorEntryPoints)
        #expect(projectEditors == ["Tagwerk/Projects/ProjectBoardView.swift", "Tagwerk/Projects/ProjectProgressDetailView.swift"])
    }

    @Test func testAndShippingManifestsDescribeTheirActualCollection() throws {
        struct Declaration: Decodable {
            let NSPrivacyCollectedDataType: String
            let NSPrivacyCollectedDataTypeLinked: Bool
            let NSPrivacyCollectedDataTypeTracking: Bool
            let NSPrivacyCollectedDataTypePurposes: [String]
        }
        struct Reason: Decodable, Equatable {
            let NSPrivacyAccessedAPIType: String
            let NSPrivacyAccessedAPITypeReasons: [String]
        }
        struct Manifest: Decodable {
            let NSPrivacyTracking: Bool
            let NSPrivacyCollectedDataTypes: [Declaration]
            let NSPrivacyAccessedAPITypes: [Reason]
        }
        func read(_ url: URL) throws -> Manifest {
            let data = try Data(contentsOf: url)
            return try PropertyListDecoder().decode(Manifest.self, from: data)
        }
        let standard = try read(appRoot.appending(path: "Tagwerk/PrivacyInfo.xcprivacy"))
        let privateTest = try read(appRoot.appending(path: "TelemetryTest/PrivacyInfo.xcprivacy"))
        let resource = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let packaged = try read(resource)
        #expect(!packaged.NSPrivacyTracking)
        #expect(packaged.NSPrivacyCollectedDataTypes.isEmpty)
        #expect(packaged.NSPrivacyAccessedAPITypes == standard.NSPrivacyAccessedAPITypes)
        #expect(!standard.NSPrivacyTracking && !privateTest.NSPrivacyTracking)
        #expect(standard.NSPrivacyCollectedDataTypes.isEmpty)
        #expect(standard.NSPrivacyAccessedAPITypes == privateTest.NSPrivacyAccessedAPITypes)
        let actual = privateTest.NSPrivacyCollectedDataTypes
        let expected = ["ProductInteraction", "PerformanceData", "OtherDiagnosticData", "OtherDataTypes"]
        #expect(Set(actual.map(\.NSPrivacyCollectedDataType)) == Set(expected.map { "NSPrivacyCollectedDataType" + $0 }))
        for item in actual {
            #expect(item.NSPrivacyCollectedDataTypeLinked && !item.NSPrivacyCollectedDataTypeTracking)
            #expect(!item.NSPrivacyCollectedDataTypePurposes.isEmpty)
        }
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
