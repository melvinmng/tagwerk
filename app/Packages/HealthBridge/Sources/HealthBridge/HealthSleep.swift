import Foundation

/// A Health observation is deliberately neither a portable night nor an exportable timer.
public struct HealthSleepInterval: Equatable, Sendable {
    public enum State: Sendable { case inBed, asleep, awake }

    public let state: State
    public let start: Date
    public let end: Date
    public let timeZoneID: String?

    public init(state: State, start: Date, end: Date, timeZoneID: String? = nil) {
        self.state = state
        self.start = start
        self.end = end
        self.timeZoneID = timeZoneID
    }
}

/// Separate from the general consent sheet and from each other. Only a user action can request either scope.
public enum SleepPermission: Sendable { case read, write }

public protocol SleepHealthStoring: Sendable {
    func requestSleepPermission(_ permission: SleepPermission) async throws
    func sleepWriteAccess() async -> HealthWriteAccess
    func foreignSleep(in interval: DateInterval) async throws -> [HealthSleepInterval]
    func saveTimeInBed(id: UUID, start: Date, end: Date, timeZoneID: String?, version: Int) async throws -> Bool
    func deleteTimeInBed(id: UUID) async throws -> Bool
}
