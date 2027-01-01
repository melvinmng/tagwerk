import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
private final class ProfileControlReloader: ControlReloading {
    var kinds: [String] = []
    func reloadControls(ofKind kind: String) { kinds.append(kind) }
}

@MainActor
struct FocusProfilePreferenceTests {
    private let first = FocusProfile(name: "Read")
    private let second = FocusProfile(name: "Write")
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)

    @Test func controlChangesAreIdempotentAndStaleOffDoesNotClearAnotherProfile() throws {
        let library = FocusProfileStore()
        try library.replaceCatalog(.init(profiles: [first, second]))
        try library.select(.control(first.id, enabled: true))
        try library.select(.control(first.id, enabled: true))
        #expect(library.preferred == first)
        try library.select(.control(second.id, enabled: true))
        try library.select(.control(first.id, enabled: false))
        try library.select(.control(UUID(), enabled: true))
        try library.select(.focusFilter(UUID()))
        #expect(library.preferred == second)
        try library.select(.control(second.id, enabled: false))
        #expect(library.preferred == nil)
    }

    @Test func filterRestoresDeviceDefaultAndRepeatedDeliveryRespectsExplicitChangesAcrossLaunches() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let library = FocusProfileStore(file: file)
        try library.replaceCatalog(.init(profiles: [first, second]))
        let original = library.catalog
        try library.select(.manual(first.id))
        try library.select(.focusFilter(second.id))
        #expect(library.preferred == second && library.usesFocusFilter)
        let reopened = FocusProfileStore(file: file)
        try reopened.select(.focusFilter(nil))
        #expect(reopened.preferred == first && !reopened.usesFocusFilter)
        try reopened.select(.focusFilter(second.id))
        try reopened.select(.control(second.id, enabled: false))
        let afterOverride = FocusProfileStore(file: file)
        try afterOverride.select(.focusFilter(second.id))
        #expect(afterOverride.preferred == nil && !afterOverride.usesFocusFilter)
        try afterOverride.select(.focusFilter(first.id))
        #expect(afterOverride.preferred == first && afterOverride.usesFocusFilter)
        try afterOverride.select(.manual(second.id))
        try afterOverride.select(.focusFilter(first.id))
        try afterOverride.select(.focusFilter(nil))
        #expect(afterOverride.preferred == second)
        #expect(afterOverride.catalog == original)
        let otherDevice = FocusProfileStore()
        try otherDevice.replaceCatalog(afterOverride.catalog)
        #expect(otherDevice.preferred == nil && !otherDevice.usesFocusFilter)
    }

    @Test func legacyIndexAndMalformedPreferencesDoNotActivateAProfileOrLoseLocalSettings() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let library = FocusProfileStore(file: file)
        let key = UUID()
        try library.save(first, selectionID: key)
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        for preference in [nil, "invalid"] as [String?] {
            object["preference"] = preference
            try JSONSerialization.data(withJSONObject: object).write(to: file)
            let restored = FocusProfileStore(file: file)
            #expect(restored.preferred == nil && !restored.unreadable)
            #expect(restored.selectionID(for: first) == key)
        }
    }

    @Test func groupHoldsOnlyIdentitiesNamesAndSelectionAndReloadsOnlyForVisibleChanges() throws {
        let suite = "test.focus.profiles.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = ControlState(defaults: defaults)
        let reloader = ProfileControlReloader()
        let library = FocusProfileStore()
        var profile = first
        profile.labels = ["Private"]
        profile.sources = [.github]
        profile.defaultLoad = .high
        try library.save(profile, selectionID: UUID())
        library.connectControls(state: state, reloader: reloader)
        try library.select(.control(profile.id, enabled: true))
        profile.timer.workMinutes = 40
        try library.save(profile, selectionID: UUID())
        #expect(library.preferred == profile)
        let data = try #require(defaults.data(forKey: ControlState.focusProfilesKey))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(root.keys) == ["profiles", "selectedID"])
        let rows = try #require(root["profiles"] as? [[String: String]])
        #expect(rows == [["id": first.id.uuidString, "name": first.name]])
        #expect(root["selectedID"] as? String == first.id.uuidString)
        #expect(reloader.kinds == [ControlKind.focusProfile, ControlKind.focusProfile])
        profile.name = "Review"
        try library.save(profile, selectionID: nil)
        #expect(state.focusProfiles().profiles.first?.name == "Review")
        try library.replaceCatalog(.init())
        #expect(defaults.object(forKey: ControlState.focusProfilesKey) == nil)
        #expect(reloader.kinds.count == 4)
        try library.replaceCatalog(.init(profiles: [profile]))
        #expect(library.preferred == nil && state.focusProfiles().selectedID == nil)
    }

    @Test func damagedCacheOrFailedCommitCannotReplaceThePrivateSelection() throws {
        let suite = "test.focus.profiles.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = ControlState(defaults: defaults)
        let row = ControlFocusProfile(id: first.id, name: first.name)
        for snapshot in [ControlFocusProfiles(profiles: [row, row]), .init(profiles: [row], selectedID: UUID())] {
            defaults.set(try JSONEncoder().encode(snapshot), forKey: ControlState.focusProfilesKey)
            #expect(state.focusProfiles() == .init())
        }
        defaults.set(Data([0]), forKey: ControlState.focusProfilesKey)
        #expect(state.focusProfiles() == .init())
        defer { try? FileManager.default.removeItem(at: file) }
        let library = FocusProfileStore(file: file)
        try library.replaceCatalog(.init(profiles: [first, second]))
        try library.select(.manual(first.id))
        library.connectControls(state: state, reloader: nil)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: CocoaError.self) { try library.select(.focusFilter(second.id)) }
        #expect(library.preferred == first && state.focusProfiles().selectedID == first.id)
    }
}
