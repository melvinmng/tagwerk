import Foundation

extension SignalTable {
    /// Both formats use the same fixed columns. Missing cells are empty in CSV and null in JSON.
    /// Date fields are Gregorian calendar dates, without timestamps or device settings.
    public func csv() -> Data {
        let header = ["period", "start", "firstDay", "lastDay"] + DailySignal.allCases.map(\.rawValue)
        var output = header.joined(separator: ",") + "\r\n"
        for row in rows {
            var fields = [period.rawValue, dateKey(row.start), dateKey(row.days.lowerBound), dateKey(row.days.upperBound)]
            fields += DailySignal.allCases.map { signal in row.values[signal].map { String($0) } ?? "" }
            output += fields.joined(separator: ",") + "\r\n"
        }
        return Data(output.utf8)
    }

    public func json() throws -> Data {
        let records = rows.map { row -> [String: Any] in
            var fields: [String: Any] = ["period": period.rawValue, "start": dateKey(row.start),
                                         "firstDay": dateKey(row.days.lowerBound), "lastDay": dateKey(row.days.upperBound)]
            for signal in DailySignal.allCases {
                if let value = row.values[signal] {
                    fields[signal.rawValue] = value
                } else {
                    fields[signal.rawValue] = NSNull()
                }
            }
            return fields
        }
        return try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
    }

    private func dateKey(_ day: PlanDay) -> String {
        String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
    }
}
