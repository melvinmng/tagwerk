import SwiftUI
import TagwerkCore

/// Only unfinished focus tasks belong in the plan. Routines open from their own entries.
struct RoutineCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: RoutinesModel
    /// Today's plan, for the time block of a focus task; `nil` when the day view shows another range.
    let plan: DayPlan?

    var body: some View {
        if case let .focus(marks, done, total) = model.card {
            focus(marks, done: done, total: total)
        }
    }

    private func focus(_ marks: [FocusMark], done: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Fokus heute · \(done) von \(total)").font(.subheadline.weight(.semibold))
                Spacer()
            }
            ForEach(marks.prefix(FocusRules.maximumMarks)) { mark in
                HStack(spacing: 10) {
                    Button { Task { await model.completeFocus(mark) } } label: {
                        Image(systemName: mark.doneAt == nil ? "circle" : "checkmark.circle.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .foregroundStyle(mark.doneAt == nil ? Color.secondaryText : Color.green)
                    }
                    .buttonStyle(.plain)
                    .disabled(mark.doneAt != nil)
                    .accessibilityLabel(mark.title)
                    .accessibilityValue(mark.doneAt == nil ? String(localized: "offen") : String(localized: "erledigt"))
                    .accessibilityHint(mark.doneAt == nil ? String(localized: "Hakt die Aufgabe ab") : "")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mark.title).strikethrough(mark.doneAt != nil).foregroundStyle(mark.doneAt != nil ? Color.secondaryText : Color.primary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        if let block = blockText(mark) { Text(block).font(.caption).foregroundStyle(.secondaryText) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).accessibilityHidden(true)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    /// "09:00–10:30" of the task's time block today, if the plan shows one.
    private func blockText(_ mark: FocusMark) -> String? {
        guard let plan, let id = mark.taskID,
              let event = plan.blocks.first(where: { plan.links[$0.id] == id }) else { return nil }
        let calendar = model.calendar
        return "\(DateText.time(event.start, calendar: calendar))–\(DateText.time(event.end, calendar: calendar))"
    }
}
