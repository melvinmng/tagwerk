import SwiftUI
import TagwerkCore

/// The neighbouring month while the month grid is dragged sideways: the weekday header and the day numbers of its grid,
/// no load bars and no marks (PL7b). The page needs only the date, so nothing is loaded for it. It lays out like the
/// real grid in `MonthView` (same columns, spacing and cell height), so the page does not jump when it arrives.
struct MonthPagePreview: View {
    let model: PlanningModel
    /// Any day of the month to show.
    let anchor: PlanDay

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            MonthWeekdayLabels(calendar: model.calendar)
            ForEach(PlanningModel.monthGridDays(anchor: anchor, calendar: model.calendar), id: \.self) { day in
                MonthDateCell(day: day, inMonth: day.month == anchor.month, today: day == model.today)
            }
        }
        .padding(.horizontal)
        .accessibilityHidden(true)
    }
}

/// Reserve identical space while paging. Marks and capacity occupy separate rows even in narrow columns.
struct MonthDateCell: View {
    let day: PlanDay
    let inMonth: Bool
    let today: Bool
    var selected = false
    var plan: DayPlan?

    var body: some View {
        let hasDeadline = plan?.deadlines.isEmpty == false
        VStack(spacing: 2) {
            Text("\(day.day)")
                .font(.callout.weight(today || selected ? .bold : .regular))
                .monospacedDigit()
                // Seven fixed columns must leave a gap between adjacent two-digit dates.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 3)
                .foregroundStyle(inMonth ? Color.primary : Color.secondaryText)
            VStack(spacing: 2) {
                if let plan {
                    HStack(spacing: 3) {
                        if hasDeadline { MonthSymbol.deadline.icon }
                        if !plan.suggestions.isEmpty {
                            MonthSymbol.suggestion(for: plan).icon
                        }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .frame(height: 11)
                    if plan.capacity.plannedMinutes > 0 {
                        CapacityBar(capacity: plan.capacity).frame(maxWidth: 26)
                    }
                }
            }
            .frame(height: 19, alignment: .top)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
        .modifier(MonthDateHighlight(today: today, selected: selected))
    }
}

struct MonthDateHighlight: ViewModifier {
    let today: Bool
    let selected: Bool

    func body(content: Content) -> some View {
        content
            .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if today { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
    }
}

enum MonthSymbol: String, CaseIterable {
    case deadline = "flag.fill"
    case dayChange = "clock.badge"
    case move = "arrow.uturn.right"
    case proposal = "sparkles"

    var icon: some View {
        Image(systemName: rawValue)
            .foregroundStyle(self == .deadline ? Color.redText : Color.assistantAccent)
    }

    var caption: LocalizedStringKey {
        switch self {
        case .deadline: "Deadline"
        case .dayChange: "Vorschlag für andere Arbeitszeiten"
        case .move: "Vorschlag zum Verschieben"
        case .proposal: "Planungsvorschlag"
        }
    }

    static func suggestion(for plan: DayPlan) -> Self {
        if plan.suggestions.contains(where: { $0.kind == .dayChange }) { return .dayChange }
        if plan.suggestions.contains(where: { $0.kind == .move }) { return .move }
        return .proposal
    }
}

struct MonthWeekdayLabels: View {
    let calendar: Calendar

    var body: some View {
        let short = DateText.shortStandaloneWeekdaySymbols(calendar: calendar)
        let full = DateText.fullWeekdaySymbols(calendar: calendar)
        ForEach(short.indices, id: \.self) { index in
            Text(short[index].trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                .font(.caption.weight(.medium)).foregroundStyle(.secondaryText)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 2)
                .accessibilityLabel(full[index])
        }
    }
}
