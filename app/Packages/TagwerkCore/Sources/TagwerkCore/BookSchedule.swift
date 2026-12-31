import Foundation

/// One-based, inclusive PDF pages. A session never crosses a chapter boundary.
public struct BookSchedule: Sendable {
    public let chapters: [ClosedRange<Int>]
    public init?(starts: [Int], last: Int) {
        guard let first = starts.first, first > 0, let end = starts.last, end <= last, last < Int.max,
              zip(starts, starts.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        chapters = zip(starts, Array(starts.dropFirst()) + [last + 1]).map { $0...($1 - 1) }
    }

    public func remaining(after page: Int) -> [ClosedRange<Int>] {
        chapters.compactMap { range in
            guard range.upperBound > page else { return nil }
            return max(range.lowerBound, page + 1)...range.upperBound
        }
    }

    public func budget(after page: Int, days: Int) -> Int? {
        let spans = remaining(after: page)
        guard days >= spans.count, var high = spans.map(\.count).max() else { return nil }
        var low = 1
        while low < high {
            let middle = low + (high - low) / 2
            let count = spans.reduce(0) { $0 + 1 + ($1.count - 1) / middle }
            if count > days { low = middle + 1 } else { high = middle }
        }
        return low
    }

    public func sessions(after page: Int, budget: Int) -> [ClosedRange<Int>] {
        guard budget > 0 else { return [] }
        var result: [ClosedRange<Int>] = []
        for span in remaining(after: page) {
            let count = 1 + (span.count - 1) / budget
            var start = span.lowerBound
            for index in 0..<count {
                let size = span.count / count + (index < span.count % count ? 1 : 0)
                result.append(start...(start + size - 1))
                start += size
            }
        }
        return result
    }
}
