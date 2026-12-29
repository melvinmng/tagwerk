import Foundation

/// Effort shown and entered in hours, stored in minutes and adjusted in quarter-hour steps.
enum EstimateHours {
    static let stepMinutes = 15
    static let quickMinutes = [15, 30, 45, 60, 90, 120, 240]
    // Keep integer seconds exactly representable as a TimeInterval, even when planning doubles the estimate.
    static let maximumMinutes = (1 << Double.significandBitCount) / 60

    /// "0,75 h", "1 h", "1,5 h"; "–" without effort.
    static func text(minutes: Int?, locale: Locale = .current) -> String {
        guard let minutes else { return "–" }
        return String(localized: "\(number(minutes, locale: locale)) h")
    }

    /// Hours as a number without unit, with the decimal separator of the locale (comma in German).
    static func number(_ minutes: Int, locale: Locale = .current, grouped: Bool = true) -> String {
        (Decimal(minutes) / 60).formatted(.number.grouping(grouped ? .automatic : .never)
            .precision(.fractionLength(0...2)).locale(locale))
    }

    /// Round positive hours to at least one quarter hour. Zero clears the effort, nil rejects the edit.
    static func roundedMinutes(fromHours hours: Double) -> Int? {
        guard hours.isFinite, hours >= 0 else { return nil }
        if hours == 0 { return 0 }
        let quarters = max(1, (hours * 4).rounded())
        guard quarters <= Double(maximumMinutes / stepMinutes) else { return nil }
        return Int(quarters) * stepMinutes
    }

    /// Adjust by quarter hours. Zero clears the effort, nil rejects the step.
    static func stepped(minutes: Int?, by direction: Int) -> Int? {
        let current = minutes ?? 0
        let (delta, deltaOverflow) = direction.multipliedReportingOverflow(by: stepMinutes)
        let (next, overflow) = current.addingReportingOverflow(delta)
        // A stored value above the limit can still be reduced.
        guard !deltaOverflow, !overflow, next <= max(current, maximumMinutes) else { return nil }
        return max(0, next)
    }
}

/// Text and value of the effort field. Every keystroke updates the value at once, so saving
/// while the keyboard is open never loses input; steps and quick values rewrite the text.
struct EstimateInput: Equatable {
    private(set) var text = ""
    private(set) var minutes: Int?
    private(set) var hasInvalidEntry = false

    init(minutes: Int?) {
        self.minutes = minutes
        syncText()
    }

    /// Typed text: empty or 0 means no effort, an unreadable entry keeps the last value.
    mutating func typed(_ newText: String) {
        text = newText
        let normalized = newText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        let parsed = normalized.isEmpty ? 0 : Double(normalized).flatMap(EstimateHours.roundedMinutes(fromHours:))
        hasInvalidEntry = parsed == nil && normalized != "."
        if let parsed { minutes = parsed > 0 ? parsed : nil }
    }

    mutating func step(_ direction: Int) {
        guard let next = EstimateHours.stepped(minutes: minutes, by: direction) else {
            hasInvalidEntry = true
            return
        }
        choose(next > 0 ? next : nil)
    }

    mutating func choose(_ value: Int?) {
        minutes = value
        hasInvalidEntry = false
        syncText()
    }

    /// Leaving the field shows the stored value in canonical form; the value itself stays.
    mutating func endEditing() {
        syncText()
    }

    private mutating func syncText() {
        text = minutes.map { EstimateHours.number($0, grouped: false) } ?? ""
    }
}
