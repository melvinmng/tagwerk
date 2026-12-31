import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FriendNameTests {
    let container: ModelContainer
    let store: FriendsStore
    let model: FriendsModel

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = FriendsStore(context: container.mainContext, now: testNow, calendar: testCalendar())
        model = FriendsModel(store: store, rhythm: { FriendRhythm() }, showNotice: { _ in })
    }

    @Test func draftRequiresAChangeAndAcceptsEitherNameAlone() throws {
        let friend = try #require(store.addFriend(givenName: "Anna Maria", familyName: "de Vries", circle: .close))
        let revision = store.revision
        var draft = try #require(FriendNameDraft(id: friend.id, store: store))
        #expect(draft.givenName == "Anna Maria" && draft.familyName == "de Vries")
        #expect(!draft.canSave)
        draft.givenName = " Anna Maria "
        #expect(!draft.canSave)
        draft.givenName = " \t"
        draft.familyName = "\n "
        #expect(!draft.canSave)
        #expect(!draft.save(in: store))
        #expect(store.revision == revision)
        #expect(friend.displayName == "Anna Maria de Vries")

        draft.familyName = "  de Vries "
        #expect(draft.canSave)
        #expect(draft.save(in: store))
        #expect(friend.givenName.isEmpty && friend.familyName == "de Vries")
        var next = try #require(FriendNameDraft(id: friend.id, store: store))
        #expect(next.givenName.isEmpty && next.familyName == "de Vries")
        next.givenName = " Marie "
        next.familyName = ""
        #expect(next.save(in: store))
        #expect(friend.givenName == "Marie" && friend.familyName.isEmpty)
    }

    @Test func renameKeepsIdentityHistoryAndPersonalSettings() throws {
        let id = try #require(store.addFriend(givenName: "Anna", familyName: "Weber", circle: .close)).id
        let birthday = FriendBirthday(month: 2, day: 29)
        store.setBirthday(id, birthday)
        store.setCustomInterval(id, days: 17)
        store.setNote(id, "Gemeinsam wandern")
        _ = try #require(store.logContact(friendID: id, day: store.today, kind: .called, note: "Sonntag"))
        let history = model.history(of: id)
        var draft = try #require(FriendNameDraft(id: id, store: store))
        draft.givenName = "  Anne "
        draft.familyName = " Müller "
        #expect(draft.save(in: store))

        let detail = try #require(model.detail(for: id))
        #expect(store.friends().map(\.id) == [id])
        #expect(detail.name == "Anne Müller" && !detail.isFromContacts)
        #expect(detail.circle == .close && detail.customDays == 17 && detail.rhythmDays == 17)
        #expect(detail.note == "Gemeinsam wandern" && detail.birthday == birthday)
        #expect(history.count == 1 && model.history(of: id) == history)
    }

    @Test func renameRefreshesListOrderNameFilterAndCachedAppSearch() throws {
        let id = try #require(store.addFriend(givenName: "Mira", familyName: "Weber", circle: .friends)).id
        let otherID = try #require(store.addFriend(givenName: "Lea", familyName: "Kern", circle: .friends)).id
        let search = AppEnvironment.searchFriendsSource(store: store)
        #expect(search().map(\.name) == ["Lea Kern", "Mira Weber"])
        #expect(model.sections.open.map(\.id) == [otherID, id])
        #expect(model.sections.matchingNames("Mira Weber").open.map(\.id) == [id])

        var draft = try #require(FriendNameDraft(id: id, store: store))
        draft.givenName = "Zoë"
        draft.familyName = "Berg"
        #expect(draft.save(in: store))
        #expect(model.sections.open.map(\.id) == [id, otherID])
        #expect(model.sections.matchingNames("Weber").isEmpty)
        let entry = try #require(model.sections.matchingNames("zoe berg").open.first)
        #expect(entry.id == id && model.rowData(for: entry)?.name == "Zoë Berg")
        #expect(search().map(\.name) == ["Zoë Berg", "Lea Kern"])
        #expect(search().first?.id == id)
    }

    @Test func importedPersonCanStillBeRefreshedOnlyFromContacts() throws {
        let picked = PickedContact(identifier: "lea", givenName: "Lea", familyName: "Kern")
        store.importContacts([picked], circle: .friends)
        let id = try #require(store.friends().first).id
        #expect(FriendNameDraft(id: id, store: store) == nil)
        let updated = PickedContact(identifier: picked.identifier, givenName: "Lea", familyName: "Berg")
        #expect(model.refreshFromContacts(id, picked: [updated]))
        #expect(model.name(of: id) == "Lea Berg")
        #expect(store.friend(id)?.contactIdentifier == picked.identifier)
    }

    @Test func staleDraftCannotOverwriteANewerNameOrRecreateADeletedPerson() throws {
        let id = try #require(store.addFriend(givenName: "Mira", circle: .friends)).id
        var draft = try #require(FriendNameDraft(id: id, store: store))
        draft.givenName = "Mia"
        store.rename(id, givenName: "Mila", familyName: "")
        #expect(!draft.save(in: store))
        #expect(model.name(of: id) == "Mila")
        store.deleteFriend(id)
        #expect(!draft.save(in: store))
        #expect(store.friends().isEmpty)
    }

    @Test func restoringAContactLinkInvalidatesAnOpenDraftEvenWhenTheNameMatches() throws {
        let friend = try #require(store.addFriend(givenName: "Mira", circle: .friends))
        var draft = try #require(FriendNameDraft(id: friend.id, store: store))
        draft.givenName = "Mia"
        // Simulate a restore that associates the same ID with an address book contact.
        friend.contactIdentifier = "mira"
        try container.mainContext.save()
        store.noteExternalChange()
        #expect(!draft.save(in: store))
        #expect(friend.givenName == "Mira" && friend.contactIdentifier == "mira")
    }
}
