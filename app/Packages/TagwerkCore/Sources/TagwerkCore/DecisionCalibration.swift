/// Descriptive calibration of binary predictions. Each completed review contributes one observation.
public enum DecisionCalibration {
    public static let minimumReviews = 10

    public struct Observation: Sendable, Equatable {
        public let confidence: Int
        public let occurred: Bool

        public init?(confidence: Int, occurred: Bool) {
            guard (0...100).contains(confidence) else { return nil }
            self.confidence = confidence
            self.occurred = occurred
        }
    }

    public struct Bin: Sendable, Equatable {
        public let range: ClosedRange<Int>
        public let count: Int
        public let hits: Int
        public let meanConfidence: Double
        public var observedPercent: Double { 100 * Double(hits) / Double(count) }
    }

    /// Ten percentage-point bands. The last includes 100%. Empty bands carry no information.
    public static func bins(for observations: [Observation]) -> [Bin] {
        guard observations.count >= minimumReviews else { return [] }
        let groups = Dictionary(grouping: observations) { min($0.confidence / 10, 9) }
        return groups.keys.sorted().compactMap { index in
            guard let group = groups[index] else { return nil }
            let lower = index * 10
            let upper = index == 9 ? 100 : lower + 9
            let sum = group.reduce(0.0) { $0 + Double($1.confidence) }
            return Bin(range: lower...upper, count: group.count, hits: group.filter(\.occurred).count,
                       meanConfidence: sum / Double(group.count))
        }
    }
}
