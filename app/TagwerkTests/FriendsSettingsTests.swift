import Foundation
import Testing
@testable import Tagwerk

/// The small rules of the page Einstellungen › Freunde.
@MainActor
struct FriendsSettingsTests {
    @Test func summary_countsThePeople() {
        #expect(FriendsSettingsView.summary(count: 0) == "Keine")
        #expect(FriendsSettingsView.summary(count: 1) == "1 Person")
        #expect(FriendsSettingsView.summary(count: 10) == "10 Personen")
    }

    @Test func circleTitle_putsTheCountInBrackets() {
        #expect(FriendsSettingsView.circleTitle(.close, count: 3) == "Enge Freunde (3)")
        #expect(FriendsSettingsView.circleTitle(.acquaintances, count: 0) == "Bekannte (0)")
    }

    @Test func choices_offerTheWeeksAndKeepAStoredValue() {
        #expect(FriendsSettingsView.choices(including: 14) == [7, 14, 21, 28, 42, 56, 84, 182])
        // A value from a restored file that is none of the weeks stays selectable, in order.
        #expect(FriendsSettingsView.choices(including: 10) == [7, 10, 14, 21, 28, 42, 56, 84, 182])
    }

    @Test func intervalText_namesDaysAndWeeks() {
        #expect(FriendText.intervalText(days: 1) == "jeden Tag")
        #expect(FriendText.intervalText(days: 7) == "jede Woche")
        #expect(FriendText.intervalText(days: 14) == "alle 2 Wochen")
        #expect(FriendText.intervalText(days: 10) == "alle 10 Tage")
        #expect(FriendText.circleLine(.close, rhythmDays: 14) == "Enge Freunde · alle 2 Wochen")
    }
}
