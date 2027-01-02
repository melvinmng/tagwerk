import Foundation

enum WakeChallenge: String, Codable, CaseIterable, Identifiable {
    case colors, typing, math, symbol, memory, steps, code, shake, photo, squat, hunt, beat
    var id: String { rawValue }
    var name: String {
        switch self {
        case .colors: String(localized: "Farbkacheln")
        case .typing: String(localized: "Abtippen")
        case .math: String(localized: "Rechnen")
        case .symbol: String(localized: "Fehlendes Zeichen")
        case .memory: String(localized: "Merken")
        case .steps: String(localized: "Schritte")
        case .code: String(localized: "QR- oder Strichcode")
        case .shake: String(localized: "Schütteln")
        case .photo: String(localized: "Vergleichsfoto")
        case .squat: String(localized: "Kniebeugen")
        case .hunt: String(localized: "Gegenstand finden")
        case .beat: String(localized: "Im Takt sprechen")
        }
    }
}

enum HomeObject: String, Codable, CaseIterable, Identifiable {
    case chair, table, bed, sofa, clock, toilet, lamp, sink
    var id: String { rawValue }
    var name: String {
        switch self {
        case .chair: String(localized: "Stuhl")
        case .table: String(localized: "Tisch")
        case .bed: String(localized: "Bett")
        case .sofa: String(localized: "Sofa")
        case .clock: String(localized: "Uhr")
        case .toilet: String(localized: "Toilette")
        case .lamp: String(localized: "Lampe")
        case .sink: String(localized: "Waschbecken")
        }
    }

    func matches(_ identifier: String) -> Bool {
        let labels = identifier.lowercased().components(separatedBy: CharacterSet.letters.inverted)
        return labels.contains(rawValue) || (self == .sofa && labels.contains("couch"))
    }
}

struct WakeStep: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: WakeChallenge
    var difficulty = 2
    var repetitions = 1
    var targets: Set<HomeObject> = []
    var reference: Data?
    var barcode = ""

    var ready: Bool {
        switch kind {
        case .hunt: !targets.isEmpty
        case .photo: reference != nil
        case .code: !barcode.isEmpty
        default: true
        }
    }
}

enum WakeSound: Int, CaseIterable {
    case rising = 0, dawn = 1, system = 2

    var title: String {
        switch self {
        case .rising: String(localized: "Ansteigend")
        case .dawn: String(localized: "Morgenlicht")
        case .system: String(localized: "iOS-Standard")
        }
    }

    var resource: String? {
        switch self {
        case .rising: "Rise"
        case .dawn: "Dawn"
        case .system: nil
        }
    }
}

struct WakeOptions: Codable, Equatable {
    var steps: [WakeStep] = []
    var random = false
    var snooze = 5
    var limit = 0
    var verify = false
    var delay = 5
    var verificationStep: WakeStep?
    var boost = true
    var volume = 0.65
    var sound = WakeSound.rising.rawValue
    var tone: WakeSound { WakeSound(rawValue: sound) ?? .system }

    var ready: Bool {
        steps.allSatisfy(\.ready) && (!verify || verificationStep?.ready != false)
    }

    func sequence() -> [WakeStep] {
        let chosen = random ? steps.randomElement().map { [$0] } ?? [] : steps
        return chosen.flatMap { Array(repeating: $0, count: $0.repetitions) }
    }

    var verification: WakeOptions? {
        guard verify else { return nil }
        var result = self
        result.steps = verificationStep.map { [$0] } ?? []
        result.verify = false
        result.limit = 0
        return result
    }
}

