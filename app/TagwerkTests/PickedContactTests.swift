import Contacts
import Foundation
import Testing
import TagwerkCore
import UIKit
@testable import Tagwerk

/// The mapping of a contact from the system picker to the few fields Tagwerk keeps. All names are invented.
struct PickedContactTests {
    /// A JPEG of the given pixel size.
    private func picture(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func pixelSize(of data: Data?) throws -> CGSize {
        let image = try #require(data.flatMap { UIImage(data: $0) })
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    @Test func mapping_takesNameThumbnailAndBirthdayWithoutYear() throws {
        let contact = CNMutableContact()
        contact.givenName = " Jonas "
        contact.familyName = "Weber"
        contact.imageData = picture(width: 600, height: 400)
        contact.birthday = DateComponents(year: 1990, month: 3, day: 4)
        // Phone numbers and addresses are never read.
        contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "0123456789"))]
        let picked = try #require(PickedContactMapper.map(contact))
        #expect(picked.identifier == contact.identifier)
        #expect(picked.givenName == "Jonas" && picked.familyName == "Weber")
        #expect(picked.birthday == FriendBirthday(month: 3, day: 4))
        #expect(try pixelSize(of: picked.thumbnail) == CGSize(width: 240, height: 160))
    }

    @Test func mapping_withoutPictureOrBirthday_keepsOnlyTheName() throws {
        let contact = CNMutableContact()
        contact.givenName = "Noah"
        let picked = try #require(PickedContactMapper.map(contact))
        #expect(picked.givenName == "Noah" && picked.familyName.isEmpty)
        #expect(picked.thumbnail == nil && picked.birthday == nil)
    }

    @Test func mapping_dropsAnImpossibleBirthday() throws {
        let contact = CNMutableContact()
        contact.givenName = "Mia"
        contact.birthday = DateComponents(month: 13, day: 40)
        #expect(try #require(PickedContactMapper.map(contact)).birthday == nil)
        contact.birthday = DateComponents(month: 5)
        #expect(try #require(PickedContactMapper.map(contact)).birthday == nil)
    }

    @Test func mapping_fallsBackToOrganizationName() throws {
        let contact = CNMutableContact()
        contact.organizationName = " Hausverwaltung Nord "
        let picked = try #require(PickedContactMapper.map(contact))
        #expect(picked.givenName == "Hausverwaltung Nord" && picked.familyName.isEmpty)
        // A person keeps the person's name even when an organization is set.
        contact.givenName = "Lea"
        contact.familyName = "Hoffmann"
        let person = try #require(PickedContactMapper.map(contact))
        #expect(person.givenName == "Lea" && person.familyName == "Hoffmann")
    }

    @Test func mapping_withoutAnyName_isNil() {
        #expect(PickedContactMapper.map(CNMutableContact()) == nil)
        let blank = CNMutableContact()
        blank.givenName = "  "
        blank.organizationName = "\n"
        #expect(PickedContactMapper.map(blank) == nil)
    }

    @Test func thumbnail_isScaledTo240Pixels() throws {
        let wide = try pixelSize(of: PickedContactMapper.scaledJPEG(picture(width: 1000, height: 500)))
        #expect(wide == CGSize(width: 240, height: 120))
        let tall = try pixelSize(of: PickedContactMapper.scaledJPEG(picture(width: 300, height: 900)))
        #expect(tall == CGSize(width: 80, height: 240))
        // A small picture keeps its size.
        let small = try pixelSize(of: PickedContactMapper.scaledJPEG(picture(width: 100, height: 50)))
        #expect(small == CGSize(width: 100, height: 50))
        #expect(PickedContactMapper.scaledJPEG(Data("not a picture".utf8)) == nil)
    }
}
