import Foundation

struct Night: Identifiable, Codable, Equatable {
    var id = UUID()
    let start: Date
    private(set) var end: Date
    // The analyzer reports a total for the original recording, without timestamps.
    let snores: Int?

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    // A minute picker cannot always offer an earlier end for very short recordings.
    var showsSeconds: Bool { duration < 120 }
    var timeStyle: Date.FormatStyle.TimeStyle { showsSeconds ? .standard : .shortened }

    var formattedDuration: String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = showsSeconds ? [.minutes, .seconds] : [.hours, .minutes]
        return Duration.seconds(duration).formatted(.units(allowed: units, width: .abbreviated))
    }

    func shortened(to newEnd: Date) -> Night? {
        guard start < newEnd, newEnd < end else { return nil }
        var result = self
        result.end = newEnd
        return result
    }
}

extension Array where Element == Night {
    mutating func shorten(_ night: Night, to newEnd: Date) -> Bool {
        // An alarm may have inserted another night while the editor was open.
        guard let updated = night.shortened(to: newEnd), let index = firstIndex(of: night) else { return false }
        self[index] = updated
        return true
    }
}
