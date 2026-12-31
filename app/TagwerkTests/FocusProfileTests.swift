import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileTests {
    private func task(_ source: TaskSource, labels: [String]? = nil, completed: Bool = false) -> TaskItem {
        TaskItem(id: TaskID(source: source, rawValue: "example"), title: "Test", notes: nil, due: nil, priority: nil,
                 estimateMinutes: nil, isCompleted: completed, container: TaskContainer(id: "main", name: "Main", colorHex: nil),
                 url: nil, version: "1", editableFields: [],
                 subContainers: [TaskContainer(id: "board", name: "Board", colorHex: nil)], labels: labels)
    }

    @Test func filtersIntersectAcrossGroupsAndRespectSourceScopedProjectMembership() {
        let issue = task(.github, labels: ["Docs", "Review"])
        let ticket = task(.jira, labels: ["docs"])
        let reminder = task(.reminders)
        let closed = task(.github, labels: ["docs"], completed: true)
        var profile = FocusProfile(name: "Read")
        let all = [issue, ticket, reminder, closed]
        #expect(all.filter(profile.matches) == [issue, ticket, reminder])
        profile.sources = [.github, .jira]
        profile.labels = ["docs", "writing"]
        #expect(all.filter(profile.matches) == [issue, ticket])
        profile.projectKeys = ["gitHubProject:board", "gitHubRepository:another"]
        #expect(all.filter(profile.matches) == [issue])
        profile.projectKeys = ["jira:board"]
        #expect(all.filter(profile.matches) == [ticket])
        profile.sources = [.github]
        #expect(all.filter(profile.matches).isEmpty)
        profile.projectKeys = ["gitHubRepository:main"]
        profile.labels = ["not present"]
        #expect(all.filter(profile.matches).isEmpty)
        profile.labels = []
        #expect(all.filter(profile.matches) == [issue])
    }

    @Test func portableCatalogExcludesDeviceKeysAndRoundTripsEdits() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "profiles.json")
        let library = FocusProfileStore(file: file)
        let key = UUID()
        var draft = FocusProfile(name: "  Study  ", timer: .init(workMinutes: 45, isPomodoro: false))
        draft.defaultLoad = .high
        draft.sources = [.github]
        draft.projectKeys = ["gitHubProject:board"]
        draft.labels = ["docs"]
        let first = try library.save(draft, selectionID: key)
        #expect(first.name == "Study" && first.choice == .minutes(45))
        let second = try library.save(FocusProfile(name: "Write"), selectionID: nil)
        draft.name = "Review"
        draft.timer.workMinutes = 500
        let edited = try library.save(draft, selectionID: key)
        #expect(edited.id == first.id && edited.timer.workMinutes == 120)
        let restored = FocusProfileStore(file: file)
        #expect(restored.catalog.profiles == [edited, second])
        #expect(restored.selectionID(for: edited) == key)
        #expect(restored.selectionID(for: first) == nil)

        let data = try JSONEncoder().encode(restored.catalog)
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains(key.uuidString) && !json.contains("selection") && !json.contains("token"))
        let remote = FocusProfileStore()
        try remote.replaceCatalog(JSONDecoder().decode(FocusProfileCatalog.self, from: data))
        #expect(remote.catalog == library.catalog)
        #expect(remote.selectionID(for: edited) == nil)
        try restored.replaceCatalog(remote.catalog)
        #expect(restored.selectionID(for: edited) == key)
        try restored.replaceCatalog(FocusProfileCatalog(profiles: [second]))
        try restored.replaceCatalog(remote.catalog)
        #expect(restored.selectionID(for: edited) == nil)
    }

    @Test func unreadableDeviceReferencesStillAllowStartingFromThePortableCatalog() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let library = FocusProfileStore(file: file)
        let profile = try library.save(FocusProfile(name: "Read"), selectionID: UUID())
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        object["selections"] = "broken"
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let restored = FocusProfileStore(file: file)
        #expect(!restored.unreadable && restored.catalog.profiles == [profile])
        #expect(restored.selectionID(for: profile) == nil)
    }

    @Test func invalidCatalogOrStorageNeverReplacesThePreviousChoice() throws {
        let library = FocusProfileStore()
        let key = UUID()
        let profile = try library.save(FocusProfile(name: "Focus"), selectionID: key)
        #expect(throws: CocoaError.self) { try library.replaceCatalog(.init(profiles: [profile, profile])) }
        #expect(throws: CocoaError.self) { try library.save(FocusProfile(name: "   "), selectionID: nil) }
        #expect(library.catalog.profiles == [profile] && library.selectionID(for: profile) == key)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = Data([0, 1, 2])
        try bytes.write(to: file)
        let damaged = FocusProfileStore(file: file)
        #expect(damaged.unreadable)
        #expect(throws: CocoaError.self) { try damaged.save(profile, selectionID: nil) }
        #expect(try Data(contentsOf: file) == bytes)
    }
}
