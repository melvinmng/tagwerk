import Foundation
import Testing
@testable import Tagwerk

struct BackupPasswordImportTests {
    @Test func retryKeepsTheFileAndClearsTheField() throws {
        var entry = BackupPasswordImport()
        let file = Data([1, 2, 3])
        entry.select(file)
        #expect(entry.submit() == nil)
        for password in ["typo", "second typo"] {
            entry.password = password
            let submission = entry.submit()
            let attempt = try #require(submission)
            #expect(attempt.file == file)
            #expect(attempt.password == password)
            #expect(entry.password.isEmpty)
            #expect(entry.isChecking)
            entry.password = "duplicate"
            #expect(entry.submit() == nil)
            let acceptedRetry = entry.finish(attempt.id, retry: true)
            #expect(acceptedRetry)
            #expect(entry.password.isEmpty)
            #expect(entry.needsRetry)
        }
        entry.password = "correct"
        let submission = entry.submit()
        let attempt = try #require(submission)
        #expect(attempt.file == file)
        let acceptedResult = entry.finish(attempt.id, retry: false)
        #expect(acceptedResult)
        #expect(entry.file == nil)
        #expect(entry.password.isEmpty)
        #expect(!entry.needsRetry)
    }

    @Test func cancellationDropsInputAndIgnoresLateResults() throws {
        var entry = BackupPasswordImport()
        entry.select(Data([1]))
        entry.password = "typing"
        entry.cancel()
        #expect(entry.password.isEmpty)
        #expect(entry.file == nil)

        entry.select(Data([2]))
        entry.password = "checking"
        let submission = entry.submit()
        let attempt = try #require(submission)
        entry.cancel()
        #expect(entry.file == nil)
        #expect(!entry.isChecking)
        entry.select(Data([3]))
        let acceptedRetry = entry.finish(attempt.id, retry: true)
        #expect(!acceptedRetry)
        let acceptedResult = entry.finish(attempt.id, retry: false)
        #expect(!acceptedResult)
        #expect(entry.file == Data([3]))
        #expect(!entry.needsRetry)
    }
}