struct WakePlan: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = String(localized: "Wecker")

    var customTitle: String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == String(localized: "Wecker") ? nil : name
    }

    var enabled = true
    var time = 420
    var weekdays: Set<Int> = []
    var date: Date = .now
    var options = WakeOptions()
    var exception: Exception?
    var skippedDays: [Date]?

    /// The date picker displays today for earlier dates without updating its binding.
    /// Keep the draft on that same day even if only the time wheel is changed.
    func editingDraft(now: Date, calendar: Calendar = .current) -> WakePlan {
        guard weekdays.isEmpty else { return self }
        var draft = self
        draft.date = max(date, calendar.startOfDay(for: now))
        return draft
    }

    /// The date picker edits a calendar day. Weekly schedules hide that field entirely.
    func hasEditorChanges(from openingDraft: WakePlan, calendar: Calendar = .current) -> Bool {
        var baseline = openingDraft
        if !weekdays.isEmpty || calendar.isDate(date, inSameDayAs: baseline.date) {
            baseline.date = date
        }
        return self != baseline
    }

    /// Only changes to the alarm's settings turn it on. The editor takes a
    /// new baseline after an explicit switch action, so switching off still works.
    func activatingEdits(since baseline: WakePlan, now: Date, calendar: Calendar = .current) -> WakePlan {
        var previous = baseline
        previous.enabled = enabled
        guard id == previous.id, self != previous else { return self }
        // Reactivate a disabled one-off at the next local time unless the user
        // chose a different date. Keep skips and exceptions on weekly alarms.
        if weekdays.isEmpty, previous.weekdays.isEmpty, date == previous.date,
           (!baseline.enabled || time == previous.time),
           Self.at(time, on: date, calendar: calendar) <= now {
            return settingEnabled(true, now: now, calendar: calendar)
        }
        var result = self
        result.enabled = true
        return result
    }

    /// A copy starts with the regular schedule, without skips or one-off overrides.
    func duplicate() -> WakePlan {
        var copy = WakePlan(title: title, enabled: enabled, time: time, weekdays: weekdays, date: date, options: options)
        for index in copy.options.steps.indices {
            copy.options.steps[index].id = UUID()
        }
        copy.options.verificationStep?.id = UUID()
        return copy
    }

    func settingEnabled(_ value: Bool, now: Date, calendar: Calendar = .current) -> WakePlan {
        var result = self
        result.enabled = value
        if value {
            result.skippedDays = nil
            if weekdays.isEmpty, Self.at(time, on: date, calendar: calendar) <= now {
                result.date = Self.at(time, on: now, calendar: calendar) > now
                    ? now : calendar.date(byAdding: .day, value: 1, to: now) ?? now
            }
        }
        return result
    }

    func skipping(_ fire: Date, after now: Date, calendar: Calendar = .current) -> WakePlan? {
        guard next(after: now, calendar: calendar) == fire else { return nil }
        var result = self
        if weekdays.isEmpty {
            result.enabled = false
        } else {
            result.skippedDays = (skippedDays ?? []) + [calendar.startOfDay(for: fire)]
        }
        return result
    }

    /// Resolve a skip with the same local time and one-off override that would apply after restoring it.
    func skippedOccurrences(after now: Date, calendar: Calendar = .current) -> [Date] {
        guard !weekdays.isEmpty, let skippedDays, !skippedDays.isEmpty else { return [] }
        var schedule = self
        schedule.enabled = true
        schedule.skippedDays = nil
        let fires = skippedDays.compactMap { schedule.occurrence(on: $0, calendar: calendar) }
        return Set(fires.filter { $0 > now }).sorted()
    }

    /// Ignore stale selections if the alarm time changed or has already passed.
    func restoring(_ fire: Date, after now: Date, calendar: Calendar = .current) -> WakePlan? {
        guard skippedOccurrences(after: now, calendar: calendar).contains(fire) else { return nil }
        var result = self
        result.skippedDays?.removeAll { calendar.isDate($0, inSameDayAs: fire) }
        if result.skippedDays?.isEmpty == true { result.skippedDays = nil }
        return result
    }

    // AlarmKit cannot exclude individual dates from a weekly schedule.
    // Bridge only affected weekdays until the regular series is restored.
    func bridge(after now: Date, calendar: Calendar = .current) -> (weekly: Set<Int>, fixed: [Date]) {
        let today = calendar.startOfDay(for: now)
        let specialDays = ((skippedDays ?? []) + [exception?.date].compactMap { $0 }).filter { $0 >= today }
        let affected = Set(specialDays.map { calendar.component(.weekday, from: $0) })
        var fixed: [Date] = []
        if let last = specialDays.max(), let end = calendar.date(byAdding: .day, value: 28, to: last) {
            var day = today
            while day <= end {
                if affected.contains(calendar.component(.weekday, from: day)),
                   let fire = occurrence(on: day, calendar: calendar), fire > now {
                    fixed.append(fire)
                }
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = tomorrow
            }
        }
        return (weekdays.subtracting(affected), fixed)
    }

    struct Exception: Codable, Equatable {
        var date: Date
        var options: WakeOptions
    }

    static func at(_ minute: Int, on day: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
    }

    func occurrence(on day: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        if !weekdays.isEmpty, skippedDays?.contains(where: { calendar.isDate($0, inSameDayAs: day) }) == true { return nil }
        if !weekdays.isEmpty, let exception, calendar.isDate(exception.date, inSameDayAs: day) { return exception.date }
        let applies = weekdays.isEmpty ? calendar.isDate(date, inSameDayAs: day) : weekdays.contains(calendar.component(.weekday, from: day))
        return applies ? Self.at(time, on: day, calendar: calendar) : nil
    }

    func next(after now: Date, calendar: Calendar = .current) -> Date? {
        if weekdays.isEmpty {
            guard let fire = occurrence(on: date, calendar: calendar), fire > now else { return nil }
            return fire
        }
        for offset in 0...(7 * ((skippedDays?.count ?? 0) + 2)) {
            if let day = calendar.date(byAdding: .day, value: offset, to: now),
               let fire = occurrence(on: day, calendar: calendar), fire > now { return fire }
        }
        return nil
    }

    func editingOccurrence(on day: Date) -> WakePlan {
        var draft = self
        draft.date = day
        if !weekdays.isEmpty, let exception, Calendar.current.isDate(exception.date, inSameDayAs: day) {
            draft.time = Calendar.current.component(.hour, from: exception.date) * 60 + Calendar.current.component(.minute, from: exception.date)
            draft.options = exception.options
        }
        return draft
    }

    func changingOccurrence(to draft: WakePlan) -> WakePlan {
        guard !weekdays.isEmpty else { return draft }
        var result = self
        result.enabled = draft.enabled
        result.exception = Exception(date: Self.at(draft.time, on: draft.date), options: draft.options)
        return result
    }
}

