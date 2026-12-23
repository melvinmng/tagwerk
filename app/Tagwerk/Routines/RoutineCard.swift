import SwiftUI
import TagwerkCore

/// The one new element above the timeline of "Planen" (mockups GA1, GF1): the morning card or today's focus.
/// It exists only in the day view of today and never shows both states.
struct RoutineCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: RoutinesModel
    /// Today's plan, for the time block of a focus task; `nil` when the day view shows another range.
    let plan: DayPlan?

    var body: some View {
        switch model.card {
        case .morning(let overview):
            morning(overview)
        case .focus(let marks, let done, let total):
            focus(marks, done: done, total: total)
        case nil:
            EmptyView()
        }
    }

    private func morning(_ overview: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(.orange)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    WrappingTextLabel(text: String(localized: "Tagesstart"), style: .subheadline, bold: true)
                    if !overview.isEmpty {
                        WrappingTextLabel(text: overview, style: .footnote, color: UIColor(Color.secondaryText))
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(overview.isEmpty ? String(localized: "Tagesstart") : String(localized: "Tagesstart · \(overview)"))
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                Button("Starten") { model.openStart() }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                Button { model.dismissMorningCard() } label: {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondaryText)
                .accessibilityLabel("Heute ausblenden")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .task(id: model.cardOverviewInputs) { await model.refreshCardOverview() }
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
