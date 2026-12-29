import Foundation
import Testing
@testable import Tagwerk

/// The chips under the field "Zuständig".
struct WaitingPersonSuggestionsTests {
    let anna = UUID()
    let jonas = UUID()

    private func make(recent: [String] = [], friends: [(id: UUID, name: String)] = [], assignees: [String] = [], viewer: String? = nil,
                      query: String = "", limit: Int = WaitingPersonSuggestions.limit,
                      remote: [WaitingPersonSuggestions.Suggestion] = []) -> [WaitingPersonSuggestions.Suggestion] {
        WaitingPersonSuggestions.make(recent: recent, friends: friends, assignees: assignees, viewer: viewer,
                                      query: query, limit: limit, remote: remote)
    }

    @Test func order_recentThenFriendsThenAssignees() {
        let result = make(recent: ["Hr. Brandt", "Lea"], friends: [(anna, "Anna Weber"), (jonas, "Jonas Klein")], assignees: ["mira"])
        #expect(result.map(\.name) == ["Hr. Brandt", "Lea", "Anna Weber", "Jonas Klein", "@mira"])
    }

    @Test func duplicates_caseInsensitive_keepFirst() {
        let result = make(recent: ["lea", "LEA", "Hr. Brandt"], friends: [(anna, "Lea")], assignees: ["lea"])
        #expect(result.map(\.name) == ["lea", "Hr. Brandt"])
    }

    @Test func query_filtersByContainedText() {
        let result = make(recent: ["Hr. Brandt", "Lea"], friends: [(anna, "Anna Weber")], assignees: ["mira"], query: "an")
        #expect(result.map(\.name) == ["Hr. Brandt", "Anna Weber"])
        // A name typed in full is not offered again.
        #expect(make(recent: ["Lea"], query: "lea").isEmpty)
    }

    @Test func limit_isEight() {
        let recent = (1...12).map { "Person \($0)" }
        #expect(make(recent: recent).count == 8)
        #expect(WaitingPersonSuggestions.limit == 8)
        #expect(make(recent: recent, limit: 3).map(\.name) == ["Person 1", "Person 2", "Person 3"])
    }

    @Test func assignees_areLoginsWithAt_withoutTheViewer() {
        let result = make(assignees: ["octo", "mira", "Octo"], viewer: "OCTO")
        #expect(result.map(\.name) == ["@mira"])
    }

    @Test func friend_setsFriendID() {
        let result = make(recent: ["anna weber"], friends: [(anna, "Anna Weber"), (jonas, "Jonas Klein")])
        // A name used before that is also a friend's name keeps the link.
        #expect(result.first { $0.name == "anna weber" }?.friendID == anna)
        #expect(result.first { $0.name == "Jonas Klein" }?.friendID == jonas)
        #expect(make(recent: ["Lea"]).first?.friendID == nil)
    }

    @Test func sharedName_isOfferedOnceWithoutAFriendID() {
        let friends = [(anna, "Anna Weber"), (jonas, " ANNA WEBER ")]
        let expected = [WaitingPersonSuggestions.Suggestion(name: "Anna Weber", friendID: nil)]
        #expect(make(friends: friends) == expected)
        #expect(make(recent: ["Anna Weber"], friends: Array(friends.reversed()), query: "weber", limit: 1) == expected)
    }

    @Test func repeatedRecordsForTheSameFriend_stillIdentifyOnePerson() {
        let result = make(recent: [" Anna Weber "], friends: [(anna, "Anna Weber"), (anna, "ANNA WEBER")])
        #expect(result == [WaitingPersonSuggestions.Suggestion(name: "Anna Weber", friendID: anna)])
    }

    @Test func linkedAccountWithSharedName_isLabeledSeparately() {
        let friends = [(anna, "Anna Weber"), (jonas, "Anna Weber")]
        let linked = WaitingPersonSuggestions.Suggestion(name: "Anna Weber", friendID: jonas, accountLabel: "GitHub · @aweber")
        let result = make(recent: ["Anna Weber"], friends: friends, remote: [linked])
        #expect(result.map(\.label) == ["Anna Weber", "Anna Weber · GitHub · @aweber"])
        #expect(result.map(\.friendID) == [nil, jonas])
        #expect(make(friends: friends, query: "Anna Weber", remote: [linked]) == [linked])
    }

    @Test func indistinguishableLinkedAccounts_doNotChooseOneFriend() {
        let friends = [(anna, "Anna Weber"), (jonas, "Anna Weber")]
        let linked = friends.map { id, name in
            WaitingPersonSuggestions.Suggestion(name: name, friendID: id, accountLabel: "Jira · Anna Weber")
        }
        #expect(make(friends: friends, remote: linked) == [WaitingPersonSuggestions.Suggestion(name: "Anna Weber", friendID: nil)])
    }
}
