import Testing
import TagwerkCore

struct DecisionCalibrationTests {
    typealias Observation = DecisionCalibration.Observation

    @Test func rejectsInvalidPercentagesAndSuppressesSmallSamples() throws {
        #expect(Observation(confidence: -1, occurred: true) == nil)
        #expect(Observation(confidence: 101, occurred: false) == nil)
        let hit = try #require(Observation(confidence: 100, occurred: true))
        for count in 0..<10 {
            #expect(DecisionCalibration.bins(for: Array(repeating: hit, count: count)).isEmpty)
        }
        let bins = DecisionCalibration.bins(for: Array(repeating: hit, count: 10))
        #expect(bins.count == 1)
        #expect(bins.first?.range == 90...100)
        #expect(bins.first?.observedPercent == 100)
    }

    @Test func assignsEveryBoundaryOnceInAscendingOrder() throws {
        let observations = try (0...100).reversed().map { value in
            try #require(Observation(confidence: value, occurred: value % 2 == 0))
        }
        let bins = DecisionCalibration.bins(for: observations)
        #expect(bins.count == 10)
        #expect(bins.flatMap { Array($0.range) } == Array(0...100))
        #expect(bins.map(\.count) == Array(repeating: 10, count: 9) + [11])
        #expect(bins.map(\.hits) == Array(repeating: 5, count: 9) + [6])
        #expect(bins.first?.meanConfidence == 4.5)
        #expect(bins.first?.observedPercent == 50)
        #expect(bins.last?.meanConfidence == 95)
    }

    @Test func thresholdAppliesAcrossBandsAndEmptyBandsAreOmitted() throws {
        let observations = try [0, 9, 10, 19, 20, 29, 89, 90, 99, 100].map { value in
            try #require(Observation(confidence: value, occurred: value == 89))
        }
        let bins = DecisionCalibration.bins(for: observations)
        #expect(bins.map(\.range) == [0...9, 10...19, 20...29, 80...89, 90...100])
        #expect(bins.map(\.observedPercent) == [0, 0, 0, 100, 0])
    }
}
