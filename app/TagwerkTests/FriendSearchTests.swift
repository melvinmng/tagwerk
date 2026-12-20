import AIKit
import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Friends in the search of the app: found by name, shown with their circle, opened on their own page, and never part of what the
/// assistant's search tool reads. All names are invented.
@MainActor
struct FriendSearchTests {
    let environment: AppEnvironment

    init() throws {
        environment = try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                                         notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                         reminderStore: InMemoryReminderStore(lists: [], records: []))
        environment.settings.setupCompleted = true
    }

    private func friendHits(_ model: SearchModel) -> [FriendSearchItem] {
        model.results.sections.flatMap(\.rows).compactMap { row in
            if case .friend(let item, _) = row { item } else { nil }
        }
    }

    @Test func source_listsFriendsAlphabeticallyWithTheirCircle() throws {
        let store = environment.friendsStore
        _ = try #require(store.addFriend(givenName: "Tim", familyName: "Krüger", circle: .friends))
        _ = try #require(store.addFriend(givenName: "Jonas", familyName: "Weber", circle: .close))
        _ = try #require(store.addFriend(givenName: "Opa Karl", circle: .acquaintances))
        let items = AppEnvironment.searchFriendsSource(store: store)()
        // By the name as the lamp sorts it: family name first ("Krüger Tim", "Opa Karl", "Weber Jonas").
        #expect(items.map(\.name) == ["Tim Krüger", "Opa Karl", "Jonas Weber"])
        let jonas = try #require(items.first { $0.name == "Jonas Weber" })
        #expect(jonas.detail == FriendText.circleName(.close))
    }

    @Test func appSearch_findsAFriendByNameUnderAll() async throws {
        let friend = try #require(environment.friendsStore.addFriend(givenName: "Zebulon", familyName: "Quast", circle: .friends))
        let model = environment.makeSearchModel()
        model.text = "zebulon"
        #expect(friendHits(model).map(\.id) == [friend.id])
        model.filter = .tasks
        #expect(friendHits(model).isEmpty)
        model.filter = .events
        #expect(friendHits(model).isEmpty)
    }

    @Test func appSearch_doesNotFindAFriendByTheNote() async throws {
        let friend = try #require(environment.friendsStore.addFriend(givenName: "Zebulon", circle: .friends))
        environment.friendsStore.setNote(friend.id, "Allergisch gegen Haselnuss")
        environment.friendsStore.logContact(friendID: friend.id, day: environment.friendsStore.today, kind: .met, note: "Haselnusskuchen gebacken")
        let model = environment.makeSearchModel()
        model.text = "haselnuss"
        #expect(friendHits(model).isEmpty)
    }

    @Test func openFriend_showsTheListWithThePersonOnTop() throws {
        let friend = try #require(environment.friendsStore.addFriend(givenName: "Zebulon", circle: .friends))
        environment.openFriend(friend.id)
        #expect(environment.pluginPath == [.friends, .friend(friend.id)])
        #expect(environment.requestedTab == 4)
    }

    @Test func assistantSearch_neverReceivesFriends() async throws {
        let friend = try #require(environment.friendsStore.addFriend(givenName: "Zebulon", familyName: "Quast", circle: .friends))
        environment.friendsStore.setNote(friend.id, "Allergisch gegen Haselnuss")
        // Without the filter and with notes allowed: the assistant reads everything its search tool may read.
        environment.settings.noteAssistantConsent = true
        let arguments = #"{"query":"zebulon","kind":"all","include_completed":true,"from":null,"to":null,"github_online":false}"#
        let output = await environment.assistant.tools.run(ToolCall(id: "c", name: "search", arguments: Data(arguments.utf8)))
        #expect(!output.localizedCaseInsensitiveContains("zebulon"), "the assistant's search found a friend: \(output)")
        #expect(!output.localizedCaseInsensitiveContains("quast"))
        let byNote = await environment.assistant.tools.run(ToolCall(id: "c2", name: "search", arguments: Data(
            #"{"query":"haselnuss","kind":"all","include_completed":true,"from":null,"to":null,"github_online":false}"#.utf8)))
        #expect(!byNote.localizedCaseInsensitiveContains("zebulon") && !byNote.localizedCaseInsensitiveContains("haselnuss"))
    }
}
