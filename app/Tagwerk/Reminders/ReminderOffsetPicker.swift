import SwiftUI
import TagwerkCore

/// Page for one new reminder: a distance before ("2 Stunden vorher") or a time of day some days before ("1 Tag vorher um 18:00").
struct ReminderOffsetPicker: View {
    let isAllDay: Bool
    let subject: ReminderSubject
    var calendar: Calendar = .tagwerk
    /// The start of the entry used to preview when a calendar alarm fires. `nil` for Tagwerk notifications and defaults.
    var calendarAlarmStart: Date? = nil
    let onAdd: (ReminderOffset) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    private enum Mode: Hashable { case before, atTime }

    @State private var mode: Mode = .before
    @State private var amount = 1
    @State private var unit: ReminderUnit
    @State private var daysBefore = 1
    @State private var time: Date

    init(isAllDay: Bool, subject: ReminderSubject, calendar: Calendar = .tagwerk, calendarAlarmStart: Date? = nil,
         onAdd: @escaping (ReminderOffset) -> Void) {
        self.isAllDay = isAllDay
        self.subject = subject
        self.calendar = calendar
        self.calendarAlarmStart = calendarAlarmStart
        self.onAdd = onAdd
        _unit = State(initialValue: isAllDay ? .days : .hours)
        _time = State(initialValue: calendar.date(bySettingHour: 18, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_700_000_000)) ?? .now)
    }

    var body: some View {
        Form {
            Section {
                AdaptiveSegments(title: "Art", selection: $mode.animation(), options: [.before, .atTime]) {
                    $0 == .before ? Text("Vorher") : Text("Zu einer Uhrzeit")
                }
                switch mode {
                case .before:
                    ValueStepper("Menge", value: $amount, in: 0...ReminderOffset.maximumAmount) { "\($0)" }
                    Picker("Einheit", selection: $unit) {
                        ForEach(units, id: \.self) { Text(Self.name(of: $0)).tag($0) }
                    }
                case .atTime:
                    ValueStepper("Tage vorher", value: $daysBefore, in: 0...ReminderOffset.maximumDaysBefore) { "\($0)" }
                    DatePicker("Uhrzeit", selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.calendar, calendar)
                        .environment(\.timeZone, calendar.timeZone)
                }
            }
            Section {
                if let fireDate = calendarAlarmFireDate {
                    let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar,
                                                  timeZone: calendar.timeZone)
                    TimelineView(.everyMinute) { _ in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fireDate.formatted(format))
                                .accessibilityIdentifier(AccessibilityID.EventReminders.fireDatePreview)
                            if fireDate < UITestMode.now() {
                                Text("Der Hinweis liegt in der Vergangenheit.")
                                    .font(.footnote)
                                    .foregroundStyle(.orangeText)
                            }
                        }
                    }
                } else {
                    Text(ReminderText.describe(offset, subject: subject, isAllDay: isAllDay, locale: locale, calendar: calendar))
                }
            } header: {
                Text("Vorschau").foregroundStyle(.secondaryText)
            } footer: {
                if let storedNote { Text(storedNote).foregroundStyle(Color.orangeText) }
            }
        }
        .navigationTitle("Eigene Erinnerung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.add) {
                    onAdd(offset)
                    dismiss()
                }
                .disabled(storedDistance == .afterStart)
            }
        }
    }

    private var units: [ReminderUnit] { ReminderUnit.allCases.filter { !isAllDay || !$0.needsTimeOfDay } }

    /// The reminder the controls describe.
    private var offset: ReminderOffset {
        switch mode {
        case .before:
            return .before(amount: amount, unit: unit)
        case .atTime:
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return .at(daysBefore: daysBefore, hour: parts.hour ?? 0, minute: parts.minute ?? 0)
        }
    }

    /// What the calendar keeps of the reminder; only for a calendar alarm at a time of day.
    private var storedDistance: ReminderStoredDistance? {
        guard let calendarAlarmStart else { return nil }
        return ReminderStoredDistance.of(offset, start: calendarAlarmStart, isAllDay: isAllDay, calendar: calendar)
    }

    /// The sentence under the preview: the stored distance, or why a moment after the start cannot be added.
    private var storedNote: String? {
        guard let calendarAlarmStart else { return nil }
        return ReminderStoredDistance.note(for: offset, start: calendarAlarmStart, isAllDay: isAllDay, subject: subject,
                                           locale: locale, calendar: calendar)
    }

    private var calendarAlarmFireDate: Date? {
        guard let calendarAlarmStart, storedDistance != .afterStart else { return nil }
        return offset.fireDate(anchor: calendarAlarmStart, isAllDay: isAllDay, calendar: calendar)
    }

    static func name(of unit: ReminderUnit) -> LocalizedStringKey {
        switch unit {
        case .minutes: "Minuten"
        case .hours: "Stunden"
        case .days: "Tage"
        case .weeks: "Wochen"
        }
    }
}
