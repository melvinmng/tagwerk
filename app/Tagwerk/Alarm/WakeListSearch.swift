import Foundation

struct WakeListSearch {
    let entries: [WakeListEntry]
    let hasNoMatches: Bool
    private let visibleIDs: Set<UUID>

    init(_ all: [WakeListEntry], query: String) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let timeTerm = Self.normalizedTime(term)
        entries = term.isEmpty ? all : all.filter { entry in
            if entry.plan.title.localizedStandardContains(term) { return true }
            let regular = WakePlan.at(entry.plan.time, on: entry.plan.date)
            if Self.matches(regular, term: timeTerm) { return true }
            guard let fire = entry.fire else { return false }
            return Self.matches(fire, term: timeTerm)
        }
        hasNoMatches = !term.isEmpty && entries.isEmpty
        visibleIDs = Set(entries.map(\.id))
    }

    func visibleSelection(_ selection: [UUID: Date]) -> [UUID: Date] {
        selection.filter { visibleIDs.contains($0.key) }
    }

    private static func normalizedTime(_ text: String) -> String {
        text.filter { !$0.isWhitespace }.lowercased()
    }

    private static func matches(_ date: Date, term: String) -> Bool {
        let displayed = normalizedTime(date.formatted(date: .omitted, time: .shortened))
        if displayed.hasPrefix(term) { return true }
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else { return false }
        let clock = String(format: "%d:%02d", hour, minute)
        let padded = hour < 10 ? "0" + clock : clock
        return clock.hasPrefix(term) || padded.hasPrefix(term)
            || clock.filter(\.isNumber).hasPrefix(term) || padded.filter(\.isNumber).hasPrefix(term)
    }
}
