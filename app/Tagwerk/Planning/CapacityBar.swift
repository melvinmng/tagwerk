import SwiftUI
import TagwerkCore

/// Time blocks against available time (mockups a/b): filled part = time blocks, red when overbooked. Tasks without a
/// time block take no free time and do not fill the bar.
struct CapacityBar: View {
    let capacity: DayCapacity

    var body: some View {
        let ratio = capacity.availableMinutes > 0
            ? min(1, Double(capacity.plannedMinutes) / Double(capacity.availableMinutes))
            : (capacity.plannedMinutes > 0 ? 1 : 0)
        CapacityTrack(ratio: ratio, overbooked: capacity.isOverbooked)
    }
}

struct CapacityTrack: View {
    let ratio: Double
    let overbooked: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(overbooked ? Color.red : Color.green)
                    .frame(width: proxy.size.width * ratio)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

enum CapacityText {
    /// "2 h 15 frei von 5 h", "45 min zu viel", "frei".
    static func summary(_ capacity: DayCapacity) -> String {
        if capacity.isDayOff && capacity.plannedMinutes == 0 { return String(localized: "kein Arbeitstag") }
        if capacity.isOverbooked { return String(localized: "\(duration(-capacity.freeMinutes)) zu viel") }
        return String(localized: "\(duration(capacity.freeMinutes)) frei von \(duration(capacity.availableMinutes))")
    }

    /// One segment for each deduction. The unused part of the track is the free time of the whole day.
    enum Deduction: CaseIterable {
        case lunch, events, travel, blocks, reservation

        func minutes(_ capacity: DayCapacity) -> Int {
            switch self {
            case .lunch: capacity.breakdown.lunchMinutes
            case .events: capacity.breakdown.eventMinutes
            case .travel: capacity.breakdown.travelMinutes
            case .blocks: capacity.plannedMinutes
            case .reservation: capacity.breakdown.reservedMinutes
            }
        }

        func label(_ capacity: DayCapacity) -> String {
            // The number before the noun is a duration, not a count of events.
            let time = IntakeFormat.duration(minutes: minutes(capacity))
            return switch self {
            case .lunch: String(localized: "\(time) Pause")
            case .events: String(localized: "\(time) Termine")
            case .travel: String(localized: "\(time) Fahrzeit")
            case .blocks: String(localized: "\(time) eingeplant")
            case .reservation: String(localized: "\(time) zusätzlich frei gehalten")
            }
        }

        var color: Color {
            switch self {
            case .lunch: .orange
            case .events: .accentColor
            case .travel: .teal
            case .blocks: .green
            case .reservation: .indigo
            }
        }
    }

    static func deductions(_ capacity: DayCapacity) -> [Deduction] {
        Deduction.allCases.filter { $0.minutes(capacity) > 0 }
    }

    static func explanation(_ capacity: DayCapacity, hours: WorkHours?, clock: (Int) -> String) -> String? {
        guard !capacity.isDayOff, let hours else { return nil }
        let window = "\(clock(hours.startMinutes))–\(clock(hours.endMinutes))"
        return ([window] + deductions(capacity).map { $0.label(capacity) }).joined(separator: " · ")
    }

    /// The headline already gives the remaining time. Repeat the total only when it differs.
    static func workWindow(_ capacity: DayCapacity, hours: WorkHours, isAfterWork: Bool, clock: (Int) -> String) -> String {
        var parts = ["\(clock(hours.startMinutes))–\(clock(hours.endMinutes))"]
        if isAfterWork { parts.append(String(localized: "Arbeitszeit vorbei")) }
        if let remaining = capacity.remainingMinutes, remaining != capacity.freeMinutes {
            parts.append(String(localized: "Ganzer Tag: \(duration(capacity.freeMinutes)) frei"))
        }
        return parts.joined(separator: " · ")
    }

    /// Recurring effort is informational. Scheduled blocks already count towards occupied time.
    static func recurringHint(_ items: [RecurringItem]) -> String? {
        let minutes = items.lazy.filter { !$0.isDone && $0.minutes > 0 }.reduce(0) { $0 + $1.minutes }
        guard minutes > 0 else { return nil }
        return String(localized: "Serienaufwand \(duration(minutes)) · Zählt erst mit Zeitblock als belegt.")
    }

    /// Keep the workload neutral and highlight only the missing time.
    struct UntimedDetails {
        let workload: String
        var overflow: String?

        var spoken: String {
            [workload, overflow].compactMap { $0 }.joined(separator: " – ")
        }
    }

