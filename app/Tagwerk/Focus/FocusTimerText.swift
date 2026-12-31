import Foundation
import TagwerkCore

/// Texts of the focus timer screens. Pure, so they can be tested.
enum FocusTimerText {
    /// "24:10", or "1:05:00" from one hour on.
    static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }

    /// For VoiceOver: "24 Minuten, 10 Sekunden".
    static func spoken(_ seconds: Int, locale: Locale = .current) -> String {
        Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    static func phaseName(_ phase: FocusPhase) -> String {
        switch phase {
        case .work: String(localized: "Fokus")
        case .shortBreak: String(localized: "Kurze Pause")
        case .longBreak: String(localized: "Lange Pause")
        case .finished: String(localized: "Geschafft")
        }
    }

    /// "Runde 2 von 4"; `nil` without Pomodoro and when the timer is finished.
    static func roundText(phase: FocusPhase, settings: FocusTimerSettings) -> String? {
        guard settings.isPomodoro else { return nil }
        switch phase {
        case .work(let round), .shortBreak(let round): return String(localized: "Runde \(round) von \(settings.rounds)")
        case .longBreak: return String(localized: "Runde \(settings.rounds) von \(settings.rounds)")
        case .finished: return nil
        }
    }

    /// "42 Minuten Fokus" for a finished session.
    static func focusedText(seconds: Int) -> String {
        let minutes = seconds / 60
        return String(localized: "\(minutes) min Fokus")
    }

    /// Summary line of the collection: "7 Bausteine", "7 Bausteine · 2 vorzeitig beendet", "Noch leer".
    static func collectionSummary(_ summary: FocusCollectionSummary) -> String {
        if summary.total == 0 { return String(localized: "Noch leer") }
        let bricks = String(localized: "\(summary.total) Bausteine")
        guard summary.endedEarly > 0 else { return bricks }
        let endedEarly = String(localized: "\(summary.endedEarly) vorzeitig beendet")
        return "\(bricks) · \(endedEarly)"
    }

    /// "bis 14:51" (EN "until 2:51 PM"); `nil` while paused.
    static func endsAt(_ phaseEnd: Date?, calendar: Calendar, locale: Locale = .current) -> String? {
        guard let phaseEnd else { return nil }
        let time = phaseEnd.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                                       timeZone: calendar.timeZone))
        return String(localized: "bis \(time)")
    }

    /// "Fokus · Runde 1 von 4", "Fokus" without Pomodoro.
    static func phaseLine(phase: FocusPhase, settings: FocusTimerSettings) -> String {
        [phaseName(phase), roundText(phase: phase, settings: settings)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "18 min bleiben als Fokuszeit für „Bericht schreiben“ gespeichert." / "… als Fokuszeit gespeichert." without a task.
    static func stopMessage(focusedSeconds: Int, title: String) -> String {
        let minutes = focusedSeconds / 60
        if title.isEmpty { return String(localized: "\(minutes) min bleiben als Fokuszeit gespeichert.") }
        return String(localized: "\(minutes) min bleiben als Fokuszeit für „\(title)“ gespeichert.")
    }

    /// The line of a block that ended early: "35 von 60 min · 25 min früher fertig"; short form "35 von 60 min".
    static func trimDetail(_ block: TrimmedBlock, short: Bool = false) -> String {
        let ran: String
        if block.plannedMinutes < 120 {
            ran = String(localized: "\(block.actualMinutes) von \(block.plannedMinutes) min")
        } else {
            ran = String(localized: "\(CapacityText.duration(block.actualMinutes)) von \(CapacityText.duration(block.plannedMinutes))")
        }
        guard !short else { return ran }
        let saved = CapacityText.duration(block.plannedMinutes - block.actualMinutes)
        return String(localized: "\(ran) · \(saved) früher fertig")
    }

    /// "Woche ab 16. Nov. · 4 h 35 min Fokus".
    static func weekHeader(start: Date, focusedMinutes: Int) -> String {
        let date = start.formatted(.dateTime.day().month())
        return String(localized: "Woche ab \(date) · \(IntakeFormat.duration(minutes: focusedMinutes)) Fokus")
    }

    /// Weekday names in the order of the calendar's week: short ("Mo") and long ("Montag").
    static func weekdayNames(calendar: Calendar) -> (short: [String], long: [String]) {
        let first = calendar.firstWeekday - 1
        let short = calendar.shortStandaloneWeekdaySymbols, long = calendar.standaloneWeekdaySymbols
        let order = (0..<7).map { (first + $0) % 7 }
        return (order.map { short[$0].trimmingCharacters(in: CharacterSet(charactersIn: ".")) }, order.map { long[$0] })
    }

    /// For VoiceOver, one element per weekday: "Montag: 2 Bausteine, 50 Minuten Fokus, 1 vorzeitig beendet".
    static func dayAccessibility(weekday: String, bricks: [FocusBrick]) -> String {
        guard !bricks.isEmpty else { return String(localized: "\(weekday): keine Bausteine") }
        let count = String(localized: "\(bricks.count) Bausteine")
        let minutes = IntakeFormat.spokenDuration(minutes: FocusCollection.dayMinutes(bricks))
        let endedEarly = bricks.filter(\.piece.isEndedEarly).count
        var text = "\(weekday): \(count), \(minutes) \(String(localized: "Fokus"))"
        if endedEarly > 0 { text += ", \(String(localized: "\(endedEarly) vorzeitig beendet"))" }
        return text
    }

    static func sessionTitle(_ brick: FocusBrick) -> String {
        let title = brick.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? String(localized: "Freier Fokus") : title
    }

    /// The elapsed interval can include breaks, so always show the recorded focus duration separately.
    static func sessionDetail(_ brick: FocusBrick, calendar: Calendar, locale: Locale = .current, showDate: Bool = false) -> String {
        var parts: [String] = []
        if let end = brick.endedAt {
            let overnight = brick.start.map { !calendar.isDate($0, inSameDayAs: end) } ?? false
            let zone = calendar.timeZone
            if showDate && !overnight {
                let date = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: zone)
                parts.append(end.formatted(date))
            }
            var format = Date.FormatStyle(date: overnight ? .abbreviated : .omitted, time: .shortened, locale: locale,
                                          calendar: calendar, timeZone: zone)
            if let start = brick.start {
                // In the repeated hour the local end time can precede the local start time.
                if zone.secondsFromGMT(for: start) != zone.secondsFromGMT(for: end) {
                    format = format.timeZone(.localizedGMT(.short))
                }
                parts.append("\(start.formatted(format))–\(end.formatted(format))")
            } else {
                parts.append(String(localized: "bis \(end.formatted(format))"))
            }
        }
        parts.append(String(localized: "\(spoken(brick.focusedSeconds, locale: locale)) Fokus"))
        if brick.piece.isEndedEarly { parts.append(String(localized: "Vorzeitig beendet")) }
        return parts.joined(separator: " · ")
    }

    /// "Fokus starten · 25 min" with the planned minutes, "Fokus starten" without, "Fokus öffnen" while a session runs.
    static func startTitle(plannedMinutes: Int?, isRunning: Bool) -> String {
        if isRunning { return String(localized: "Fokus öffnen") }
        guard let plannedMinutes else { return String(localized: "Fokus starten") }
        return String(localized: "Fokus starten · \(plannedMinutes) min")
    }

    /// "4 × 25 / 5": rounds, work minutes and short break minutes of a Pomodoro session.
    static func pomodoroSummary(_ settings: FocusTimerSettings) -> String {
        String(localized: "\(settings.rounds) × \(settings.workMinutes) / \(settings.shortBreakMinutes)")
    }

    /// The value of the settings row: "25 min · Pomodoro aus", or "4 × 25 / 5" with Pomodoro.
    static func settingsSummary(_ settings: FocusTimerSettings) -> String {
        settings.isPomodoro ? pomodoroSummary(settings) : String(localized: "\(settings.workMinutes) min · Pomodoro aus")
    }
}

