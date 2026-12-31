import TagwerkCore

/// Each daily mean has its own denominator, including when a bucket spans a month.
struct TrendDayCounts {
    let energy: Int
    let protein: Int
    let fiber: Int
    let water: Int

    init(buckets: [TrendBucket]) {
        energy = buckets.reduce(0) { $0 + $1.daysWithEntries }
        protein = buckets.reduce(0) { $0 + $1.proteinDays }
        fiber = buckets.reduce(0) { $0 + $1.fiberDays }
        water = buckets.reduce(0) { $0 + $1.waterDays }
    }
}
