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
                                deciding: deciding?.contact, isSnoozed: isSnoozed,
                                birthdayInDays: input.birthday.flatMap { birthdayInDays($0, today: today, calendar: calendar) })
    }

    /// Days until the next birthday when it falls into `birthdayLeadDays` (today counts as 0), else `nil`. A birthday on
    /// 29 February is celebrated on 28 February in years without a leap day; an impossible date (31 April) gives `nil`.
    public static func birthdayInDays(_ birthday: FriendBirthday, today: PlanDay, calendar: Calendar) -> Int? {
        guard (1...12).contains(birthday.month), (1...maxDay(inMonth: birthday.month)).contains(birthday.day) else { return nil }
        for year in [today.year, today.year + 1] {
            let isCommonYearLeapDay = birthday.month == 2 && birthday.day == 29 && !isLeapYear(year)
            let occurrence = PlanDay(year: year, month: birthday.month, day: isCommonYearLeapDay ? 28 : birthday.day)
            if occurrence >= today {
                let days = today.days(to: occurrence, calendar: calendar)
                return days <= birthdayLeadDays ? days : nil
            }
        }
        return nil
    }

    private static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    /// The longest the month can be (February counts 29 for the birthday of a leap day).
    private static func maxDay(inMonth month: Int) -> Int {
        switch month {
        case 2: 29
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Splits the people by level and puts each section in its order. Everybody is in a section; the cap of three people in
    /// "Jetzt melden" is a matter of the display (`visibleNowLimit`).
    public static func sections(_ inputs: [FriendLampInput], today: PlanDay, calendar: Calendar) -> FriendLampSections {
        let entries = inputs.map { FriendLampEntry(input: $0, status: status($0, today: today, calendar: calendar)) }
        func section(_ level: FriendLampLevel, _ order: (FriendLampEntry, FriendLampEntry) -> Bool) -> [FriendLampEntry] {
            entries.filter { $0.status.level == level }.sorted { lhs, rhs in
                switch (lhs.status.birthdayInDays, rhs.status.birthdayInDays) {
                case let (left?, right?) where left != right: return left < right
                case (.some, nil): return true
                case (nil, .some): return false
                default: return order(lhs, rhs)
                }
            }
        }
        return FriendLampSections(
            now: section(.red) { lhs, rhs in
                // The overdue share of the rhythm, compared as a fraction without floating point: -Ta / Ra against -Tb / Rb.
                let leftRhythm = FriendRhythm.clamped(lhs.input.rhythmDays), rightRhythm = FriendRhythm.clamped(rhs.input.rhythmDays)
                let left = -(lhs.status.daysLeft ?? 0) * rightRhythm, right = -(rhs.status.daysLeft ?? 0) * leftRhythm
                return left != right ? left > right : bySortName(lhs, rhs)
            },
            soon: section(.yellow) { lhs, rhs in
                let left = lhs.status.daysLeft ?? 0, right = rhs.status.daysLeft ?? 0
                return left != right ? left < right : bySortName(lhs, rhs)
            },
            fine: section(.green) { lhs, rhs in
                if let left = lhs.status.dueDay, let right = rhs.status.dueDay, left != right { return left < right }
                return bySortName(lhs, rhs)
            },
            open: section(.open, bySortName),
            paused: entries.filter { $0.status.level == .paused }.sorted(by: bySortName))
    }

    /// The first red person of the order that is not in `excluding`; `nil` when nobody is red.
    public static func suggestion(_ inputs: [FriendLampInput], today: PlanDay, calendar: Calendar, excluding: Set<UUID>) -> FriendLampEntry? {
        sections(inputs, today: today, calendar: calendar).now.first { !excluding.contains($0.id) }
    }

    /// The order of equal people: by name without regard to case and diacritics, then by id so the order is total.
    private static func bySortName(_ lhs: FriendLampEntry, _ rhs: FriendLampEntry) -> Bool {
        switch lhs.input.sortName.compare(rhs.input.sortName, options: [.caseInsensitive, .diacriticInsensitive]) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

public struct FriendLampEntry: Sendable, Hashable, Identifiable {
    public var input: FriendLampInput
    public var status: FriendLampStatus
    public var id: UUID { input.id }

    public init(input: FriendLampInput, status: FriendLampStatus) {
        self.input = input
        self.status = status
    }
}

/// The people split by level, each section in its order. Birthdays within a week lead every section except `paused`.
public struct FriendLampSections: Sendable, Hashable {
    /// Red: "Jetzt melden".
    public var now: [FriendLampEntry]
    /// Yellow: "Bald".
    public var soon: [FriendLampEntry]
    /// Green: "Alles gut".
    public var fine: [FriendLampEntry]
    /// No contact yet: "Noch offen".
    public var open: [FriendLampEntry]
    public var paused: [FriendLampEntry]

    public init(now: [FriendLampEntry] = [], soon: [FriendLampEntry] = [], fine: [FriendLampEntry] = [],
                open: [FriendLampEntry] = [], paused: [FriendLampEntry] = []) {
        self.now = now
        self.soon = soon
        self.fine = fine
        self.open = open
        self.paused = paused
    }
}