/// Shared by Capture and both placements of the tab bar accessory.
struct FocusTimerPresentation {
    let title: String
    private let snapshot: FocusTimerSnapshot

    init(title: String, snapshot: FocusTimerSnapshot) {
        self.title = title.isEmpty ? String(localized: "Freier Fokus") : title
        self.snapshot = snapshot
    }

    var symbol: String {
        if snapshot.isPaused { return "pause.circle" }
        return switch snapshot.phase {
        case .work: "timer"
        case .shortBreak: "cup.and.saucer"
        case .longBreak: "figure.walk"
        case .finished: "checkmark.circle"
        }
    }

    private var statusParts: [String] {
        let phase = FocusTimerText.phaseName(snapshot.phase)
        return snapshot.isPaused ? [phase, String(localized: "Pausiert")] : [phase]
    }

    var status: String { statusParts.joined(separator: " · ") }

    var clock: String? {
        guard snapshot.phase != .finished else { return nil }
        return FocusTimerText.clock(snapshot.remainingSeconds)
    }

    var accessibilityValue: String {
        var parts = statusParts
        if snapshot.phase != .finished {
            parts.append(String(localized: "noch \(FocusTimerText.spoken(snapshot.remainingSeconds))"))
        }
        return parts.joined(separator: ", ")
    }

    enum BarAction {
        case pause, resume

        var title: String {
            switch self {
            case .pause: String(localized: "Pausieren")
            case .resume: String(localized: "Fortsetzen")
            }
        }
    }

    var barAction: BarAction? {
        guard snapshot.phase != .finished else { return nil }
        return snapshot.isPaused ? .resume : .pause
    }

    var barHint: String {
        snapshot.phase == .finished ? String(localized: "Öffnet die Abschlussauswahl") : String(localized: "Fokus öffnen")
    }
}
