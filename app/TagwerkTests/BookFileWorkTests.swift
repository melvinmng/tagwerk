import Testing
@testable import Tagwerk

@MainActor
struct BookFileWorkTests {
    @Test func scanAndDownloadsKeepTheirOwnProgressUntilCancellationFinishes() async throws {
        let work = BookFileWork()
        for owner in [BookFileWork.Operation.scan, .download("first"), .download("second")] {
            let started = AsyncStream<Void>.makeStream()
            let job = try #require(work.start(owner) {
                started.continuation.yield(())
                started.continuation.finish()
                try? await Task.sleep(for: .seconds(60))
            })
            for await _ in started.stream { break }
            #expect(work.operation == owner)
            #expect(work.start(.scan) {} == nil)
            #expect(work.start(.download("third")) {} == nil)
            work.cancel()
            #expect(work.operation == owner)
            await job.value
            #expect(job.isCancelled && work.operation == nil)
        }
    }
}
