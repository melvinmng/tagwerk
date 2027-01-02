/*
FSRS-6 algorithm: https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm#fsrs-6
Default parameters and review equations from py-fsrs v6.3.2:
https://github.com/open-spaced-repetition/py-fsrs/blob/v6.3.2/fsrs/scheduler.py

MIT License

Copyright (c) 2022 Open Spaced Repetition

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

import Foundation

/// The FSRS-6 memory model with fixed default weights and deterministic whole-day intervals.
public enum FSRS6 {
    public enum Grade: Int, Codable, CaseIterable, Sendable {
        case again = 1
        case hard = 2
        case good = 3
        case easy = 4
    }

    public struct State: Codable, Equatable, Sendable {
        /// Days until predicted retrievability drops to 90 percent.
        public let stability: Double
        public let difficulty: Double
        public let intervalDays: Int

        /// Creates a state to persist or pass to review, which validates its values.
        public init(stability: Double, difficulty: Double, intervalDays: Int) {
            self.stability = stability
            self.difficulty = difficulty
            self.intervalDays = intervalDays
        }
    }

    public enum ReviewError: Error, Equatable, Sendable {
        case invalidElapsedDays
        case invalidRetention
        case invalidState
    }

    private static let weights: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194,
        0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629,
        1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
    ]
    private static let minimumStability = 0.001
    private static let difficultyRange = 1.0...10.0
    private static let intervalRange = 1...36_500
    private static let decay = -weights[20]
    private static let curveFactor = expm1(log(0.9) / decay)

    /// Uses nil for an initial review and zero elapsed days for a same-day repeat.
    /// Retention must be strictly between zero and one and only affects the next interval.
    /// Intervals use nearest-even rounding, bounded to 1...36,500 days, with no fuzz or sub-day steps.
    public static func review(
        _ grade: Grade, elapsedDays: Int, previous: State?, retention: Double = 0.9
    ) throws -> State {
        guard elapsedDays >= 0 else { throw ReviewError.invalidElapsedDays }
        guard retention > 0, retention < 1 else { throw ReviewError.invalidRetention }

        let stability: Double
        let difficulty: Double
        if let previous {
            guard previous.stability.isFinite, previous.stability >= minimumStability,
                  difficultyRange.contains(previous.difficulty), intervalRange.contains(previous.intervalDays) else {
                throw ReviewError.invalidState
            }
            stability = max(minimumStability, nextStability(for: grade, elapsedDays: elapsedDays, previous: previous))

            let delta = -weights[6] * Double(grade.rawValue - Grade.good.rawValue)
            let damped = previous.difficulty + (10 - previous.difficulty) * delta / 9
            difficulty = weights[7] * initialDifficulty(for: .easy) + (1 - weights[7]) * damped
        } else {
            stability = weights[grade.rawValue - 1]
            difficulty = initialDifficulty(for: grade)
        }

        // At the reference retention the interval is exactly the stability.
        let retentionFactor = retention == 0.9 ? 1 : expm1(log(retention) / decay) / curveFactor
        let roundedInterval = (stability * retentionFactor).rounded(.toNearestOrEven)
        let boundedInterval = min(Double(intervalRange.upperBound), max(Double(intervalRange.lowerBound), roundedInterval))

        return State(
            stability: stability,
            difficulty: min(difficultyRange.upperBound, max(difficultyRange.lowerBound, difficulty)),
            intervalDays: Int(boundedInterval)
        )
    }

    private static func initialDifficulty(for grade: Grade) -> Double {
        weights[4] - expm1(weights[5] * Double(grade.rawValue - 1))
    }

    private static func nextStability(for grade: Grade, elapsedDays: Int, previous: State) -> Double {
        let stability = previous.stability
        if elapsedDays == 0 {
            let gradeOffset = Double(grade.rawValue - Grade.good.rawValue)
            let multiplier = exp(weights[17] * (gradeOffset + weights[18])) * pow(stability, -weights[19])
            return stability * (grade == .again ? multiplier : max(1, multiplier))
        }

        let retrievability = pow(1 + curveFactor * Double(elapsedDays) / stability, decay)
        let recallLoss = 1 - retrievability
        if grade == .again {
            let lapseStability = weights[11] * pow(previous.difficulty, -weights[12])
                * expm1(weights[13] * log1p(stability)) * exp(recallLoss * weights[14])
            let lapseCap = stability / exp(weights[17] * weights[18])
            return min(lapseStability, lapseCap)
        }

        let hardPenalty = grade == .hard ? weights[15] : 1
        let easyBonus = grade == .easy ? weights[16] : 1
        let growth = exp(weights[8]) * (11 - previous.difficulty) * pow(stability, -weights[9])
            * expm1(recallLoss * weights[10]) * hardPenalty * easyBonus
        return stability * (1 + growth)
    }
}
