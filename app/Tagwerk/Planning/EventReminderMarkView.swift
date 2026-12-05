import SwiftUI
import TagwerkCore

/// The spoken and written form of a reminder mark of a calendar entry.
enum EventReminderMarkText {
    /// "1 Erinnerung", "2 Erinnerungen" or "keine Erinnerungen". Without "eigene": for an event the mark does not measure a
    /// deviation from a default, it says that the entry reminds.
    static func text(_ mark: EventReminderMark) -> String {
        switch mark {
        case .reminders(let count): count == 1 ? String(localized: "1 Erinnerung") : String(localized: "\(count) Erinnerungen")
        case .none: String(localized: "keine Erinnerungen")
        }
    }

    /// "bell.fill" or "bell.slash": the two marks differ in their shape, never only in their colour.
    static func symbol(_ mark: EventReminderMark) -> String {
        switch mark {
        case .reminders: "bell.fill"
        case .none: "bell.slash"
        }
    }
}

/// The symbol of a mark. It takes the font and the colour of the text around it, so it grows with the text size, and it is named
/// for VoiceOver with the text of the mark.
struct EventReminderMarkView: View {
    let mark: EventReminderMark
    /// Puts the number behind the bell when there are several reminders (list rows). The grid and the capsules show the symbol only.
    var showsCount = false

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: EventReminderMarkText.symbol(mark)).imageScale(.small)
            if showsCount, case .reminders(let count) = mark, count > 1 { Text(verbatim: "\(count)") }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EventReminderMarkText.text(mark))
    }
}
