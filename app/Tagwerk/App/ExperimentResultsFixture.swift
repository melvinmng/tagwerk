#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import TagwerkCore

/// Two variants of the same offline report. The regular comparison and filter render both fixtures.
struct ExperimentResultsFixture: View {
    @State private var omitMarked = false
    private let experiment: PersonalExperiment

    init(markEveryPair: Bool) {
        let calendar = Calendar.tagwerk
        let start = PlanDay(year: 2027, month: 1, day: 11)
        let plan = ExperimentKind.buffer.draft(start: start, calendar: calendar)
        // Every pair starts with B. The result must still read A first, including the two flagged B days.
        let ratings: [Int?] = [3, 1, 4, 5, 4, 3, 3, 3, nil, 2, 4, 4]
        guard let schedule = ExperimentDay.schedule(start: start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                    calendar: calendar, aFirst: { false }),
              schedule.count == ratings.count else { preconditionFailure("Invalid experiment fixture schedule") }
        var days = Array(schedule)
        for i in days.indices {
            guard let rating = ratings[i] else { continue }
            let evening = days[i].day.date(wallMinutes: 1200, calendar: calendar)
            days[i].record(.rating(rating), at: evening)
            if i == 1 { days[i].record(.context(.exam), at: evening) }
            if i == 9 { days[i].record(.context(.littleSleep), at: evening) }
            if markEveryPair && days[i].arm == .a { days[i].record(.context(.timePressure), at: evening) }
        }
        let details = PersonalExperiment.Details(plan: plan, createdAt: start.startDate(in: calendar))
        experiment = PersonalExperiment(id: UUID(), details: details, days: days)
    }

    var body: some View {
        NavigationStack {
            List {
                let results = ExperimentComparison(days: experiment.days, omittingMarked: omitMarked)
                ExperimentResults(experiment: experiment, results: results, omitMarked: $omitMarked)
            }
            .navigationTitle("Experiment")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
