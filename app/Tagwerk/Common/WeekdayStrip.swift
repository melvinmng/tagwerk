import SwiftUI
import TagwerkCore

/// Keep the same weekday layout in the editors and the read-only alarm list.
struct WeekdayStrip: View {
    let calendar: Calendar
    let selected: Set<Int>
    var unavailable: Set<Int> = []
    var identifierPrefix = "weekday"
    var toggle: ((Int) -> Void)?
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var size

    /// Reading plans and their reminder times always start with Monday.
    static var mondayFirst: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    private var days: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    var body: some View {
        let names = DateText.fullWeekdaySymbols(calendar: calendar, locale: locale)
        let short = DateText.shortStandaloneWeekdaySymbols(calendar: calendar, locale: locale)
        if let toggle {
            let count = size.isAccessibilitySize ? 4 : 7
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: count), spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                    let active = selected.contains(day)
                    let abbreviation = short[index].trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    Button { toggle(day) } label: {
                        Text(abbreviation)
                            .font(.subheadline.weight(active ? .bold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(active ? Color.accentColor.opacity(0.17) : Color.primary.opacity(0.055),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                if active { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 1.5) }
                            }
                            .padding(2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(unavailable.contains(day))
                    .opacity(unavailable.contains(day) ? 0.55 : 1)
                    .accessibilityLabel(names[index])
                    .accessibilityInputLabels([Text(names[index]), Text(abbreviation)])
                    .accessibilityIdentifier("\(identifierPrefix).\(day)")
                    .accessibilityAddTraits(active ? [.isToggle, .isSelected] : .isToggle)
                }
            }
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: size.isAccessibilitySize ? 4 : 7), spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                    let active = selected.contains(day)
                    Text(short[index].trimmingCharacters(in: CharacterSet(charactersIn: ".")))
                        .font(.caption.weight(active ? .bold : .regular))
                        .foregroundStyle(active ? Color.accentColor : Color.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(Color.accentColor.opacity(active ? 0.12 : 0), in: Capsule())
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(days.enumerated().compactMap { selected.contains($0.element) ? names[$0.offset] : nil }.joined(separator: ", "))
        }
    }
}
