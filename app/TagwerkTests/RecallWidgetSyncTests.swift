import Foundation
import Observation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct RecallWidgetSyncTests {
    @MainActor
    @Observable
    fileprivate final class Source {
        var enabled = false
        var library = RecallLibrary()
        var readable = true
        @ObservationIgnored var reads = 0

        func cards() throws -> [RecallCard] {
            reads += 1
            guard readable else { throw CocoaError(.fileReadUnknown) }
            return library.cards
        }
    }

    @Test func consentActivityReadFailureAndRevocation() async throws {
        let suite = "test.recall.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = ControlState(defaults: defaults)
        let source = Source()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let today = PlanDay(date: now, calendar: .tagwerk)
        var reloads: [String] = []
        let widget = RecallWidgetSync(state: state, canShare: { source.enabled }, visibleCards: source.cards,
                                      now: { now }, reload: { reloads.append($0) })
        func count() -> Int? { state.recallSnapshot?.count(at: now, calendar: .tagwerk) }
        widget.setEnabled(true)
        #expect(!widget.isAllowed)
        source.enabled = true
        let deck = try source.library.addDeck(name: "Planets")
        let card = try source.library.addCard(deckID: deck, front: "Red", back: "Mars")
        #expect(widget.refresh() == nil)
        #expect(source.reads == 0 && reloads.isEmpty)
        widget.setEnabled(true)
        #expect(count() == 1)
        #expect(widget.refresh() == 1)
        #expect(reloads == [RecallWidgetSnapshot.kind])

        try source.library.review(cardID: card, event: RecallReview(day: today, rating: .easy))
        await waitUntil { count() == 0 }
        #expect(count() == 0)
        #expect(reloads.count == 2)
        source.readable = false
        await waitUntil { state.recallSnapshot == nil }
        #expect(state.recallSnapshot == nil && state.allowsRecallWidget)
        source.readable = true
        await waitUntil { count() == 0 }
        #expect(count() == 0)

        // A queued observation must not resurrect the counts after synchronous revocation.
        try source.library.addCard(deckID: deck, front: "Blue", back: "Neptune")
        widget.setEnabled(false)
        #expect(!state.allowsRecallWidget && state.recallSnapshot == nil)
        await Task.yield()
        #expect(state.recallSnapshot == nil)
        widget.setEnabled(true)
        #expect(count() == 1)
        source.enabled = false
        await waitUntil { !state.allowsRecallWidget }
        #expect(!state.allowsRecallWidget && state.recallSnapshot == nil)
        source.enabled = true
        #expect(widget.refresh() == nil)
        #expect(!widget.isAllowed)
    }

    @Test func coldStartWithDisabledModuleDiscardsPreviouslyAllowedSnapshot() throws {
        let suite = "test.recall.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = ControlState(defaults: defaults)
        let old = RecallWidgetSnapshot(visibleCards: [], now: .now, calendar: .tagwerk)
        state.writeRecallWidget(allowed: true, snapshot: old)
        var reloads: [String] = []
        let widget = RecallWidgetSync(state: state, canShare: { false }, visibleCards: {
            Issue.record("Read with a disabled module")
            return []
        }, now: Date.init, reload: { reloads.append($0) })
        #expect(!widget.isAllowed && !state.allowsRecallWidget)
        #expect(state.recallSnapshot == nil)
        #expect(defaults.object(forKey: ControlState.recallSnapshotKey) == nil)
        #expect(reloads == [RecallWidgetSnapshot.kind])
    }

    @Test func missingGroupNeverEnablesOrReadsCards() {
        let widget = RecallWidgetSync(state: nil, canShare: { true }, visibleCards: {
            Issue.record("Read without an App Group")
            return []
        }, now: Date.init, reload: { _ in Issue.record("Reload without an App Group") })
        widget.setEnabled(true)
        #expect(!widget.isAllowed)
        #expect(widget.refresh() == nil)
    }
}
