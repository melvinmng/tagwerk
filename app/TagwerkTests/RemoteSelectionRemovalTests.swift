import Foundation
import Testing
@testable import Tagwerk

struct RemoteSelectionRemovalTests {
    @Test func refreshCanChangeMissingIDsWithoutChangingTheCount() {
        var draft = RemoteSelection(active: ["returned", "missing", "newlyMissing", "available"], remembered: nil)
        let confirmed = draft.removalCandidates(state: .loaded, loading: false, availableIDs: ["newlyMissing", "available"])
        #expect(confirmed == ["returned", "missing"])
        let current = draft.removalCandidates(state: .loaded, loading: false, availableIDs: ["returned", "available"])
        draft.remove(confirmedIDs: confirmed, stillMissing: current)
        #expect(draft.active == ["returned", "newlyMissing", "available"])
    }

    @Test func confirmationUsesTheCurrentManualSelection() {
        var draft = RemoteSelection(active: ["first", "second"], remembered: nil)
        let confirmed = draft.removalCandidates(state: .loaded, loading: false, availableIDs: [])
        draft.manual = ["second", "added"]
        let current = draft.removalCandidates(state: .loaded, loading: false, availableIDs: [])
        draft.remove(confirmedIDs: confirmed, stillMissing: current)
        #expect(draft.active == ["added"])
    }

    @Test func unsuccessfulOrUnfinishedRefreshPreservesSelection() {
        let states: [SourceState?] = [nil, .offline(since: Date()), .failed("Network"), .noAccess, .signedOut]
        var draft = RemoteSelection(active: ["missing"], remembered: nil)
        for state in states {
            let current = draft.removalCandidates(state: state, loading: false, availableIDs: [])
            draft.remove(confirmedIDs: ["missing"], stillMissing: current)
            #expect(draft.active == ["missing"])
        }
        #expect(draft.removalCandidates(state: .loaded, loading: true, availableIDs: []).isEmpty)
        #expect(draft.removalCandidates(state: .loaded, loading: false, availableIDs: nil).isEmpty)
    }

    @Test func automaticModeProtectsRememberedSelection() {
        let draft = RemoteSelection(active: nil, remembered: ["remembered"])
        #expect(draft.removalCandidates(state: .loaded, loading: false, availableIDs: []).isEmpty)
    }

    @Test func removingLastConfirmedEntryKeepsExplicitManualMode() {
        var draft = RemoteSelection(active: ["last"], remembered: nil)
        let current = draft.removalCandidates(state: .loaded, loading: false, availableIDs: [])
        draft.remove(confirmedIDs: ["last"], stillMissing: current)
        #expect(draft.active == [])
    }
}
