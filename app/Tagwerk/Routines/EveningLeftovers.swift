import Foundation
import Observation
import TagwerkCore

/// Tracks individual actions separately from the bulk move and its undo history.
@MainActor
@Observable
final class EveningLeftovers {
    enum Action {
        case move(PlanDay)
        case complete
    }

    private(set) var report: LeftoverSheet.Report?
    private(set) var reportID = UUID()
    private(set) var pending: Set<TaskID> = []
    private(set) var failures: [TaskID: String] = [:]

    func show(_ report: LeftoverSheet.Report?) {
        reportID = UUID()
        self.report = report
        failures.removeAll()
    }

    /// Reserve the row before scheduling the write. A replacement report can list the same task again.
    @discardableResult
    func resolve(_ id: TaskID, action: Action, planning: PlanningModel) -> Task<Void, Never>? {
        guard report?.unplacedTasks.contains(where: { $0.id == id }) == true,
              pending.insert(id).inserted else { return nil }
        failures[id] = nil
        let origin = reportID
        return Task {
            defer { pending.remove(id) }
            let failure: String?
            switch action {
            case .move(let day):
                if planning.planStore.confirmsAssignment(id, to: day) {
                    failure = String(localized: "Die Aufgabe ist schon für diesen Tag geplant. Wähle ein anderes Datum.")
                } else if await planning.moveTask(id, to: day) {
                    // A reload can prune an assignment if its task disappeared from the source.
                    failure = planning.planStore.confirmsAssignment(id, to: day) ? nil : String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen.")
                } else {
                    failure = String(localized: "Dieser Tag liegt vor dem persönlichen Startdatum.")
                }
            case .complete:
                let written = await planning.taskList.complete(id)
                failure = written == nil ? String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen.") : nil
                await planning.reload()
            }
            guard origin == reportID else { return }
            if let failure {
                failures[id] = failure
            } else {
                report?.unplacedTasks.removeAll { $0.id == id }
                report?.unplaced -= 1
            }
        }
    }
}
