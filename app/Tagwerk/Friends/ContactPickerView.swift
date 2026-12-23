import Contacts
import ContactsUI
import SwiftUI
import TagwerkCore
import UIKit

/// What Tagwerk keeps of a contact the system picker returned: the name, a small picture and the birthday without the year. Nothing
/// else is read (no phone numbers, e-mail addresses or postal addresses).
enum PickedContactMapper {
    /// The longest edge of the stored picture in pixels (120 pt at 2x).
    static let thumbnailEdge: CGFloat = 240

    /// `nil` for a contact without any name (neither a given or family name nor an organization).
    static func map(_ contact: CNContact) -> PickedContact? {
        guard let name = nameParts(contact) else { return nil }
        return PickedContact(identifier: contact.identifier, givenName: name.given, familyName: name.family,
                             thumbnail: pictureData(of: contact).flatMap { scaledJPEG($0) }, birthday: birthday(of: contact))
    }

    static func nameParts(_ contact: CNContact) -> (given: String, family: String)? {
        var given = trimmed(contact.isKeyAvailable(CNContactGivenNameKey) ? contact.givenName : "")
        let family = trimmed(contact.isKeyAvailable(CNContactFamilyNameKey) ? contact.familyName : "")
        if given.isEmpty && family.isEmpty && contact.isKeyAvailable(CNContactOrganizationNameKey) {
            // A company or "Hausverwaltung": the organization stands in for the name.
            given = trimmed(contact.organizationName)
        }
        guard !given.isEmpty || !family.isEmpty else { return nil }
        return (given, family)
    }

    /// Month and day of the birthday; the year is dropped. `nil` without a birthday or with an impossible date.
    static func birthday(of contact: CNContact) -> FriendBirthday? {
        guard contact.isKeyAvailable(CNContactBirthdayKey), let components = contact.birthday,
              let month = components.month, let day = components.day,
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        return FriendBirthday(month: month, day: day)
    }

    /// The small picture of the contact, else the large one.
    private static func pictureData(of contact: CNContact) -> Data? {
        if contact.isKeyAvailable(CNContactThumbnailImageDataKey), let data = contact.thumbnailImageData { return data }
        if contact.isKeyAvailable(CNContactImageDataKey), let data = contact.imageData { return data }
        return nil
    }

    /// The picture as JPEG with its longest edge at most `longestEdge` pixels; a smaller picture keeps its size. `nil` when `data` is
    /// no picture.
    static func scaledJPEG(_ data: Data, longestEdge: CGFloat = thumbnailEdge) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width >= 1, pixels.height >= 1 else { return nil }
        let ratio = min(1, longestEdge / max(pixels.width, pixels.height))
        let target = CGSize(width: max(1, (pixels.width * ratio).rounded()), height: max(1, (pixels.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The people of one choice in the contact picker: those that have a name, and how many had none (they are skipped).
struct PickedContacts: Equatable {
    var contacts: [PickedContact]
    var withoutName = 0
}

/// The contact picker of the system, with multiple selection. It runs outside of the app process and needs no permission: the app
/// receives only the contacts the person confirms.
struct ContactPickerView: UIViewControllerRepresentable {
    let onFinish: (PickedContacts?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let controller = CNContactPickerViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onFinish: (PickedContacts?) -> Void

        init(onFinish: @escaping (PickedContacts?) -> Void) { self.onFinish = onFinish }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            let mapped = contacts.compactMap(PickedContactMapper.map)
            onFinish(PickedContacts(contacts: mapped, withoutName: contacts.count - mapped.count))
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { onFinish(nil) }
    }
}

/// Single selection reads only the name and local identifier. It never imports a friend.
struct GitHubContactPicker: UIViewControllerRepresentable {
    let onSelect: (GitHubContactLink?) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect, onCancel: onCancel) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onSelect: (GitHubContactLink?) -> Void
        let onCancel: () -> Void

        init(onSelect: @escaping (GitHubContactLink?) -> Void, onCancel: @escaping () -> Void) {
            self.onSelect = onSelect
            self.onCancel = onCancel
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            guard let name = PickedContactMapper.nameParts(contact) else {
                onSelect(nil)
                return
            }
            let displayName = [name.given, name.family].filter { !$0.isEmpty }.joined(separator: " ")
            onSelect(.addressBook(identifier: contact.identifier, name: displayName))
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { onCancel() }
    }
}
