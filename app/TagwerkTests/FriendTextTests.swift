import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the friends that are computed from data. The simulator runs the tests in German.
struct FriendTextTests {
    @Test func circleName_namesTheThreeCircles() {
        #expect(FriendText.circleName(.close) == "Enge Freunde")
        #expect(FriendText.circleName(.friends) == "Freunde")
        #expect(FriendText.circleName(.acquaintances) == "Bekannte")
    }

    @Test func initials_takeTheFirstAndTheLastWord() {
        #expect(FriendText.initials(of: "Jonas Weber") == "JW")
        #expect(FriendText.initials(of: "Mia") == "M")
        #expect(FriendText.initials(of: "  anna  maria  schulz ") == "AS")
        #expect(FriendText.initials(of: "") == "")
    }

    @Test func birthdayText_namesDayAndMonthInTheLanguageOfTheLocale() {
        #expect(FriendText.birthdayText(FriendBirthday(month: 3, day: 4), locale: Locale(identifier: "de_DE")) == "4. März")
        #expect(FriendText.birthdayText(FriendBirthday(month: 3, day: 4), locale: Locale(identifier: "en_US")) == "March 4")
        // The 29th of February is a real date for the text.
        #expect(!FriendText.birthdayText(FriendBirthday(month: 2, day: 29), locale: Locale(identifier: "de_DE")).isEmpty)
    }

    @Test func importSummary_namesWhatHappened() {
        #expect(FriendText.importSummary(FriendImportReport(added: 2, updated: 1, skipped: 0)) == "2 übernommen, 1 aktualisiert")
        #expect(FriendText.importSummary(FriendImportReport(added: 1, updated: 0, skipped: 2)) == "1 übernommen, 2 ohne Namen übersprungen")
        #expect(FriendText.importSummary(FriendImportReport()) == "Nichts übernommen")
    }

    @Test func importTitle_andNote_separateOneFromMany() {
        #expect(FriendText.importTitle(count: 1) == "1 Person übernehmen")
        #expect(FriendText.importTitle(count: 3) == "3 Personen übernehmen")
        #expect(FriendText.withoutNameNote(count: 1) == "1 Kontakt ohne Namen wird übersprungen.")
        #expect(FriendText.withoutNameNote(count: 2) == "2 Kontakte ohne Namen werden übersprungen.")
    }
}
