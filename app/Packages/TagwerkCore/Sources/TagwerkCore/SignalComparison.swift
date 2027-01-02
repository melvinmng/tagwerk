import Foundation

/// Exploratory association on complete pairs only. Neither statistic establishes causation.
/// Serial dependence, selective logging and searching across pairs can distort the results.
public struct SignalComparison: Sendable {
    public enum Unavailable: Error, Equatable {
        case insufficientPairs
        case constantPredictor
        case constantOutcome
        case insufficientGroupSize
    }

    /// Linearly interpolated sample quantiles at zero-based index (n - 1) * p.
    public struct Distribution: Sendable {
        public let q1: Double
        public let median: Double
        public let q3: Double
        public var iqr: Double { q3 - q1 }

        fileprivate init(sorted: [Double]) {
            func quantile(_ p: Double) -> Double {
                let position = Double(sorted.count - 1) * p
                let index = Int(position)
                let fraction = position - Double(index)
                return sorted[index] + fraction * (sorted[min(index + 1, sorted.count - 1)] - sorted[index])
            }
            q1 = quantile(0.25)
            median = quantile(0.5)
            q3 = quantile(0.75)
        }
    }

    public struct Contrast: Sendable {
        public let atOrBelow: Distribution
        public let above: Distribution
        /// Outcome in original units, above minus at-or-below the fixed predictor threshold.
        public var medianDifference: Double { above.median - atOrBelow.median }
        /// Conservative two-sided 95% interval for the difference of population medians.
        /// Requires a threshold chosen before inspection and independent, identically distributed
        /// observations within each group. No correction across comparisons or for time trends.
        public let interval95: ClosedRange<Double>
    }

    public struct Statistics: Sendable {
        public let predictor: Distribution
        public let outcome: Distribution
        public let spearman: Double
        public let contrast: Result<Contrast, Unavailable>
    }

    /// Reporting floor for descriptive ranks, not a significance or power criterion.
    public static let minimumPairs = 7
    /// With six observations even the full range misses a continuous median with probability
    /// 2/64 > 0.025. Seven is the first size supporting the simultaneous intervals below.
    public static let minimumGroupSize = 7

    public let predictor: DailySignal
    public let outcome: DailySignal
    public let threshold: Double
    public let period: SignalTable.Period
    public let n: Int
    public let aboveCount: Int
    public var atOrBelowCount: Int { n - aboveCount }
    public let missingDays: [PlanDay]
    /// Includes clipped boundary weeks even if every in-window day was observed.
    public let excludedPeriods: [PlanDay]
    public let statistics: Result<Statistics, Unavailable>
}

extension SignalTable {
    public enum ComparisonError: Error { case sameSignal, nonFiniteThreshold }

    public func compare(_ predictor: DailySignal, with outcome: DailySignal,
                        threshold: Double) throws -> SignalComparison {
        guard predictor != outcome else { throw ComparisonError.sameSignal }
        guard threshold.isFinite else { throw ComparisonError.nonFiniteThreshold }
        var x: [Double] = []
        var y: [Double] = []
        var excluded: [PlanDay] = []
        var low: [Double] = []
        var high: [Double] = []
        for row in rows {
            guard let a = row.values[predictor], let b = row.values[outcome] else {
                excluded.append(row.start)
                continue
            }
            x.append(a)
            y.append(b)
            if a > threshold { high.append(b) } else { low.append(b) }
        }
        let missing = Set(missingDays(for: predictor)).union(missingDays(for: outcome))
        return SignalComparison(predictor: predictor, outcome: outcome, threshold: threshold, period: period,
                                n: x.count, aboveCount: high.count, missingDays: missing.sorted(),
                                excludedPeriods: excluded, statistics: statistics(x, y, low: low, high: high))
    }

    private func statistics(_ x: [Double], _ y: [Double], low: [Double], high: [Double])
        -> Result<SignalComparison.Statistics, SignalComparison.Unavailable> {
        guard x.count >= SignalComparison.minimumPairs else { return .failure(.insufficientPairs) }
        let sortedX = x.sorted()
        let sortedY = y.sorted()
        guard sortedX.first != sortedX.last else { return .failure(.constantPredictor) }
        guard sortedY.first != sortedY.last else { return .failure(.constantOutcome) }
        return .success(.init(predictor: .init(sorted: sortedX), outcome: .init(sorted: sortedY),
                              spearman: spearman(x, y), contrast: contrast(low: low, high: high)))
    }

    private func spearman(_ x: [Double], _ y: [Double]) -> Double {
        func centeredRanks(_ values: [Double]) -> [Double] {
            let order = values.indices.sorted { values[$0] < values[$1] }
            var ranks = Array(repeating: 0.0, count: values.count)
            var start = 0
            while start < order.count {
                var end = start + 1
                while end < order.count && values[order[end]] == values[order[start]] { end += 1 }
                let rank = Double(start + end - values.count) / 2
                for index in order[start..<end] { ranks[index] = rank }
                start = end
            }
            return ranks
        }
        var cross = 0.0
        var xx = 0.0
        var yy = 0.0
        for (a, b) in zip(centeredRanks(x), centeredRanks(y)) {
            cross += a * b
            xx += a * a
            yy += b * b
        }
        return max(-1, min(1, cross / (xx * yy).squareRoot()))
    }

    private func contrast(low: [Double], high: [Double])
        -> Result<SignalComparison.Contrast, SignalComparison.Unavailable> {
        guard min(low.count, high.count) >= SignalComparison.minimumGroupSize else {
            return .failure(.insufficientGroupSize)
        }
        let lower = low.sorted()
        let upper = high.sorted()
        let a = medianBounds(lower)
        let b = medianBounds(upper)
        return .success(.init(atOrBelow: .init(sorted: lower), above: .init(sorted: upper),
                              interval95: (b.lowerBound - a.upperBound)...(b.upperBound - a.lowerBound)))
    }

    /// Trim k values at each end while P(Binomial(n, 1/2) < k + 1) <= 0.05 / 4.
    /// Each omitted tail costs at most 1.25%, so the four tails together cost at most 5%.
    /// Accumulate log masses to avoid starting the recurrence at an underflowed 2^-n.
    private func medianBounds(_ sorted: [Double]) -> ClosedRange<Double> {
        let n = sorted.count
        var logMass = -Double(n) * log(2.0)
        var tail = exp(logMass)
        var trim = 0
        while trim < n / 2 {
            logMass += log(Double(n - trim) / Double(trim + 1))
            tail += exp(logMass)
            if tail > 0.0125 { break }
            trim += 1
        }
        return sorted[trim]...sorted[n - trim - 1]
    }
}
