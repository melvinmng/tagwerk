import Foundation
import HealthBridge

/// Elapsed durations and local wake clocks answer different questions. Never add time in bed to sleep.
struct SleepWeek: Equatable, Sendable {
    struct Series: Equatable, Sendable {
        let durationsByDay: [Date: TimeInterval]
        var days: Int { durationsByDay.count }
        let meanDuration: TimeInterval
        let meanWakeChangeMinutes: Int?
    }

    let inBed: Series?
    let asleep: Series?
    var isEmpty: Bool { inBed == nil && asleep == nil }

    // Include neighboring nights before merging intervals across report boundaries.
    static func queryInterval(for interval: DateInterval, calendar: Calendar) -> DateInterval? {
        guard let from = calendar.date(byAdding: .day, value: -1, to: interval.start),
              let until = calendar.date(byAdding: .day, value: 1, to: interval.end) else { return nil }
        return DateInterval(start: from, end: until)
    }

    init(nights: [Night], samples: [HealthSleepInterval], endingIn range: Range<Date>, calendar: Calendar, now: Date) {
        let timers = nights.map { Span(start: $0.start, end: $0.end, zone: $0.timeZoneID) }
        func spans(_ state: HealthSleepInterval.State) -> [Span] {
            samples.filter { $0.state == state }.map { Span(start: $0.start, end: $0.end, zone: $0.timeZoneID) }
        }
        let bed = Self.union(timers + spans(.inBed))
        let sleep = Self.subtract(Self.union(spans(.awake)), from: Self.union(spans(.asleep)))
        inBed = Self.series(bed, gap: 0, range: range, calendar: calendar, now: now)
        // Keep short interruptions in one episode without crediting the gaps as sleep.
        asleep = Self.series(sleep, gap: 90 * 60, range: range, calendar: calendar, now: now)
    }

    private struct Span {
        let start: Date
        let end: Date
        let zone: String?
    }

    private static func union(_ spans: [Span]) -> [Span] {
        let ordered = spans.filter { $0.start < $0.end }.sorted {
            if $0.end != $1.end { return $0.end > $1.end }
            return ($0.zone ?? "") > ($1.zone ?? "")
        }
        // Walk backwards so the final wake instant and its zone survive every overlap.
        var result: [Span] = []
        for span in ordered {
            if let last = result.last, last.start <= span.end {
                result[result.count - 1] = Span(start: min(last.start, span.start), end: last.end, zone: last.zone)
            } else {
                result.append(span)
            }
        }
        return result.reversed()
    }

    private static func subtract(_ awake: [Span], from sleep: [Span]) -> [Span] {
        var result: [Span] = []
        var index = 0
        for span in sleep {
            var start = span.start
            while index < awake.count, awake[index].start < span.end {
                let interruption = awake[index]
                if start < interruption.start {
                    result.append(Span(start: start, end: interruption.start, zone: span.zone))
                }
                start = max(start, interruption.end)
                if start >= span.end { break }
                index += 1
            }
            if start < span.end { result.append(Span(start: start, end: span.end, zone: span.zone)) }
        }
        return result
    }

    private struct Episode {
        var wake: Date
        var zone: String?
        var duration: TimeInterval
    }

    private static func series(_ spans: [Span], gap: TimeInterval, range: Range<Date>,
                               calendar: Calendar, now: Date) -> Series? {
        var episodes: [Episode] = []
        for span in spans {
            var duration = span.end.timeIntervalSince(span.start)
            if let previous = episodes.last, span.start.timeIntervalSince(previous.wake) <= gap {
                duration += episodes.removeLast().duration
            }
            episodes.append(Episode(wake: span.end, zone: span.zone, duration: duration))
        }
        let completed = episodes.filter { range.contains($0.wake) && $0.wake <= now }
        guard !completed.isEmpty else { return nil }
        let days = Dictionary(grouping: completed) { calendar.startOfDay(for: $0.wake) }
        // Naps contribute to duration. Only the longest episode determines each day's wake clock.
        let clocks = days.compactMapValues { entries -> Int? in
            guard let main = entries.max(by: { $0.duration < $1.duration }) else { return nil }
            var local = calendar
            if let id = main.zone, let zone = TimeZone(identifier: id) { local.timeZone = zone }
            return local.component(.hour, from: main.wake) * 60 + local.component(.minute, from: main.wake)
        }
        let changes = clocks.compactMap { day, minutes -> Int? in
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                  let previous = clocks[calendar.startOfDay(for: yesterday)] else { return nil }
            let delta = abs(minutes - previous)
            return min(delta, 24 * 60 - delta)
        }
        let durations = days.mapValues { entries in entries.reduce(0.0) { $0 + $1.duration } }
        let total = completed.reduce(0.0) { $0 + $1.duration }
        let meanChange = changes.isEmpty ? nil : Int((Double(changes.reduce(0, +)) / Double(changes.count)).rounded())
        return Series(durationsByDay: durations, meanDuration: total / Double(days.count),
                      meanWakeChangeMinutes: meanChange)
    }
}