    static func untimedDetails(_ capacity: DayCapacity) -> UntimedDetails? {
        let count = capacity.untimedCount
        guard count > 0 else { return nil }
        let time = duration(capacity.untimedMinutes)
        let effort = count == 1 && capacity.estimatedCount == 1 ? String(localized: "\(time) (Standard)") : time
        let workload = String(localized: "\(count) Aufgabe(n) ohne Uhrzeit · \(effort)")
        guard !capacity.isDayOff else { return UntimedDetails(workload: workload) }
        let today = capacity.remainingMinutes != nil
        if capacity.untimedOverflowMinutes > 0 {
            let over = duration(capacity.untimedOverflowMinutes)
            return UntimedDetails(workload: workload, overflow: today ? String(localized: "heute \(over) zu viel")
                                                                     : String(localized: "\(over) zu viel"))
        }
        let hint = today ? String(localized: "\(count) Aufgabe(n) ohne Uhrzeit · \(effort) – passt heute noch")
                         : String(localized: "\(count) Aufgabe(n) ohne Uhrzeit · \(effort) – passt in die freie Zeit")
        return UntimedDetails(workload: hint)
    }

    static func untimedHint(_ capacity: DayCapacity) -> String? {
        untimedDetails(capacity)?.spoken
    }

    /// One task carries its estimate inline. With multiple tasks, distinguish estimates from entered times.
    static func estimateNote(_ capacity: DayCapacity) -> String? {
        guard capacity.untimedCount > 1, capacity.estimatedCount > 0 else { return nil }
        return String(localized: "\(capacity.estimatedCount) mit Standarddauer berechnet")
    }

    /// Short form of the hint for week, page preview and month: "3 h ohne Uhrzeit", or "7 h 30 ohne Uhrzeit (50 min zu
    /// viel)" when the tasks exceed the free time. `nil` without tasks that have no time block.
    static func untimedCompact(_ capacity: DayCapacity) -> String? {
        guard capacity.untimedCount > 0 else { return nil }
        let effort = duration(capacity.untimedMinutes)
        guard capacity.untimedOverflowMinutes > 0 else { return String(localized: "\(effort) ohne Uhrzeit") }
        return String(localized: "\(effort) ohne Uhrzeit (\(duration(capacity.untimedOverflowMinutes)) zu viel)")
    }

    /// Show the available duration only when it adds information to the free time.
    /// The event probe retains both numbers for its before/after comparison.
    private static func displaySummary(_ capacity: DayCapacity) -> String {
        guard !capacity.isDayOff, capacity.freeMinutes == capacity.availableMinutes else { return summary(capacity) }
        return String(localized: "\(duration(capacity.freeMinutes)) frei")
    }

    /// The week and month also show the effort without a time block.
    static func summaryWithUntimed(_ capacity: DayCapacity) -> String {
        [displaySummary(capacity), untimedCompact(capacity)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Whether the day is shown in red: time blocks overbook it, or the tasks without a time block exceed the free time.
    static func isOverloaded(_ capacity: DayCapacity) -> Bool {
        capacity.isOverbooked || capacity.untimedOverflowMinutes > 0
    }

    /// Today: "1 h 10 noch frei" or "30 min zu viel", from now on.
    static func remaining(_ capacity: DayCapacity) -> String {
        guard let remaining = capacity.remainingMinutes else { return displaySummary(capacity) }
        if capacity.isDayOff && capacity.plannedMinutes == 0 { return String(localized: "kein Arbeitstag") }
        return remaining < 0 ? String(localized: "\(duration(-remaining)) zu viel")
            : String(localized: "\(duration(remaining)) noch frei")
    }

    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return String(localized: "\(rest) min")
        case (_, 0): return String(localized: "\(hours) h")
        default: return String(localized: "\(hours) h \(String(format: "%02d", rest))")
        }
    }
}

/// The denominator is the entire work window. Lunch, appointments, travel and blocks never overlap here.
struct DayCapacityBreakdown: View {
    let capacity: DayCapacity

    var body: some View {
        let segments = CapacityText.deductions(capacity)
        let total = capacity.breakdown.windowMinutes
        if total > 0 && !segments.isEmpty {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(segments, id: \.self) { part in
                        part.color.frame(width: proxy.size.width * CGFloat(part.minutes(capacity)) / CGFloat(total))
                    }
                }
            }
            .frame(height: 7)
            .background(.quaternary)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            WrappingRowLayout(spacing: 8) {
                ForEach(segments, id: \.self) { part in
                    HStack(spacing: 4) {
                        Circle().fill(part.color).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text(part.label(capacity)).font(.caption).foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