struct WakeSchedulePreview {
    let fire: Date
    let matchingAlarms: [WakePlan]

    init?(plan: WakePlan, on day: Date? = nil, after now: Date, among plans: [WakePlan],
          calendar: Calendar = .current) {
        guard plan.enabled else { return nil }
        let next = if let day {
            plan.occurrence(on: day, calendar: calendar)
        } else {
            plan.next(after: now, calendar: calendar)
        }
        guard let next, next > now else { return nil }
        fire = next
        matchingAlarms = plans.filter { other in
            guard other.id != plan.id, let occurrence = other.occurrence(on: next, calendar: calendar),
                  occurrence > now else { return false }
            return calendar.isDate(occurrence, equalTo: next, toGranularity: .minute)
        }
    }
}

struct WakeListEntry: Identifiable {
    let plan: WakePlan
    let fire: Date?
    var id: UUID { plan.id }

    static func ordered(_ plans: [WakePlan], after now: Date, calendar: Calendar = .current) -> [WakeListEntry] {
        plans.map { WakeListEntry(plan: $0, fire: $0.next(after: now, calendar: calendar)) }
            .sorted { lhs, rhs in
                switch (lhs.fire, rhs.fire) {
                case let (left?, right?): left < right
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): lhs.plan.time < rhs.plan.time
                }
            }
    }
}

extension WakeStep {
    var missingSetup: String? {
        guard !ready else { return nil }
        switch kind {
        case .code: return String(localized: "Code fehlt")
        case .photo: return String(localized: "Foto fehlt")
        case .hunt: return String(localized: "Gegenstand auswählen")
        default: return nil
        }
    }

    var motionGoal: Int { difficulty * (kind == .steps ? 10 : kind == .shake ? 4 : 2) }
    var captureGoal: Int { (difficulty + 1) / 2 }

    var challengeSummary: String {
        switch kind {
        case .steps, .squat: return "\(motionGoal) \(kind.name)"
        case .shake: return String(localized: "\(motionGoal)-mal schütteln")
        case .memory, .colors: return String(localized: "\(difficulty + 1) Felder")
        case .beat: return String(localized: "\(difficulty)-mal „Hallo“")
        case .photo, .code, .hunt: return String(localized: "\(captureGoal) × \(kind.name)")
        case .math: return difficulty < 4 ? String(localized: "Addition") : String(localized: "Multiplikation")
        case .symbol: return String(localized: "Plus oder Minus")
        case .typing: return phrase
        }
    }

    /// Both the fixed example in the editor and each random puzzle use these operands.
    func calculation(left: Int, right: Int) -> (prompt: String, answer: String) {
        let first = left + (difficulty - 1) * 13
        if difficulty < 4 {
            let second = right * difficulty
            return ("\(first) + \(second)", String(first + second))
        }
        return ("\(first) × \(right)", String(first * right))
    }

    func missingSign(left: Int, right: Int, plus: Bool) -> String {
        let first = left + (difficulty - 1) * 13
        let second = right * difficulty
        return String(localized: "\(first)  ?  \(second) = \(plus ? first + second : first - second)")
    }

    var challengeExample: String? {
        switch kind {
        case .math:
            let question = calculation(left: 6, right: 7).prompt
            return String(localized: "Beispiel · \(question) = ?")
        case .symbol:
            let question = missingSign(left: 6, right: 7, plus: true)
            return String(localized: "Beispiel · \(question)")
        case .memory: return String(localized: "Merke dir die markierten Felder.")
        case .colors: return String(localized: "Finde die goldenen Felder.")
        default: return nil
        }
    }

    var phrase: String {
        switch difficulty {
        case 1: String(localized: "Guten Morgen")
        case 2: String(localized: "Heute starte ich wach")
        case 3: String(localized: "Der Tag beginnt mit Licht")
        case 4: String(localized: "Ich nehme mir heute Zeit für mich")
        default: String(localized: "Mit einem klaren Kopf beginne ich diesen neuen Tag")
        }
    }
}
