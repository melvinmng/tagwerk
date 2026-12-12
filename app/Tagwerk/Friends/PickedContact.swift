import Foundation
import TagwerkCore

/// What the contact picker delivers for one person, without the Contacts framework: the store and its tests do not need it.
/// The mapping from `CNContact` lives next to the picker.
struct PickedContact: Equatable, Sendable {
    /// `CNContact.identifier`.
    var identifier: String
    var givenName: String
    var familyName: String
    /// JPEG, already scaled down.
    var thumbnail: Data?
    var birthday: FriendBirthday?

    init(identifier: String, givenName: String, familyName: String = "", thumbnail: Data? = nil, birthday: FriendBirthday? = nil) {
        self.identifier = identifier
        self.givenName = givenName
        self.familyName = familyName
        self.thumbnail = thumbnail
        self.birthday = birthday
    }
}
