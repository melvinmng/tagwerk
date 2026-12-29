import Foundation

enum SleepAlarmPreview: Equatable {
    case warning(WakeScheduleError)
    case scheduled(date: Date, followUpTitle: String?)
    case none

    @MainActor
    static func current(in store: WakeStore, now: Date) -> Self {
        if let warning = store.warning { return .warning(warning) }

        let regular = WakeListEntry.ordered(store.plans, after: now).first?.fire
        if let followUp = store.nextFollowUp(after: now), followUp.date < (regular ?? .distantFuture) {
            return .scheduled(date: followUp.date, followUpTitle: followUp.title)
        }
        if let regular { return .scheduled(date: regular, followUpTitle: nil) }
        return .none
    }
}
