import Testing
import TagwerkCore
@testable import Tagwerk

/// The words and symbols of the reminder mark of calendar entries.
struct EventReminderMarkTextTests {
    @Test func text_one_several_none() {
        #expect(EventReminderMarkText.text(.reminders(count: 1)) == "1 Erinnerung")
        #expect(EventReminderMarkText.text(.reminders(count: 2)) == "2 Erinnerungen")
        #expect(EventReminderMarkText.text(.none) == "keine Erinnerungen")
    }

    @Test func text_inBothLanguages() {
        #expect(Localized.string("1 Erinnerung", in: .english, bundle: .main) == "1 reminder")
        #expect(Localized.string("\(3) Erinnerungen", in: .english, bundle: .main) == "3 reminders")
        #expect(Localized.string("keine Erinnerungen", in: .english, bundle: .main) == "no reminders")
    }

    @Test func symbol_bellAndCrossedBell() {
        #expect(EventReminderMarkText.symbol(.reminders(count: 1)) == "bell.fill")
        #expect(EventReminderMarkText.symbol(.reminders(count: 4)) == "bell.fill")
        #expect(EventReminderMarkText.symbol(.none) == "bell.slash")
    }
}
