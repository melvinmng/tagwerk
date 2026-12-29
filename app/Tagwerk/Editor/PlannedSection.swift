import SwiftUI
import TagwerkCore

extension PlannedEdit {
    enum WorkdayBlockChoice {
        case move, delete
    }

    var workdayBlockChoice: WorkdayBlockChoice {
        get { moveBlocks ? .move : .delete }
        set { moveBlocks = newValue == .move }
    }

    var hasWorkdayChange: Bool { day != originalDay }

    /// Deletion is a choice for one destination only. Returning to the original day cancels it too.
    mutating func changeWorkday(to newDay: PlanDay?) {
        guard day != newDay else { return }
        day = newDay
        workdayBlockChoice = .move
    }

    /// The editor also lists earlier blocks from today. New blocks are created after the day change.
    func offersWorkdayBlockChoice(at now: Date) -> Bool {
        day != nil && hasWorkdayChange && blocks.contains { !$0.isDeleted && $0.start >= now }
    }

    func deletesWithWorkdayChange(_ block: Block, at now: Date) -> Bool {
        day != nil && hasWorkdayChange && workdayBlockChoice == .delete && block.start >= now
    }
}

/// "Geplant" in the task editor (mockup C4): working day, time blocks with start and length, delete and add.
/// The effort of recurring reminders sits with the other fields of the editor (design §13.15 R1).
struct PlannedSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var edit: PlannedEdit
    @Binding var removalID: UUID?
    let calendar: Calendar
    let today: PlanDay
    let now: Date
    let onShowDay: ((PlanDay) -> Void)?
    /// Start for a new block on a day: next full hour within working hours (design §13).
    let suggestedMinutes: Int
    let suggestedStart: (PlanDay) -> Date

    var body: some View {
        Section {
            WrappingToggle("Arbeitstag", isOn: hasDay)
            if let day = edit.day {
                DatePicker("Tag", selection: dayDate, displayedComponents: .date)
                    .environment(\.calendar, calendar)
                if edit.offersWorkdayBlockChoice(at: now) {
                    workdayBlockOptions
                }
                if let onShowDay {
                    Button { onShowDay(day) } label: {
                        FormActionLabel("Zum Tag in „Planen“", systemImage: "calendar")
                    }
                }
            }
            ForEach($edit.blocks) { $block in
                let deletedWithDayChange = edit.deletesWithWorkdayChange(block, at: now)
                VStack(alignment: .leading, spacing: 8) {
                    if block.isDeleted || deletedWithDayChange {
                        let time = schedule(block.start, minutes: block.minutes)
                        WrappingTextLabel(text: "\(time.date) · \(time.time)", style: .headline)
                        WrappingTextLabel(text: String(localized: "Zum Löschen markiert"), style: .subheadline,
                                          color: UIColor(Color.redText))
                        if !deletedWithDayChange {
                            Button { block.isDeleted = false } label: {
                                FormActionLabel("Zurückholen", systemImage: "arrow.uturn.backward")
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        fields("Zeitblock", start: $block.start, minutes: $block.minutes)
                        Button(role: .destructive) { block.isDeleted = true } label: {
                            FormActionLabel("Zeitblock löschen", systemImage: "trash", destructive: true)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            ForEach($edit.newBlocks) { $block in
                let id = block.id
                VStack(alignment: .leading, spacing: 8) {
                    fields("Neuer Zeitblock", start: $block.start, minutes: $block.minutes)
                    Button(role: .destructive) {
                        guard let index = edit.newBlocks.firstIndex(where: { $0.id == id }) else { return }
                        removalID = environment.undo.removeRows(IndexSet(integer: index), from: $edit.newBlocks,
                                                                 title: String(localized: "Neuer Zeitblock"))
                    } label: {
                        FormActionLabel("Entfernen", systemImage: "trash", destructive: true)
                    }
                    .buttonStyle(.borderless)
                }
            }
            Button {
                let day = edit.day ?? today
                edit.newBlocks.append(PlannedEdit.NewBlock(start: suggestedStart(day), minutes: suggestedMinutes))
            } label: {
                FormActionLabel("Zeitblock hinzufügen", systemImage: "plus.circle")
            }
        } header: {
            Text("Geplant").foregroundStyle(.secondaryText)
        } footer: {
            WrappingTextLabel.footnote("Gilt mit „Sichern“. Der Arbeitstag ändert nur die Planung in Tagwerk, nicht die Fälligkeit.")
        }
    }

    @ViewBuilder private var workdayBlockOptions: some View {
        let deletionNotice = String(localized: "Beim Sichern werden die künftigen Zeitblöcke dieser Aufgabe aus dem Kalender gelöscht. Neu hinzugefügte Blöcke bleiben erhalten.")
        FormSelectionRow(title: Text("Künftige Zeitblöcke mitverschieben"), isSelected: edit.workdayBlockChoice == .move) {
            edit.workdayBlockChoice = .move
        }
        FormSelectionRow(title: Text("Künftige Zeitblöcke löschen"), isSelected: edit.workdayBlockChoice == .delete) {
            edit.workdayBlockChoice = .delete
        }
        .accessibilityHint(Text(deletionNotice))
        if edit.workdayBlockChoice == .delete {
            WrappingTextLabel(text: deletionNotice, style: .subheadline, color: UIColor(Color.redText))
        }
        Button { edit.changeWorkday(to: edit.originalDay) } label: {
            FormActionLabel("Tageswechsel abbrechen", systemImage: "arrow.uturn.backward")
        }
    }

    private func schedule(_ start: Date, minutes: Int) -> EventScheduleText {
        EventScheduleText(start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)), allDay: false, calendar: calendar)
    }

    /// The picker already shows the start. Give its label the calculated end, including the date for an overnight block.
    @ViewBuilder private func fields(_ title: LocalizedStringResource, start: Binding<Date>, minutes: Binding<Int>) -> some View {
        let end = start.wrappedValue.addingTimeInterval(TimeInterval(minutes.wrappedValue * 60))
        let sameDay = calendar.isDate(start.wrappedValue, inSameDayAs: end)
        let endText = sameDay
            ? String(localized: "bis \(DateText.time(end, calendar: calendar, locale: calendar.locale ?? .current))")
            : schedule(start.wrappedValue, minutes: minutes.wrappedValue).time
        WrappingRowLayout(spacing: 8) {
            WrappingTextLabel(text: String(localized: title), style: .headline, compact: true)
            WrappingTextLabel(text: endText, style: .subheadline, color: UIColor(Color.secondaryText), compact: true)
        }
        FormDateTimePicker(title: title, selection: start)
            .labelsHidden()
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        ValueStepper("Dauer", value: minutes, in: 15...720, step: 15, kind: .durationMinutes, unit: "min",
                     display: CapacityText.duration)
    }

    private var hasDay: Binding<Bool> {
        Binding(get: { edit.day != nil },
                set: { edit.changeWorkday(to: $0 ? (edit.originalDay ?? today) : nil) })
    }

    private var dayDate: Binding<Date> {
        Binding(get: { (edit.day ?? today).startDate(in: calendar) },
                set: { edit.changeWorkday(to: PlanDay(date: $0, calendar: calendar)) })
    }
}
