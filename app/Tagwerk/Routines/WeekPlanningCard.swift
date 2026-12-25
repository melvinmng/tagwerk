import SwiftUI
import TagwerkCore

/// "Wochenplanung" in "Planen" on the planning day (RO15b): an entry next to the card "Tagesstart", in the same pattern. The two
/// other entries (the weekly review and the wrap-up of a Sunday) stay.
struct WeekPlanningCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: RoutinesModel

    var body: some View {
        if model.showsWeekPlanningCard {
            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wochenplanung").font(.subheadline.weight(.semibold))
                        Text(Self.subtitle(today: model.today, calendar: model.calendar))
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "calendar.badge.checkmark").foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Button("Starten") { model.openWeek() }
                        .buttonStyle(.borderedProminent)
                        .fixedSize(horizontal: true, vertical: false)
                    Button { model.hideWeekPlanningCardToday() } label: { Image(systemName: "xmark").minimumTapTarget() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondaryText)
                        .accessibilityLabel("Heute ausblenden")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    /// "Rückblick auf KW 47, dann KW 48 planen · etwa 10 min".
    static func subtitle(today: PlanDay, calendar: Calendar) -> String {
        let reviewed = weekNumber(WeekPlanningRules.reviewedWeekStart(today: today, calendar: calendar), calendar: calendar)
        let planned = weekNumber(WeekPlanningRules.plannedWeekStart(today: today, calendar: calendar), calendar: calendar)
        return String(localized: "Rückblick auf KW \(reviewed), dann KW \(planned) planen · etwa 10 min")
    }

    private static func weekNumber(_ monday: PlanDay, calendar: Calendar) -> Int {
        calendar.component(.weekOfYear, from: monday.startDate(in: calendar))
    }
}
