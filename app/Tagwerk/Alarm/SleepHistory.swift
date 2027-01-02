import Foundation

public struct Night: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let start: Date
    public private(set) var end: Date
    // The analyzer reports a total for the original recording, without timestamps.
    public let snores: Int?
    /// The zone at the end of the recording. Legacy timers did not record one.
    public let timeZoneID: String?

    init(id: UUID = UUID(), start: Date, end: Date, snores: Int?, timeZoneID: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.snores = snores
        self.timeZoneID = timeZoneID
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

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

struct SleepTrim {
    let original: Night
    let shortened: Night

    func restoredHistory(in nights: [Night]) -> [Night]? {
        guard let index = nights.firstIndex(of: shortened) else { return nil }
        var restored = nights
        restored[index] = original
        return restored
    }
}

extension Array where Element == Night {
    mutating func shorten(_ night: Night, to newEnd: Date) -> SleepTrim? {
        // An alarm may have inserted another night while the editor was open.
        guard let updated = night.shortened(to: newEnd), let index = firstIndex(of: night) else { return nil }
        self[index] = updated
        return SleepTrim(original: night, shortened: updated)
    }
}
