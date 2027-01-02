import Foundation

/// One conflict boundary. The log and its derived schedules always travel together.
public struct StudyGoalArchive: Codable, Equatable, Sendable, Identifiable {
    public struct Answer: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let unitID: UUID
        public let day: PlanDay
        public let rating: RecallRating

        /// Reuse the same ID when retrying a focus-session completion.
        public init(id: UUID = UUID(), unitID: UUID, day: PlanDay, rating: RecallRating) {
            self.id = id
            self.unitID = unitID
            self.day = day
            self.rating = rating
        }
    }

    public enum Failure: Error, Equatable {
        case unsupportedVersion, invalidGoal, invalidUnit, invalidAnswer, duplicateID
    }

    public let version: Int
    public private(set) var goal: StudyGoal
    public private(set) var answers: [Answer]
    public var id: UUID { goal.id }

    public init(goal: StudyGoal, answers: [Answer] = []) throws {
        try self.init(version: goal.requiresCardArchive ? 2 : 1, goal: goal, answers: answers)
    }

    private init(version: Int, goal: StudyGoal, answers: [Answer]) throws {
        guard version == 2 || !goal.requiresCardArchive else { throw Failure.unsupportedVersion }
        self.version = version
        self.goal = goal
        self.answers = answers
        try validate()
    }

    private enum CodingKeys: CodingKey { case version, goal, answers }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(Int.self, forKey: .version)
        guard version == 1 || version == 2 else { throw Failure.unsupportedVersion }
        try self.init(version: version, goal: values.decode(StudyGoal.self, forKey: .goal),
                      answers: values.decode([Answer].self, forKey: .answers))
    }

    /// Explicitly removing a unit removes only its history. Editing metadata cannot reset a schedule.
    public func editing(_ updated: StudyGoal) throws -> Self {
        guard updated.id == id else { throw Failure.invalidGoal }
        let retained = Set(updated.units.map(\.id))
        // Clearing the last scope must not make an adopted archive look like a legacy row.
        return try Self(version: updated.requiresCardArchive ? 2 : version, goal: updated,
                        answers: answers.filter { retained.contains($0.unitID) })
    }

    public mutating func record(_ answer: Answer) throws {
        if let prior = answers.first(where: { $0.id == answer.id }) {
            guard prior == answer else { throw Failure.duplicateID }
            return
        }
        guard let index = goal.units.firstIndex(where: { $0.id == answer.unitID }) else { throw Failure.invalidAnswer }
        try goal.units[index].recordRecall(answer.rating, on: answer.day)
        answers.append(answer)
    }

    /// Check the whole snapshot too. Independently valid rows may share a unit or focus session.
    public static func validateIdentities(_ values: [Self]) throws {
        var goals = Set<UUID>()
        var units = Set<UUID>()
        var answers = Set<UUID>()
        for value in values {
            guard goals.insert(value.id).inserted else { throw Failure.duplicateID }
            for unit in value.goal.units where !units.insert(unit.id).inserted { throw Failure.duplicateID }
            for answer in value.answers where !answers.insert(answer.id).inserted { throw Failure.duplicateID }
        }
    }

    private func validate() throws {
        func hasText(_ text: String) -> Bool { text.contains { !$0.isWhitespace } }
        guard hasText(goal.title), goal.bufferDays >= 0, goal.cardPace?.isValid != false else {
            throw Failure.invalidGoal
        }
        var scopes = Set<StudyGoalScope>()
        for scope in goal.scopes ?? [] {
            guard scopes.insert(scope).inserted else { throw Failure.duplicateID }
            switch scope {
            case .book(let id, _):
                guard hasText(id) else { throw Failure.invalidGoal }
            case .task(let id):
                guard hasText(id.rawValue), id.source != .local || UUID(uuidString: id.rawValue) != nil
                else { throw Failure.invalidGoal }
            case .folder, .note, .deck: break
            }
        }
        switch goal.exam {
        case .manual(let day):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            try StudyPlan.validate(day, in: calendar)
        case .event(let event):
            guard hasText(event.eventKey), hasText(event.calendarID), event.start.timeIntervalSinceReferenceDate.isFinite
            else { throw Failure.invalidGoal }
        }
        try Self.validateIdentities([self])
        var schedules: [UUID: RecallSchedule] = [:]
        let units = Set(goal.units.map(\.id))
        // Preserve the order of deliberate answers, including multiple attempts on one civil day.
        for answer in answers {
            guard units.contains(answer.unitID) else { throw Failure.invalidAnswer }
            schedules[answer.unitID] = try RecallSchedule.review(answer.rating, on: answer.day, previous: schedules[answer.unitID])
        }
        for unit in goal.units {
            guard hasText(unit.title), unit.preparedMinutes >= 0, unit.preparedMinutes < unit.initialMinutes,
                  unit.reviewMinutes > 0 else { throw Failure.invalidUnit }
            guard unit.schedule == schedules[unit.id] else { throw Failure.invalidAnswer }
            for source in unit.sources {
                switch source {
                case .book(let id, _): guard hasText(id) else { throw Failure.invalidUnit }
                case .task(let id): guard hasText(id.rawValue) else { throw Failure.invalidUnit }
                case .note: break
                }
            }
        }
    }
}
