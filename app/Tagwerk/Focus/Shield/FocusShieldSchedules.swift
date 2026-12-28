import DeviceActivity
import Foundation

/// Device Activity registration can block on system services. Serialize it away
/// from the UI and never hold the shared file coordinator during these calls.
actor FocusShieldSchedules {
    func replace(with plan: FocusShieldPlan?) throws {
        let center = DeviceActivityCenter()
        let existing = center.activities.filter { $0.rawValue.hasPrefix(FocusShieldPlan.prefix) }
        let obsolete = existing.filter { plan?.owns($0.rawValue) != true }
        if !obsolete.isEmpty { center.stopMonitoring(obsolete) }
        guard let plan else { return }

        do {
            for (index, interval) in plan.work.enumerated() where interval.end > Date() {
                let name = DeviceActivityName(plan.name(at: index))
                let window = FocusShieldPlan.Window(interval)
                let schedule = Self.schedule(for: window)
                guard let next = schedule.nextInterval, next.end == window.end else {
                    throw ScheduleError.unavailable
                }
                if !existing.contains(name) || center.schedule(for: name) == nil {
                    try center.startMonitoring(name, during: schedule)
                }
            }
        } catch {
            let owned = center.activities.filter { plan.owns($0.rawValue) }
            if !owned.isEmpty { center.stopMonitoring(owned) }
            throw error
        }
    }

    private enum ScheduleError: Error { case unavailable }

    static func schedule(for window: FocusShieldPlan.Window) -> DeviceActivitySchedule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let fields: Set<Calendar.Component> = [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second]
        return DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(fields, from: window.start),
            intervalEnd: calendar.dateComponents(fields, from: window.end),
            repeats: false,
            warningTime: window.warningSeconds.map { DateComponents(minute: $0 / 60, second: $0 % 60) }
        )
    }
}
