import Foundation
import Testing
@testable import Tagwerk

struct GitHubPersonalInboxTests {
    private typealias Placeholder = GitHubPersonalInboxPlaceholder

    @Test func onlyAnActiveInitialLoadNeedsAnOverlay() {
        #expect(Placeholder(state: nil, loading: false, refreshing: false, hasMatches: false, hasWarning: false) == .none)
        #expect(Placeholder(state: nil, loading: true, refreshing: false, hasMatches: false, hasWarning: false) == .initialLoading)
        #expect(Placeholder(state: nil, loading: true, refreshing: true, hasMatches: false, hasWarning: false) == .none)
    }

    @Test func refreshPreservesTheLastResultWithZeroOrOneIssue() {
        for refreshing in [false, true] {
            let empty = Placeholder(state: .loaded, loading: true, refreshing: refreshing, hasMatches: false, hasWarning: false)
            let populated = Placeholder(state: .loaded, loading: true, refreshing: refreshing, hasMatches: true, hasWarning: false)
            #expect(empty == .empty)
            #expect(populated == .none)
        }
        #expect(Placeholder(state: .loaded, loading: false, refreshing: false, hasMatches: false, hasWarning: false) == .empty)
        #expect(Placeholder(state: .loaded, loading: false, refreshing: false, hasMatches: true, hasWarning: false) == .none)
    }

    @Test func plannedFilterExplainsOnlyHiddenMatchesFromAValidSnapshot() {
        #expect(Placeholder(state: .loaded, loading: false, refreshing: false,
                            hasMatches: false, hasWarning: false, excludesUnplanned: true) == .noPlannedMatches)
        #expect(Placeholder(state: .loaded, loading: false, refreshing: false,
                            hasMatches: true, hasWarning: false, excludesUnplanned: true) == .none)
        #expect(Placeholder(state: .loaded, loading: false, refreshing: false,
                            hasMatches: false, hasWarning: true, excludesUnplanned: true) == .none)
        for state: SourceState in [.offline(since: .distantPast), .failed("Unavailable"), .noAccess, .signedOut] {
            #expect(Placeholder(state: state, loading: false, refreshing: false,
                                hasMatches: false, hasWarning: false, excludesUnplanned: true) == .none)
        }
    }

    @Test func warningsNeverCompeteWithLoadingOrEmptyMessages() {
        let states: [SourceState] = [.offline(since: .distantPast), .failed("Unavailable"), .noAccess, .signedOut, .loaded]
        for state in states {
            for loading in [false, true] {
                #expect(Placeholder(state: state, loading: loading, refreshing: false,
                                    hasMatches: false, hasWarning: true) == .none)
            }
        }
        #expect(Placeholder(state: .offline(since: .distantPast), loading: true, refreshing: true,
                            hasMatches: true, hasWarning: true) == .none)
    }
}
