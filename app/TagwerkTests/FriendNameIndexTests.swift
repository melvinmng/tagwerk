import Testing
import TagwerkCore
@testable import Tagwerk

struct FriendNameIndexTests {
    @Test func matchesTheWholeNameAcrossFieldsIgnoringCaseAndWhitespace() {
        let index = FriendNameIndex([("  Anna   Maria Müller ", .close)])
        #expect(index.circles(givenName: "ANNA\tMaria ", familyName: " müLLER") == [.close])
        #expect(index.circles(givenName: "Anna Maria Müller", familyName: "") == [.close])
        #expect(index.circles(givenName: "Anna Maria", familyName: "").isEmpty)
        #expect(index.circles(givenName: "Anna Maria", familyName: "Muller").isEmpty)
        #expect(index.circles(givenName: "Anna Maria", familyName: "Müllers").isEmpty)
        #expect(index.circles(givenName: "Anne Maria", familyName: "Müller").isEmpty)
    }

    @Test func ignoresBlankNamesAndMatchesSingleNames() {
        let index = FriendNameIndex([("  ", .friends), ("Kim", .acquaintances)])
        #expect(index.circles(givenName: " ", familyName: "\n").isEmpty)
        #expect(index.circles(givenName: "", familyName: "Kim") == [.acquaintances])
        #expect(index.circles(givenName: "kim", familyName: "") == [.acquaintances])
    }

    @Test func listsEachMatchingCircleOnceInPickerOrder() {
        let index = FriendNameIndex([("Jo Lee", .acquaintances), ("Jo Lee", .close), ("JO LEE", .close)])
        #expect(index.circles(givenName: "Jo", familyName: "Lee") == [.close, .acquaintances])
    }
}
