import Foundation
import TagwerkCore
import Testing

struct FSRS6Tests {
    @Test func firstReviewForEachGrade() throws {
        #expect(FSRS6.Grade.allCases.map(\.rawValue) == [1, 2, 3, 4])
        let cases: [(FSRS6.Grade, Double, Double, Int)] = [
            (.again, 0.212, 6.4133, 1),
            (.hard, 1.2931, 5.112170705601056, 1),
            (.good, 2.3065, 2.118103970459016, 2),
            (.easy, 8.2956, 1, 8),
        ]
        for (grade, stability, difficulty, intervalDays) in cases {
            let state = try FSRS6.review(grade, elapsedDays: 0, previous: nil)
            #expect(abs(state.stability - stability) < 1e-10)
            #expect(abs(state.difficulty - difficulty) < 1e-10)
            #expect(state.intervalDays == intervalDays)
        }
    }

    @Test(arguments: [0.9, 0.95])
    func referenceSequence(retention: Double) throws {
        // py-fsrs v6.3.2 with learning and relearning steps empty and fuzzing disabled.
        let steps: [(grade: FSRS6.Grade, days: Int, stability: Double, difficulty: Double, days90: Int, days95: Int)] = [
            (.good, 0, 2.3065, 2.118103970459016, 2, 1),
            (.hard, 2, 7.513320366762569, 4.752858488532557, 8, 3),
            (.good, 4, 18.67693420228935, 4.743333999340863, 19, 8),
            (.easy, 9, 59.90593989638359, 2.9720295518530486, 60, 24),
            (.again, 90, 3.3464984849021353, 7.675182273189983, 3, 1),
            (.again, 0, 1.0973627399682715, 9.221076591254928, 1, 1),
            (.hard, 0, 1.0973627399682715, 9.468142712741011, 1, 1),
            (.good, 0, 1.1459939370431005, 9.453902939325108, 1, 1),
            (.easy, 0, 2.0529578534474284, 9.256651119067424, 2, 1),
            (.good, 3, 4.269055286589397, 9.242622837245195, 4, 2),
        ]

        var previous: FSRS6.State?
        for step in steps {
            let state = try FSRS6.review(step.grade, elapsedDays: step.days, previous: previous, retention: retention)
            #expect(abs(state.stability - step.stability) < 1e-10)
            #expect(abs(state.difficulty - step.difficulty) < 1e-10)
            #expect(state.intervalDays == (retention == 0.9 ? step.days90 : step.days95))
            #expect(state == (try FSRS6.review(
                step.grade, elapsedDays: step.days, previous: previous, retention: retention
            )))
            previous = state
        }
    }

    @Test func appliesPostLapseCapAndMinimumStability() throws {
        let low = FSRS6.State(stability: 0.001, difficulty: 10, intervalDays: 1)
        let sameDayLapse = try FSRS6.review(.again, elapsedDays: 0, previous: low)
        let laterLapse = try FSRS6.review(.again, elapsedDays: 1, previous: low)
        #expect(sameDayLapse.stability == 0.001)
        #expect(laterLapse.stability == 0.001)

        let fragile = FSRS6.State(stability: 0.1, difficulty: 1, intervalDays: 1)
        let delayedLapse = try FSRS6.review(.again, elapsedDays: 365, previous: fragile)
        #expect(abs(delayedLapse.stability - 0.09517279993343508) < 1e-10)
    }

    @Test func roundsTiesToEvenAndKeepsIntervalsInBounds() throws {
        for (stability, expectedDays) in [(2.5, 2), (3.5, 4)] {
            let previous = FSRS6.State(stability: stability, difficulty: 5, intervalDays: 2)
            let state = try FSRS6.review(.hard, elapsedDays: 0, previous: previous)
            #expect(state.intervalDays == expectedDays)
        }

        let shortest = try FSRS6.review(.easy, elapsedDays: 0, previous: nil, retention: (1.0).nextDown)
        let longest = try FSRS6.review(
            .easy, elapsedDays: 0, previous: nil, retention: Double.leastNonzeroMagnitude
        )
        #expect(shortest.intervalDays == 1)
        #expect(longest.intervalDays == 36_500)
    }

    @Test func gradeAndStateRoundTripThroughCodable() throws {
        let grades = FSRS6.Grade.allCases
        let state = try FSRS6.review(.good, elapsedDays: 0, previous: nil)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode([Int].self, from: encoder.encode(grades)) == [1, 2, 3, 4])
        #expect(try decoder.decode([FSRS6.Grade].self, from: encoder.encode(grades)) == grades)
        #expect(try decoder.decode(FSRS6.State.self, from: encoder.encode(state)) == state)
    }

    @Test func rejectsInvalidNumericInputs() {
        #expect(throws: FSRS6.ReviewError.invalidElapsedDays) {
            try FSRS6.review(.good, elapsedDays: -1, previous: nil)
        }
        for retention in [Double.nan, .infinity, -.infinity, -0.1, 0, 1, 1.1] {
            #expect(throws: FSRS6.ReviewError.invalidRetention) {
                try FSRS6.review(.good, elapsedDays: 0, previous: nil, retention: retention)
            }
        }
        for stability in [Double.nan, .infinity, -.infinity, -1, 0, 0.0009] {
            let state = FSRS6.State(stability: stability, difficulty: 5, intervalDays: 1)
            #expect(throws: FSRS6.ReviewError.invalidState) {
                try FSRS6.review(.good, elapsedDays: 1, previous: state)
            }
        }
        for difficulty in [Double.nan, .infinity, -.infinity, 0.99, 10.01] {
            let state = FSRS6.State(stability: 1, difficulty: difficulty, intervalDays: 1)
            #expect(throws: FSRS6.ReviewError.invalidState) {
                try FSRS6.review(.good, elapsedDays: 1, previous: state)
            }
        }
        for intervalDays in [-1, 0, 36_501] {
            let state = FSRS6.State(stability: 1, difficulty: 5, intervalDays: intervalDays)
            #expect(throws: FSRS6.ReviewError.invalidState) {
                try FSRS6.review(.good, elapsedDays: 1, previous: state)
            }
        }
    }
}
