import Foundation
import Testing
@testable import Tagwerk

struct NewTaskTextTests {
    @Test func eitherFieldProtectsAnOtherwiseEmptyDraftUntilReverted() {
        var text = NewTaskText(title: nil, notes: nil, url: nil)
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .immediate)
        text.title = "Call Robin"
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .confirm)
        text.title = ""
        text.notes = "After lunch"
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .confirm)
        text.notes = ""
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .immediate)
    }

    @Test func sharedTextIsComparedWithTheDisplayedPrefillIncludingTheLink() throws {
        let link = try #require(URL(string: "https://example.org/picnic"))
        var text = NewTaskText(title: "Picnic", notes: "  Bring apples\n", url: link)
        #expect(text.notes == "Bring apples\nhttps://example.org/picnic")
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .immediate)
        text.title = ""
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .confirm)
        #expect(text.hasPrefilledTitle)
        text.title = "Picnic"
        text.notes = "Bring apples"
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .confirm)
        text.notes += "\nhttps://example.org/picnic"
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .immediate)
    }

    @Test func writingBlocksExitAndOnlyConfirmedCreationReleasesEditedText() {
        var text = NewTaskText(title: "Picnic", notes: nil, url: nil)
        #expect(text.dismissal(isSaving: true, alreadyCreated: false) == .blocked)
        text.notes = "Bring apples"
        #expect(text.dismissal(isSaving: true, alreadyCreated: false) == .blocked)
        #expect(text.dismissal(isSaving: false, alreadyCreated: false) == .confirm)
        #expect(text.dismissal(isSaving: false, alreadyCreated: true) == .immediate)
    }
}
