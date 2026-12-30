import Foundation

/// A snapshot of the two separate fields, including multiword names and family-only names.
struct FriendNameDraft: Identifiable {
    let id: UUID
    private let originalGivenName: String
    private let originalFamilyName: String
    var givenName: String
    var familyName: String

    @MainActor
    init?(id: UUID, store: FriendsStore) {
        guard let friend = store.friend(id), friend.contactIdentifier == nil else { return nil }
        self.id = id
        originalGivenName = friend.givenName
        originalFamilyName = friend.familyName
        givenName = originalGivenName
        familyName = originalFamilyName
    }

    var canSave: Bool {
        let given = givenName.trimmingCharacters(in: .whitespacesAndNewlines)
        let family = familyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !given.isEmpty || !family.isEmpty else { return false }
        return given != originalGivenName || family != originalFamilyName
    }

    @MainActor
    func save(in store: FriendsStore) -> Bool {
        // A restore can replace the record while the sheet is open.
        guard canSave, let friend = store.friend(id), friend.contactIdentifier == nil,
              friend.givenName == originalGivenName, friend.familyName == originalFamilyName else { return false }
        return store.rename(id, givenName: givenName, familyName: familyName)
    }
}
