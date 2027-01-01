import Foundation
import TagwerkCore

extension ReadingBook {
    struct Measurements: Equatable {
        var sections = 0
        var pages = 0
        var seconds = 0

        /// Weight every page equally. The plan stores whole, positive minutes per page.
        var minutesPerPage: Int {
            guard pages > 0 else { return 1 }
            return max(1, Int((Double(seconds) / Double(pages) / 60).rounded()))
        }
    }

    /// Reject malformed timing data at both import boundaries. A plan edit never counts twice.
    var readingMeasurements: Measurements? {
        var result = Measurements()
        var after = position
        for before in history.reversed() {
            if let seconds = after.readingSeconds {
                guard seconds > 0, after.action != nil, !after.skipped,
                      before.read >= 0, after.read > before.read, after.read <= pages else { return nil }
                let (time, timeOverflow) = result.seconds.addingReportingOverflow(seconds)
                let (count, countOverflow) = result.pages.addingReportingOverflow(after.read - before.read)
                guard !timeOverflow, !countOverflow else { return nil }
                result.seconds = time
                result.pages = count
                result.sections += 1
            }
            after = before
        }
        return after.readingSeconds == nil ? result : nil
    }

    var paceSuggestion: Measurements? {
        guard position.paceReviewed != true, let data = readingMeasurements, data.sections >= 3,
              data.minutesPerPage != position.minutesPerPage else { return nil }
        return data
    }

    mutating func reviewPace(accept: Bool) {
        guard let suggestion = paceSuggestion else { return }
        change {
            if accept { $0.minutesPerPage = suggestion.minutesPerPage }
            $0.paceReviewed = true
        }
    }

    func readingSeconds(on day: PlanDay) -> Int? {
        guard position.action == day, !position.skipped else { return nil }
        if let seconds = position.readingSeconds { return seconds }
        for previous in history.reversed() {
            guard previous.action == day, previous.read == position.read else { break }
            if let seconds = previous.readingSeconds { return seconds }
        }
        return nil
    }

    var readingTimerMinutes: Int? {
        guard let section = sessions.first else { return nil }
        let minutes = position.minutes(forPages: section.count)
        return FocusStart.settings(base: .init(), choice: .minutes(minutes), blockRemainingMinutes: nil).workMinutes
    }
}
