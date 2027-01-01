import CryptoKit
import Foundation
import Observation
import TagwerkCore

/// A day-specific, opaque link. Neither the calendar nor a saved proposal needs a goal ID,
/// a title from the study library, source references or prompts.
enum StudyBlock {
    static var title: String { String(localized: "Lernzeit") }

    static func key(day: PlanDay, goalID: UUID, unitID: UUID) -> String {
        let identity = "\(day.year)-\(day.month)-\(day.day)/\(goalID)/\(unitID)"
        return StudyBlockLink.prefix + SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func key(of event: CalendarEvent) -> String? {
        guard !event.isCancelled, let key = event.url?.absoluteString, StudyBlockLink.matches(key) else { return nil }
        return key
    }
}

struct StudySession: Equatable, Identifiable {
    let day: PlanDay
    let allocation: StudyPlan.Allocation
    let original: StudyGoalArchive
    var id: String { StudyBlock.key(day: day, goalID: allocation.goalID, unitID: allocation.unitID) }

    var input: PlanInputTask {
        let due = DueDate(year: day.year, month: day.month, day: day.day)
        var task = PlanInputTask(id: id, source: .local, title: StudyBlock.title, due: due, priority: nil,
                                 minutes: allocation.minutes, important: false, plannedDay: day, anchor: nil)
        task.remainingMinutes = allocation.minutes
        task.usesExactDuration = true
        return task
    }
}

/// Consent lasts for this app session and today only. The rule planner and the local
/// acceptance checks share this selection. It never enters the task list or model input.
@MainActor
@Observable
final class StudyDayCandidates {
    private(set) var selected: [String: StudySession] = [:]
    @ObservationIgnored private var expectations: ([TaskItem], Date) -> [String: Int] = { _, _ in [:] }

    fileprivate func select(_ session: StudySession, using service: DeadlineCapacityService) async throws {
        let current = try await Self.read(service)
        guard current.hasCalendarAccess, current.sessions.contains(session), !current.booked.contains(session.id)
        else { throw StudyGoalStore.Failure.changed }
        expectations = service.expectations
        selected[session.id] = session
    }

    func remove(_ key: String) { selected.removeValue(forKey: key) }

    func clear() { selected.removeAll() }

    private static func read(_ service: DeadlineCapacityService) async throws -> StudySchedule {
        let store = StudyGoalStore(context: service.planning.marks.modelContext, settings: service.planning.settings)
        return try await store.schedule(using: service)
    }

    /// Recheck calendar, estimates, linked deadlines and the original goal before proposing or writing.
    func refresh(in planning: PlanningModel) async {
        guard !selected.isEmpty else { return }
        let service = DeadlineCapacityService(planning: planning, expectations: expectations)
        guard let current = try? await Self.read(service), current.hasCalendarAccess else {
            clear()
            return
        }
        selected = selected.filter { !current.booked.contains($0.key) && current.sessions.contains($0.value) }
    }

    func inputs(for day: PlanDay, planning: PlanningModel) -> [PlanInputTask] {
        guard planning.settings.studyGoalsModuleEnabled, day == planning.today else { return [] }
        return selected.values.filter { $0.day == day }.map(\.input).sorted { $0.id < $1.id }
    }
}

extension PlanSuggestion {
    var isStudyBlock: Bool { kind == .block && isRuleBased && StudyBlockLink.matches(taskKey) }
}

extension DayPlanner {
    /// Stage only what the person just reviewed. Generation still requires a tap on the day bar.
    func selectStudy(_ session: StudySession, using service: DeadlineCapacityService) async throws {
        guard service.planning === planning else { throw StudyGoalStore.Failure.changed }
        try await planning.studyCandidates.select(session, using: service)
    }

    /// Withdrawing a selection also removes it from any saved preview, keeping unrelated proposals.
    @discardableResult
    func withdrawStudy(_ key: String? = nil) -> Bool {
        var changed = false
        if let key { planning.studyCandidates.remove(key) } else { planning.studyCandidates.clear() }
        func withdrawn(_ value: String) -> Bool { StudyBlockLink.matches(value) && (key == nil || value == key) }
        for var batch in store.batches() where batch.origin == .rules && batch.taskKeys.contains(where: withdrawn) {
            batch.suggestions.removeAll { withdrawn($0.taskKey) }
            batch.unscheduled.removeAll { withdrawn($0.taskKey) }
            batch.revisionUndo = nil
            batch.warnings = refreshedWarnings(of: batch)
            store.update(batch)
            changed = true
        }
        return changed
    }
}

extension PlanningModel {
    func allowsStudyBlock(_ block: PlanSuggestion, in ruleIDs: Set<UUID>) -> Bool {
        guard block.isStudyBlock, ruleIDs.contains(block.id), settings.studyGoalsModuleEnabled, block.day == today,
              let session = studyCandidates.selected[block.taskKey], session.day == block.day,
              session.allocation.minutes == block.minutes else { return false }
        return !days.contains { plan in plan.events.contains { StudyBlock.key(of: $0) == block.taskKey } }
    }
}
