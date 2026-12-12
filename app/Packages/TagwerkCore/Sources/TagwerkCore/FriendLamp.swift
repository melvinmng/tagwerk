import Foundation

/// The circle a friend belongs to; it chooses the default rhythm.
public enum FriendCircle: String, Sendable, Codable, CaseIterable {
    case close, friends, acquaintances
}

/// How a contact took place.
public enum FriendContactKind: String, Sendable, Codable, CaseIterable {
    case met, called, wrote

    /// Weight in quarters of the rhythm: met 4, called 4, wrote 1 (a call counts in full, a message a quarter).
    public var weightQuarters: Int {
        switch self {
        case .met, .called: 4
        case .wrote: 1
        }
    }
}

/// The rhythm of the three circles in days.
public struct FriendRhythm: Sendable, Hashable {
    public static let allowedDays = 1...365

    public var closeDays: Int
    public var friendsDays: Int
    public var acquaintancesDays: Int

    public init(closeDays: Int = 14, friendsDays: Int = 28, acquaintancesDays: Int = 84) {
        self.closeDays = closeDays
        self.friendsDays = friendsDays
        self.acquaintancesDays = acquaintancesDays
    }

    /// `days` limited to `allowedDays`.
    public static func clamped(_ days: Int) -> Int {
        min(max(days, allowedDays.lowerBound), allowedDays.upperBound)
    }

    /// `custom` if set, else the value of the circle; clamped to `allowedDays`.
    public func days(circle: FriendCircle, custom: Int?) -> Int {
        if let custom { return Self.clamped(custom) }
        switch circle {
        case .close: return Self.clamped(closeDays)
        case .friends: return Self.clamped(friendsDays)
        case .acquaintances: return Self.clamped(acquaintancesDays)
        }
    }
}

/// One entry of the history of a person.
public struct FriendContact: Sendable, Hashable {
    public var day: PlanDay
    public var kind: FriendContactKind

    public init(day: PlanDay, kind: FriendContactKind) {
        self.day = day
        self.kind = kind
    }
}

/// A birthday without the year.
public struct FriendBirthday: Sendable, Hashable, Codable {
    public var month: Int
    public var day: Int

    public init(month: Int, day: Int) {
        self.month = month
        self.day = day
    }
}

/// Everything the lamp needs to know about one person.
public struct FriendLampInput: Sendable, Hashable, Identifiable {
    public var id: UUID
    /// "Weber Jonas": the order of equal people.
    public var sortName: String
    public var rhythmDays: Int
    public var contacts: [FriendContact]
    public var snoozedUntil: PlanDay?
    public var isPaused: Bool
    public var birthday: FriendBirthday?

    public init(id: UUID = UUID(), sortName: String, rhythmDays: Int, contacts: [FriendContact] = [],
                snoozedUntil: PlanDay? = nil, isPaused: Bool = false, birthday: FriendBirthday? = nil) {
        self.id = id
        self.sortName = sortName
        self.rhythmDays = rhythmDays
        self.contacts = contacts
        self.snoozedUntil = snoozedUntil
        self.isPaused = isPaused
        self.birthday = birthday
    }
}

public enum FriendLampLevel: String, Sendable {
    case green, yellow, red, open, paused
}

public struct FriendLampStatus: Sendable, Hashable {
    public var level: FriendLampLevel
    /// F; `nil` without contacts.
    public var dueDay: PlanDay?
    /// T = F - today; `nil` without contacts.
    public var daysLeft: Int?
    /// V.
    public var warningDays: Int
    /// The latest `met`, whatever decides the lamp.
    public var lastMet: PlanDay?
    /// The contact whose rest ends last (ties: the later day).
    public var deciding: FriendContact?
    /// The snooze day lies after today and after every rest.
    public var isSnoozed: Bool
    /// 0...7, else `nil`.
    public var birthdayInDays: Int?

    public init(level: FriendLampLevel, dueDay: PlanDay?, daysLeft: Int?, warningDays: Int, lastMet: PlanDay?,
                deciding: FriendContact?, isSnoozed: Bool, birthdayInDays: Int?) {
        self.level = level
        self.dueDay = dueDay
        self.daysLeft = daysLeft
        self.warningDays = warningDays
        self.lastMet = lastMet
        self.deciding = deciding
        self.isSnoozed = isSnoozed
        self.birthdayInDays = birthdayInDays
    }
}

public enum FriendLamp {
    /// "Jetzt melden" shows at most this many people; the rest sits behind "weitere zeigen". The sections themselves hold everybody.
    public static let visibleNowLimit = 3
    public static let snoozeDays = 7
    public static let birthdayLeadDays = 7

    /// Days a contact of `kind` keeps the person quiet: (quarters x R + 3) / 4, so a share of the rhythm rounded up.
    public static func restDays(kind: FriendContactKind, rhythmDays: Int) -> Int {
        (kind.weightQuarters * FriendRhythm.clamped(rhythmDays) + 3) / 4
    }

    /// V: the larger of 2 and (R + 2) / 4 days.
    public static func warningDays(rhythmDays: Int) -> Int {
        max(2, (FriendRhythm.clamped(rhythmDays) + 2) / 4)
    }

    public static func status(_ input: FriendLampInput, today: PlanDay, calendar: Calendar) -> FriendLampStatus {
        let rhythm = FriendRhythm.clamped(input.rhythmDays)
        let warning = warningDays(rhythmDays: rhythm)
        let lastMet = input.contacts.filter { $0.kind == .met }.map(\.day).max()

        // The rest of every contact; the latest end decides, on a tie the later contact day.
        let rests = input.contacts.map { contact in
            (contact: contact, end: contact.day.adding(days: restDays(kind: contact.kind, rhythmDays: rhythm), calendar: calendar))
        }
        let deciding = rests.max { lhs, rhs in
            lhs.end != rhs.end ? lhs.end < rhs.end : lhs.contact.day < rhs.contact.day
        }

        var dueDay: PlanDay?
        var isSnoozed = false
        if let deciding {
            var due = deciding.end
            // "Später" only ever moves the due day further out; without any contact it has nothing to move.
            if let snoozedUntil = input.snoozedUntil, snoozedUntil > due {
                due = snoozedUntil
                isSnoozed = snoozedUntil > today
            }
            dueDay = due
        }
        let daysLeft = dueDay.map { today.days(to: $0, calendar: calendar) }

        let level: FriendLampLevel
        if input.isPaused {
            level = .paused
        } else if let daysLeft {
            level = daysLeft > warning ? .green : (daysLeft > 0 ? .yellow : .red)
        } else {
            level = .open
        }

        return FriendLampStatus(level: level, dueDay: dueDay, daysLeft: daysLeft, warningDays: warning, lastMet: lastMet,
                                deciding: deciding?.contact, isSnoozed: isSnoozed, birthdayInDays: nil)
    }
}
