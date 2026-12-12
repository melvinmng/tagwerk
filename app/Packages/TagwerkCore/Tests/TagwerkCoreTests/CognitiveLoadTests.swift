import Foundation
import Testing
@testable import TagwerkCore

struct CognitiveLoadTests {
    @Test func manualRating_winsOverListDefaultAndAI() {
        let result = resolveLoad(manual: .low, listDefault: .high, ai: .medium, aiEnabled: true)
        #expect(result == RatedLoad(level: .low, source: .manual))
    }

    @Test func listDefault_winsOverAI() {
        let result = resolveLoad(manual: nil, listDefault: .medium, ai: .high, aiEnabled: true)
        #expect(result == RatedLoad(level: .medium, source: .derived))
    }

    @Test func aiRating_countsOnlyWhenEnabled() {
        #expect(resolveLoad(manual: nil, listDefault: nil, ai: .high, aiEnabled: true)
            == RatedLoad(level: .high, source: .ai))
        #expect(resolveLoad(manual: nil, listDefault: nil, ai: .high, aiEnabled: false) == nil)
    }

    @Test func disabledAI_doesNotHideLowerPriorityValues() {
        // A stored AI rating is ignored, but the list default below it in the order is not affected.
        #expect(resolveLoad(manual: nil, listDefault: .low, ai: .high, aiEnabled: false)
            == RatedLoad(level: .low, source: .derived))
    }

    @Test func nothingKnown_resolvesToNil() {
        #expect(resolveLoad(manual: nil, listDefault: nil, ai: nil, aiEnabled: true) == nil)
        #expect(resolveLoad(manual: nil, listDefault: nil, ai: nil, aiEnabled: false) == nil)
    }

    @Test func rawValues_areStable() {
        #expect(CognitiveLoad.allCases.map(\.rawValue) == ["low", "medium", "high"])
        #expect([CognitiveLoadSource.manual, .derived, .ai].map(\.rawValue) == ["manual", "derived", "ai"])
    }

    @Test func ratedLoad_roundTripsThroughJSON() throws {
        let value = RatedLoad(level: .medium, source: .ai)
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(RatedLoad.self, from: data) == value)
    }
}
