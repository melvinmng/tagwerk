import Testing
@testable import Tagwerk

@MainActor
struct MealPhotoSelectionTests {
    /// Hold a transfer open even after cancellation, as a photo provider may do.
    private func pending(_ selection: MealPhotoSelection<String>) async -> (Task<Void, Never>, CheckedContinuation<String?, Never>) {
        let started = AsyncStream<CheckedContinuation<String?, Never>>.makeStream()
        let task = selection.load {
            await withCheckedContinuation { answer in
                started.continuation.yield(answer)
                started.continuation.finish()
            }
        }
        for await answer in started.stream { return (task, answer) }
        preconditionFailure("Transfer ended before it started")
    }

    @Test func lateFailureCannotEndNewerTransfer() async {
        let selection = MealPhotoSelection<String>()
        let (first, oldAnswer) = await pending(selection)
        let (second, newAnswer) = await pending(selection)
        oldAnswer.resume(returning: nil)
        await first.value
        if case .loading = selection.state {} else {
            Issue.record("The newer selection should still be loading")
        }
        selection.remove()
        #expect(second.isCancelled)
        newAnswer.resume(returning: "removed")
        await second.value
        #expect(selection.photo == nil)
    }

    @Test func latePhotoCannotReplaceLatestSelection() async {
        let selection = MealPhotoSelection<String>()
        let (first, answer) = await pending(selection)
        await selection.load { "second" }.value
        #expect(first.isCancelled)
        answer.resume(returning: "first")
        await first.value
        #expect(selection.photo == "second")
        #expect(selection.canEstimate(hasText: false))
    }

    @Test func removalCancelsLoadingAndRestoresTextOnlyInput() async {
        let selection = MealPhotoSelection<String>()
        await selection.load { "old" }.value
        let (loading, answer) = await pending(selection)
        #expect(selection.photo == nil)
        #expect(!selection.canEstimate(hasText: true))
        selection.remove()
        #expect(loading.isCancelled)
        answer.resume(returning: "removed")
        await loading.value
        #expect(selection.photo == nil)
        #expect(selection.canEstimate(hasText: true))
        #expect(!selection.canEstimate(hasText: false))
    }

    @Test func failedReplacementRequiresRetryOrExplicitRemoval() async {
        struct TransferError: Error {}
        let selection = MealPhotoSelection<String>()
        await selection.load { "old" }.value
        await selection.load { throw TransferError() }.value
        #expect(selection.photo == nil)
        #expect(!selection.canEstimate(hasText: true))
        await selection.load { nil }.value
        guard case .failed = selection.state else {
            Issue.record("Missing image data should show a failure")
            return
        }
        #expect(!selection.canEstimate(hasText: false))
        await selection.load { "retry" }.value
        #expect(selection.photo == "retry")
        #expect(selection.canEstimate(hasText: false))
    }
}
