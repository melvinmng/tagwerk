import AppIntents
import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The action "Freund gesehen" of the Shortcuts app: what it writes, what it answers, and which people it offers. All names are
/// invented.
@MainActor
struct FriendIntentTests {
    let services: IntentServices
    let store: FriendsStore

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(),
                                             snapshotWriter: WidgetSnapshotWriter(
                                                 directory: FileManager.default.temporaryDirectory.appending(path: "friend-intents-\(UUID().uuidString)"),
                                                 reload: {}),
                                             focusNotificationCenter: FakeFocusNotificationCenter())
        environment.settings.setupCompleted = true
        services = IntentServices(environment: environment)
        store = environment.friendsStore
    }

    @discardableResult
    private func add(_ given: String, _ family: String = "", paused: Bool = false) throws -> FriendRecord {
        let friend = try #require(store.addFriend(givenName: given, familyName: family, circle: .friends))
        if paused { store.setPaused(friend.id, true) }
        return friend
    }

    private func entries(of friend: FriendRecord) -> [FriendContactRecord] {
        store.contacts(of: friend.id).filter { $0.dayKey == NoteDayKey.string(store.today) }
    }

    @Test func logFriendContact_logsMeetingForTodayWithSourceSiri() throws {
        let jonas = try add("Jonas", "Weber")
        let reply = services.logFriendContact(id: jonas.id, kind: .met)
        #expect(String(localized: reply) == "Treffen mit Jonas Weber für heute festgehalten.")
        let written = try #require(entries(of: jonas).first)
        #expect(written.kind == .met && written.source == .siri)
        #expect(written.note.isEmpty)
    }

    @Test func logFriendContact_callAndMessage_writeTheirKindsAndSayWhich() throws {
        let jonas = try add("Jonas")
        #expect(String(localized: services.logFriendContact(id: jonas.id, kind: .called)) == "Telefonat mit Jonas für heute festgehalten.")
        #expect(String(localized: services.logFriendContact(id: jonas.id, kind: .wrote)) == "Nachricht an Jonas für heute festgehalten.")
        #expect(Set(entries(of: jonas).map(\.kind)) == [.called, .wrote])
    }

    @Test func logFriendContact_unknownFriend_answersPolitely() {
        let reply = services.logFriendContact(id: UUID(), kind: .met)
        #expect(String(localized: reply) == "Diese Person gibt es nicht mehr.")
        #expect(store.friends().isEmpty)
    }

    @Test func logFriendContact_twiceToday_saysAlreadyLogged() throws {
        let jonas = try add("Jonas")
        _ = services.logFriendContact(id: jonas.id, kind: .met)
        let reply = services.logFriendContact(id: jonas.id, kind: .met)
        #expect(String(localized: reply) == "Bei Jonas steht heute schon ein solcher Eintrag.")
        #expect(entries(of: jonas).count == 1)
    }

    @Test func logFriendContact_endsALaterSnooze() throws {
        let jonas = try add("Jonas")
        store.snooze(jonas.id, until: store.today.adding(days: 5, calendar: store.calendar))
        _ = services.logFriendContact(id: jonas.id, kind: .met)
        #expect(store.friend(jonas.id)?.snoozedUntilKey == nil)
    }

    @Test func friendEntities_listNonPausedFriends_andResolveEveryone() throws {
        try add("Tim", "Krüger")
        try add("Mara", "Vogel", paused: true)
        try add("Jonas", "Weber")
        let suggested = services.friendEntities(includePaused: false)
        // In the order of the family name: "Krüger Tim", "Weber Jonas".
        #expect(suggested.map(\.name) == ["Tim Krüger", "Jonas Weber"])
        // A saved shortcut still finds a person who is paused now.
        #expect(services.friendEntities(includePaused: true).map(\.name) == ["Tim Krüger", "Mara Vogel", "Jonas Weber"])
    }

    @Test func friendEntity_showsOnlyTheName() throws {
        let jonas = try add("Jonas", "Weber")
        store.setNote(jonas.id, "Allergisch gegen Haselnuss")
        let entity = try #require(services.friendEntities(includePaused: true).first)
        #expect(entity.id == jonas.id && entity.name == "Jonas Weber")
        #expect("\(entity.displayRepresentation)".contains("Jonas Weber"))
        #expect(!"\(entity)".contains("Haselnuss"))
    }

    @Test func kindOption_mapsToTheKindsOfTheLamp() {
        #expect(FriendContactKindOption.met.kind == .met)
        #expect(FriendContactKindOption.called.kind == .called)
        #expect(FriendContactKindOption.wrote.kind == .wrote)
        #expect(FriendContactKindOption.allCases.count == FriendContactKind.allCases.count)
    }
}
