import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct RecallWidgetStateTests {
    @Test func permissionIsExplicitAndRemovalSurvivesReopening() throws {
        let suite = "test.recall.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = ControlState(defaults: defaults)
        let snapshot = RecallWidgetSnapshot(visibleCards: [], now: .now, calendar: Calendar(identifier: .gregorian))
        #expect(!state.allowsRecallWidget)
        defaults.set(try JSONEncoder().encode(snapshot), forKey: ControlState.recallSnapshotKey)
        #expect(state.recallSnapshot == nil)
        #expect(state.writeRecallWidget(allowed: false, snapshot: snapshot))
        #expect(defaults.object(forKey: ControlState.recallSnapshotKey) == nil)
        #expect(state.writeRecallWidget(allowed: true, snapshot: snapshot))
        #expect(state.recallSnapshot == snapshot)
        #expect(!state.writeRecallWidget(allowed: true, snapshot: snapshot))
        #expect(state.writeRecallWidget(allowed: true, snapshot: nil))
        #expect(state.allowsRecallWidget && state.recallSnapshot == nil)
        defaults.set("corrupt", forKey: ControlState.recallSnapshotKey)
        #expect(state.recallSnapshot == nil)
        #expect(state.writeRecallWidget(allowed: false, snapshot: snapshot))
        let reopened = ControlState(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(!reopened.allowsRecallWidget)
        #expect(reopened.recallSnapshot == nil)
        #expect(defaults.object(forKey: ControlState.recallSnapshotKey) == nil)
        #expect(defaults.object(forKey: ControlState.recallConsentKey) == nil)
    }
}
