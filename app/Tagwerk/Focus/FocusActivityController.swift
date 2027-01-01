import ActivityKit
import Foundation

/// ActivityKit behind `FocusActivityControlling`. Errors are ignored on purpose: without Live Activities (switched off in
/// the settings) the timer still works; nothing about the session is logged.
@MainActor
final class FocusActivityController: FocusActivityControlling {
    private typealias FocusContent = ActivityContent<FocusActivityAttributes.ContentState>

    /// Identifier of the activity of the running session.
    private var activityID: String?
    /// Incremented on every `end()` so an in-flight `start(_:)` aborts before requesting an activity.
    private var generation = 0

    static func state(for content: FocusActivityContent) -> FocusActivityAttributes.ContentState {
        let kind: FocusActivityAttributes.ContentState.Kind = switch content.kind {
        case .work: .work
        case .shortBreak: .shortBreak
        case .longBreak: .longBreak
        case .finished: .finished
        }
        let nextKind: FocusActivityAttributes.ContentState.Kind? = switch content.nextKind {
        case .work: .work
        case .shortBreak: .shortBreak
        case .longBreak: .longBreak
        case .finished: .finished
        case nil: nil
        }
        return .init(kind: kind, phaseEnd: content.phaseEnd, pausedRemaining: content.pausedRemaining,
                     round: content.round, rounds: content.rounds, phaseSeconds: content.phaseSeconds,
                     nextKind: nextKind, nextPhaseMinutes: content.nextPhaseMinutes)
    }

    /// The activity turns stale when the phase ends, so the lock screen can offer the choices.
    private func activityContent(_ content: FocusActivityContent) -> FocusContent {
        ActivityContent(state: Self.state(for: content), staleDate: content.phaseEnd)
    }

    func adopt(for sessionID: UUID?) -> Bool {
        let existing = Activity<FocusActivityAttributes>.activities
        guard let matching = existing.first(where: { sessionID == nil || $0.attributes.sessionID == sessionID }) else {
            return false
        }
        activityID = matching.id
        let extras = existing.map(\.id).filter { $0 != matching.id }
        if !extras.isEmpty { Task { await Self.end(only: Set(extras)) } }
        return true
    }

    func start(_ content: FocusActivityContent) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let current = generation
        // Never two: a leftover activity ends before the new one starts.
        await endExistingActivities()
        guard generation == current else { return }
        let attributes = FocusActivityAttributes(title: content.title, isPomodoro: content.isPomodoro,
                                                 hasTask: content.hasTask, sessionID: content.sessionID)
        activityID = (try? Activity.request(attributes: attributes, content: activityContent(content), pushType: nil))?.id
    }

    func update(_ content: FocusActivityContent) async {
        guard let activityID else { return }
        await Self.update(id: activityID, content: activityContent(content))
    }

    func end() async {
        generation += 1
        activityID = nil
        await endExistingActivities()
    }

    // Activities are not Sendable, so they are looked up by identifier inside nonisolated helpers.

    private nonisolated static func update(id: String, content: FocusContent) async {
        for activity in Activity<FocusActivityAttributes>.activities where activity.id == id {
            await activity.update(content)
        }
    }

    /// Capture the identifiers before suspending so delayed cleanup cannot end a newer session.
    private func endExistingActivities() async {
        let ids = Set(Activity<FocusActivityAttributes>.activities.map(\.id))
        if !ids.isEmpty { await Self.end(only: ids) }
    }

    private nonisolated static func end(only ids: Set<String>) async {
        for activity in Activity<FocusActivityAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
