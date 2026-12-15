import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Day planner design §10.1 item 6 and §7: a batch knows who made it, a rule-based suggestion carries the code of its
/// reason and the demand of its task, and the batch keeps the soft warnings. Batches stored before these fields existed
/// read as AI batches.
@MainActor
struct SuggestionBatchOriginTests {
    let container: ModelContainer
    let store: SuggestionStore
    let day = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = SuggestionStore(context: container.mainContext)
    }

    private func block(_ key: String = "local:a") -> PlanSuggestion {
        PlanSuggestion(id: UUID(), kind: .block, taskKey: key, title: "Konzept", day: day, startMinutes: 9 * 60, minutes: 60,
                       reason: "Nächste nach Rang", reasonCode: "firstFit", load: .high)
    }

    private func batch(origin: SuggestionOrigin = .rules, warnings: [DayPlanWarning] = []) -> SuggestionBatch {
        SuggestionBatch(id: UUID(), scope: .day, days: [day], createdAt: Date(timeIntervalSince1970: 1_000), suggestions: [block()],
                        unscheduled: [UnscheduledTask(taskKey: "local:b", title: "Bericht", reason: "Kein Platz",
                                                      code: "takenByHigherRank")],
                        risks: [], estimates: [:], origin: origin, warnings: warnings)
    }

    @Test func origin_isStored() {
        store.replace(with: batch(origin: .rules))
        #expect(store.batches().map(\.origin) == [.rules])
    }

    @Test func batchWithoutOriginReadsAsAI() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(batch(origin: .rules))) as? [String: Any])
        object.removeValue(forKey: "origin")
        object.removeValue(forKey: "warnings")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(SuggestionBatch.self, from: legacy)
        #expect(decoded.origin == .ai)
        #expect(decoded.warnings.isEmpty)
        #expect(decoded.suggestions.count == 1)
    }

    @Test func aiBatchBuiltWithoutOrigin_defaultsToAI() {
        let made = SuggestionBatch(id: UUID(), scope: .day, days: [day], createdAt: .now, suggestions: [], unscheduled: [],
                                   risks: [], estimates: [:])
        #expect(made.origin == .ai)
    }

    @Test func suggestionCarriesReasonCodeAndLoad() throws {
        store.replace(with: batch())
        let stored = try #require(store.batches().first?.suggestions.first)
        #expect(stored.reasonCode == "firstFit")
        #expect(stored.load == .high)
        #expect(store.batches().first?.unscheduled.first?.code == "takenByHigherRank")
    }

    @Test func suggestionWithoutNewFields_stillDecodes() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(block())) as? [String: Any])
        object.removeValue(forKey: "reasonCode")
        object.removeValue(forKey: "load")
        let decoded = try JSONDecoder().decode(PlanSuggestion.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.reasonCode == nil)
        #expect(decoded.load == nil)
    }

    @Test func warnings_areStoredWithTheBatch() {
        let warnings: [DayPlanWarning] = [
            .strainStretch(taskKeys: ["local:a", "local:b"], startMinute: 780, endMinute: 930, loadMinutes: 150,
                           focusMinutes: 90, cause: .noAlternative),
            .unratedShare(unrated: 2, total: 3),
        ]
        store.replace(with: batch(warnings: warnings))
        #expect(store.batches().first?.warnings == warnings)
    }

    @Test func newBatchReplacesAnOpenBatchOfTheSameDay_whateverTheOrigin() {
        store.replace(with: batch(origin: .ai))
        store.replace(with: batch(origin: .rules))
        #expect(store.batches().map(\.origin) == [.rules])
    }
}
