import Foundation

/// One local morning per review day. A quiet window or focus hold cannot move it to a different day.
enum DecisionReviewSchedule {
    /// Capture the final wall time in the planning calendar. Neither a zone nor a calendar may pin the trigger to it.
    static func localComponents(for fire: Date, calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
    }

    static func deliveries(for days: [PlanDay], earliest: Date, calendar: Calendar,
                           deliveryDate: (Date) -> Date) -> [PlanDay: Date] {
        var deliveries: [PlanDay: Date] = [:]
        for day in Set(days) {
            let fire = deliveryDate(day.date(wallMinutes: 9 * 60, calendar: calendar))
            guard fire >= earliest, PlanDay(date: fire, calendar: calendar) == day else { continue }
            deliveries[day] = fire
        }
        return deliveries
    }
}
