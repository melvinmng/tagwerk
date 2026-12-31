import Foundation

/// A portable snapshot of one occurrence. Never export private metadata, alarms or links.
public enum CalendarFile {
    public enum Failure: Error, Equatable { case unsupported, cancelled }

    private static func formatter(allDay: Bool, zone: TimeZone) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = zone
        format.dateFormat = allDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss"
        return format
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
    }

    private static func unescape(_ value: String) -> String {
        var result = ""
        var escaped = false
        for char in value {
            if escaped {
                result.append(char == "n" || char == "N" ? "\n" : char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else {
                result.append(char)
            }
        }
        return result
    }

    public static func encode(_ draft: EventDraft, zone: TimeZone = .current) -> Data {
        let utc = formatter(allDay: false, zone: .gmt)
        let format = draft.isAllDay ? formatter(allDay: true, zone: zone) : utc
        let prefix = draft.isAllDay ? ";VALUE=DATE:" : ":"
        let suffix = draft.isAllDay ? "" : "Z"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Tagwerk//Calendar//DE", "BEGIN:VEVENT",
                     "UID:\(UUID().uuidString)@tagwerk", "DTSTAMP:\(utc.string(from: Date()))Z",
                     "DTSTART\(prefix)\(format.string(from: draft.start))\(suffix)",
                     "DTEND\(prefix)\(format.string(from: draft.end))\(suffix)", "SUMMARY:\(escape(draft.title))"]
        if let location = draft.location { lines.append("LOCATION:\(escape(location))") }
        lines += ["END:VEVENT", "END:VCALENDAR"]
        var output = ""
        for line in lines {
            var bytes = 0
            for scalar in line.unicodeScalars {
                if bytes + scalar.utf8.count > 75 {
                    output += "\r\n "
                    bytes = 1
                }
                output.unicodeScalars.append(scalar)
                bytes += scalar.utf8.count
            }
            output += "\r\n"
        }
        return Data(output.utf8)
    }

    public static func decode(_ data: Data, zone: TimeZone = .current) throws -> EventDraft {
        guard data.count <= 1_048_576, let source = String(data: data, encoding: .utf8) else { throw Failure.unsupported }
        let text = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "").replacingOccurrences(of: "\n\t", with: "")
        var fields: [String: (String, String)] = [:]
        var stack: [String] = []
        var count = 0
        var hasUnsupportedSchedule = false
        for line in text.split(separator: "\n") {
            // Quoted property parameters can contain colons.
            var quoted = false
            guard let colon = line.firstIndex(where: { character in
                if character == "\"" { quoted.toggle() }
                return character == ":" && !quoted
            }) else { throw Failure.unsupported }
            let key = String(line[..<colon])
            let name = key.prefix { $0 != ";" }.uppercased()
            let value = String(line[line.index(after: colon)...])
            if name == "BEGIN" {
                if value.uppercased() == "VEVENT" {
                    guard stack == ["VCALENDAR"] else { throw Failure.unsupported }
                    count += 1
                }
                stack.append(value.uppercased())
            } else if name == "END" {
                guard stack.popLast() == value.uppercased() else { throw Failure.unsupported }
            } else if stack == ["VCALENDAR"], name == "METHOD",
                      value.trimmingCharacters(in: .whitespaces).uppercased() == "CANCEL" {
                throw Failure.cancelled
            } else if stack == ["VCALENDAR", "VEVENT"] {
                if name == "STATUS", value.trimmingCharacters(in: .whitespaces).uppercased() == "CANCELLED" {
                    throw Failure.cancelled
                }
                // A cancellation can follow a recurrence rule or duration.
                if ["RRULE", "RDATE", "DURATION"].contains(name) { hasUnsupportedSchedule = true }
                if ["SUMMARY", "LOCATION", "DTSTART", "DTEND"].contains(name) {
                    guard fields[name] == nil else { throw Failure.unsupported }
                    fields[name] = (key, value)
                }
            }
        }
        guard !hasUnsupportedSchedule, count == 1, stack.isEmpty,
              let title = fields["SUMMARY"]?.1, !title.isEmpty else { throw Failure.unsupported }
        let allDay = fields["DTSTART"]?.1.count == 8
        func date(_ field: String) throws -> Date {
            guard let (key, value) = fields[field] else { throw Failure.unsupported }
            var tz = zone
            for parameter in key.split(separator: ";").dropFirst() where parameter.uppercased().hasPrefix("TZID=") {
                guard let resolved = TimeZone(identifier: String(parameter.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))) else {
                    throw Failure.unsupported
                }
                tz = resolved
            }
            let utc = value.hasSuffix("Z")
            let raw = utc ? String(value.dropLast()) : value
            let format = formatter(allDay: allDay, zone: utc ? .gmt : tz)
            guard let parsed = format.date(from: raw), format.string(from: parsed) == raw else { throw Failure.unsupported }
            return parsed
        }
        let start = try date("DTSTART")
        let end = try date("DTEND")
        guard end > start else { throw Failure.unsupported }
        return EventDraft(title: unescape(title), start: start, end: end, isAllDay: allDay, calendarID: "",
                          notes: nil, location: fields["LOCATION"].map { unescape($0.1) }, url: nil)
    }
}
