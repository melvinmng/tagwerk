import Testing
import TagwerkCore
@testable import Tagwerk

struct ShareShoppingDraftTests {
    private enum SaveError: Error { case unavailable }

    private var fullBatch: [String] {
        (1...ShoppingInputParser.maxItems).map { "Artikel \($0)" }
    }

    @Test func savingWithoutAListPreservesAllSourceLinesAndClosesOnlyOnce() {
        let lines = fullBatch + ["1,5 l Milch", "", "two  cans tomatoes", "0.75 kg Mehl"]
        var draft = ShareShoppingDraft(text: "Original")
        draft.text = lines.joined(separator: "\n")
        #expect(draft.beginAdding(hasList: false) == nil)
        var writes: [[String]] = []
        let saved = draft.save(.forLater) { writes.append($0) }
        #expect(saved && draft.isClosing)
        #expect(draft.processed == 0)
        #expect(!draft.save(.forLater) { writes.append($0) })
        #expect(draft.beginAdding(hasList: true) == nil)
        let discarded = draft.beginDismissal(discarding: true)
        #expect(!discarded)
        #expect(writes == [lines])
    }

    @Test(arguments: ["", "  \n\t", " , ; und \n and "])
    func emptyDraftNeverOverwritesTheInbox(text: String) {
        var draft = ShareShoppingDraft(text: text)
        #expect(!draft.save(.forLater) { _ in Issue.record("Unexpected write") })
        #expect(draft.beginAdding(hasList: true) == nil)
        #expect(draft.canDismiss)
    }

    @Test func correctedFailuresPrecedeTheQueueWithoutReplayingSuccesses() throws {
        var batch = fullBatch
        batch[0] = "2 Milch"
        batch[1] = "3 Milch"
        let tail = ["zwei kg Mehl", "Salz"]
        var draft = ShareShoppingDraft(text: (batch + tail).joined(separator: "\n"))
        let request = draft.beginAdding(hasList: true)
        let items = try #require(request)
        #expect(items.count == batch.count)
        #expect(draft.beginAdding(hasList: true) == nil)
        #expect(!draft.save(.forLater) { _ in Issue.record("Cannot save while adding") })
        let discarded = draft.beginDismissal(discarding: true)
        #expect(!discarded)

        var stored: [String] = []
        let finished = draft.completeAddition(failedIndices: [1], errorMessage: "Failed") { stored = $0 }
        #expect(!finished && draft.processed == batch.count - 1)
        #expect(stored == ["3 Milch"] + tail)
        #expect(draft.text == "3 Milch" && draft.queued == tail)
        draft.text = "1,5 l Hafermilch\nBrot"
        let saved = draft.save(.forLater) { stored = $0 }
        #expect(saved)
        #expect(stored == ["1,5 l Hafermilch", "Brot"] + tail)
    }

    @Test func clearingFailedLinesStillSavesTheQueue() {
        var draft = ShareShoppingDraft(text: (fullBatch + ["Tee"]).joined(separator: "\n"))
        _ = draft.beginAdding(hasList: true)
        _ = draft.completeAddition(failedIndices: [0], errorMessage: "Failed") { _ in }
        draft.text = " , ; "
        var stored: [String] = []
        let saved = draft.save(.forLater) { stored = $0 }
        #expect(saved && stored == ["Tee"])
    }

    @Test func continuingTwiceOnlyRevealsWaitingLines() {
        var draft = ShareShoppingDraft(text: (fullBatch + ["Tee", "Brot"]).joined(separator: "\n"))
        _ = draft.beginAdding(hasList: true)
        _ = draft.completeAddition(failedIndices: [0], errorMessage: "Failed") { _ in }
        draft.text = ""
        draft.revealQueuedLines()
        draft.revealQueuedLines()
        #expect(draft.text == "Tee\nBrot" && draft.queued.isEmpty)
        #expect(!draft.isAdding && draft.errorText == nil)
        #expect(draft.beginAdding(hasList: false) == nil)
        var stored: [String] = []
        let saved = draft.save(.forLater) { stored = $0 }
        #expect(saved && stored == ["Tee", "Brot"])
    }

    @Test func retryingTheCheckpointKeepsTheSheetOpenForMoreCorrections() {
        var draft = ShareShoppingDraft(text: "Kaffee, Tee")
        _ = draft.beginAdding(hasList: true)
        _ = draft.completeAddition(failedIndices: [0, 1], errorMessage: "Missing list") { _ in throw SaveError.unavailable }
        draft.text = "Kaffee und grüner Tee"
        var stored: [String] = []
        let checkpoint = draft.save(.checkpoint) { stored = $0 }
        #expect(checkpoint && draft.canDismiss && draft.processed == 0)
        #expect(stored == ["Kaffee und grüner Tee"])
        draft.text = "Espresso"
        let saved = draft.save(.forLater) { stored = $0 }
        #expect(saved && stored == ["Espresso"])
    }

    @Test func failedCheckpointAndFailedSaveKeepEditsAndAllowRetry() {
        var draft = ShareShoppingDraft(text: (fullBatch + ["Brot"]).joined(separator: "\n"))
        _ = draft.beginAdding(hasList: true)
        let finished = draft.completeAddition(failedIndices: [0], errorMessage: "Failed") { _ in throw SaveError.unavailable }
        #expect(!finished && draft.failedSave == .checkpoint)
        draft.text = "Tee"
        let saved = draft.save(.forLater) { _ in throw SaveError.unavailable }
        #expect(!saved && draft.failedSave == .forLater)
        #expect(!draft.canDismiss && !draft.isBusy)
        let dismissed = draft.beginDismissal()
        #expect(!dismissed)
        #expect(draft.text == "Tee" && draft.queued == ["Brot"])
        draft.text = "Grüner Tee"
        var stored: [String] = []
        let retried = draft.save(.forLater) { stored = $0 }
        #expect(retried && draft.isClosing && draft.failedSave == nil)
        #expect(stored == ["Grüner Tee", "Brot"])
    }

    @Test func successfulBatchesAdvanceAndOnlyTheLastOneFinishes() throws {
        var draft = ShareShoppingDraft(text: (fullBatch + ["Tee"]).joined(separator: "\n"))
        _ = draft.beginAdding(hasList: true)
        var writes: [[String]] = []
        let finished = draft.completeAddition(failedIndices: [], errorMessage: nil) { writes.append($0) }
        #expect(!finished && draft.canDismiss)
        let request = draft.beginAdding(hasList: true)
        let last = try #require(request)
        #expect(last.map(\.name) == ["Tee"])
        let done = draft.completeAddition(failedIndices: [], errorMessage: nil) { writes.append($0) }
        #expect(done && draft.isClosing)
        #expect(draft.beginAdding(hasList: true) == nil)
        #expect(writes == [["Tee"]])
    }
}
