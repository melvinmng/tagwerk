import Foundation
import TagwerkCore
import Testing

struct StudyGoalArchiveTests {
    private let day = PlanDay(year: 2028, month: 2, day: 29)
    private func goal() -> StudyGoal {
        let sources: [StudySource] = [.book(id: "book", chapterID: UUID()), .note(UUID()), .task(TaskID(source: .local, rawValue: "task"))]
        let unit = StudyUnit(title: "Unit", prompt: "Question", sources: sources, initialMinutes: 45, reviewMinutes: 12)
        return StudyGoal(title: "Exam", exam: .manual(day), bufferDays: 2, units: [unit])
    }

    @Test func roundTripAndDeliberateAnswersRetainOrderAndIds() throws {
        var original = goal()
        original.exam = .event(EventReference(eventKey: "event", externalID: "external", calendarID: "calendar",
                                             title: "", start: Date(timeIntervalSinceReferenceDate: 124.5)))
        var value = try StudyGoalArchive(goal: original)
        let id = original.units[0].id
        for rating in [RecallRating.easy, .hard, .again] {
            let answer = StudyGoalArchive.Answer(unitID: id, day: day, rating: rating)
            try value.record(answer)
            try value.record(answer)
        }
        let restored = try JSONDecoder().decode(StudyGoalArchive.self, from: JSONEncoder().encode(value))
        #expect(restored == value)
        #expect(restored.answers.map(\.rating) == [.easy, .hard, .again])
        #expect(restored.goal.units[0].schedule?.repetitions == 0)
        #expect(restored.goal.units[0].schedule?.dueDay == PlanDay(year: 2028, month: 3, day: 1))
    }

    @Test func invalidOrConflictingAnswerDoesNotChangeProgress() throws {
        let unit = goal()
        var value = try StudyGoalArchive(goal: unit)
        let first = StudyGoalArchive.Answer(unitID: unit.units[0].id, day: day, rating: .hard)
        try value.record(first)
        let saved = value
        #expect(throws: StudyGoalArchive.Failure.duplicateID) {
            try value.record(.init(id: first.id, unitID: first.unitID, day: day, rating: .again))
        }
        #expect(throws: StudyGoalArchive.Failure.invalidAnswer) {
            try value.record(.init(unitID: UUID(), day: day, rating: .again))
        }
        #expect(throws: RecallSchedule.ScheduleError.invalidDay) {
            try value.record(.init(unitID: first.unitID, day: PlanDay(year: 2027, month: 2, day: 29), rating: .easy))
        }
        #expect(value == saved)
    }

    @Test func largeCollectionKeepsUnchangedProgressWhenRemovingAnotherUnit() throws {
        var original = goal()
        original.units += (1...2048).map { StudyUnit(title: "Unit \($0)", initialMinutes: 1, reviewMinutes: 1) }
        var value = try StudyGoalArchive(goal: original)
        for unit in original.units.prefix(2) {
            try value.record(.init(unitID: unit.id, day: day, rating: .easy))
        }
        var edited = value.goal
        edited.units.removeFirst()
        edited.title = "Renamed"
        let updated = try value.editing(edited)
        #expect(updated.answers == [value.answers[1]])
        #expect(updated.goal.units.first == value.goal.units[1])
        #expect(updated.goal.units.count == 2048)
        #expect(try JSONDecoder().decode(StudyGoalArchive.self, from: JSONEncoder().encode(updated)) == updated)
    }

    @Test func rejectsInvalidEffortDatesDuplicatesAndScheduleWithoutLog() throws {
        var draft = goal()
        draft.units[0].preparedMinutes = draft.units[0].initialMinutes
        #expect(throws: StudyGoalArchive.Failure.invalidUnit) { try StudyGoalArchive(goal: draft) }
        draft = goal()
        draft.exam = .manual(PlanDay(year: 2028, month: 2, day: 30))
        #expect(throws: StudyPlan.PlanningError.self) { try StudyGoalArchive(goal: draft) }
        draft = goal()
        draft.units.append(draft.units[0])
        #expect(throws: StudyGoalArchive.Failure.duplicateID) { try StudyGoalArchive(goal: draft) }
        draft = goal()
        try draft.units[0].recordRecall(.easy, on: day)
        #expect(throws: StudyGoalArchive.Failure.invalidAnswer) { try StudyGoalArchive(goal: draft) }
    }

    @Test func rejectsDuplicateIDsAcrossGoalsAndInconsistentOrFutureWireData() throws {
        let first = try StudyGoalArchive(goal: goal())
        let second = try StudyGoalArchive(goal: StudyGoal(title: "Other", exam: .manual(day), units: first.goal.units))
        #expect(throws: StudyGoalArchive.Failure.duplicateID) { try StudyGoalArchive.validateIdentities([first, second]) }
        var value = first
        try value.record(.init(unitID: first.goal.units[0].id, day: day, rating: .hard))
        let data = try JSONEncoder().encode(value)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["answers"] = []
        let inconsistent = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: StudyGoalArchive.Failure.invalidAnswer) { try JSONDecoder().decode(StudyGoalArchive.self, from: inconsistent) }
        object["version"] = 2
        let future = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: StudyGoalArchive.Failure.unsupportedVersion) { try JSONDecoder().decode(StudyGoalArchive.self, from: future) }
    }
}
