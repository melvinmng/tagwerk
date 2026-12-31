import SwiftUI
import TagwerkCore

/// "Verlauf und Ziele" (decision OR1a): the intake charts per period, the means of protein, fibre and water against the goals, and
/// the link to the weight history. The goal planning entries follow the summaries.
struct TrendView<Planning: View>: View {
    @State var model: TrendModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var planning: () -> Planning

    var body: some View {
        let days = TrendDayCounts(buckets: model.buckets)
        let means = model.means
        List {
            Section {
                AdaptiveSegments(title: "Zeitraum",
                                 selection: Binding(get: { model.period }, set: { period in Task { await model.select(period) } }),
                                 options: TrendPeriod.allCases) {
                    switch $0 {
                    case .week: Text("Woche")
                    case .month: Text("Monat")
                    case .year: Text("Jahr")
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Trend.period)
                .listRowSeparator(.hidden, edges: .bottom)
                intakeHead(days: days.energy)
                IntakeChart(buckets: model.buckets, period: model.period, calendar: model.calendar, summary: model.intakeSummary)
            } footer: {
                WrappingTextLabel.footnote("Mittel über die Tage mit Einträgen. Tage ohne Einträge sind Lücken, nicht null. Das Budget ist das Tagesbudget des jeweiligen Tages.")
            }
            Section {
                NavigationLink {
                    WeightDetailView(model: model)
                } label: {
                    weightRow
                }
                .accessibilityIdentifier(AccessibilityID.Trend.weightRow)
            }
            Section {
                meanRow("Eiweiß", days: days.protein, value: means.protein.map { IntakeFormat.grams($0, estimated: true) },
                        goal: model.plan.proteinGrams.map { IntakeFormat.grams(Double($0), estimated: false) })
                meanRow("Ballaststoffe", days: days.fiber, value: means.fiber.map { IntakeFormat.grams($0, estimated: true) },
                        goal: model.plan.fiberGrams.map { IntakeFormat.grams(Double($0), estimated: false) })
                meanRow("Wasser", days: days.water, value: means.water.map { IntakeFormat.liters(Int($0.rounded())) },
                        goal: IntakeFormat.liters(model.plan.waterMilliliters))
            } header: {
                Text("Tagesmittel").foregroundStyle(.secondaryText)
            }
            planning()
        }
        .opaqueNavigationBar()
        .navigationTitle("Verlauf und Ziele")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.reload() }
        .refreshable { await model.reload() }
    }

    private func intakeHead(days: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let mean = model.intakeMean {
                Text(IntakeFormat.kcal(mean.eaten, estimated: true)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("Tagesmittel · Budget \(IntakeFormat.grouped(Int(mean.budget.rounded())))")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            } else {
                Text("Keine Kalorieneinträge in diesem Zeitraum.").foregroundStyle(.secondaryText)
            }
            dayCount(days)
        }
        .accessibilityElement(children: .combine)
    }

    private func meanRow(_ title: LocalizedStringResource, days: Int, value: String?, goal: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            AdaptiveValueRow {
                WrappingTextLabel(text: String(localized: title))
            } value: {
                Text(Self.meanText(value: value, goal: goal))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            dayCount(days)
        }
        .accessibilityElement(children: .combine)
    }

    private func dayCount(_ days: Int) -> some View {
        (days == 1 ? Text("1 Tag mit Eintrag") : Text("\(days) Tage mit Eintrag"))
            .font(.footnote)
            .foregroundStyle(.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "118 g / 140 g"; without a goal only the value; a dash without a value (a day mean is never 0 when nothing is known).
    static func meanText(value: String?, goal: String?) -> String {
        guard let value else { return "–" }
        guard let goal else { return value }
        return "\(value) / \(goal)"
    }

    private var weightRow: some View {
        AdaptiveValueRow {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "scalemass")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    WrappingTextLabel(text: String(localized: "Gewicht"), style: .headline)
                    if model.summary.mean != nil {
                        WrappingTextLabel.footnote("7-Tage-Mittel · heute")
                    } else if let latest = model.summary.latest {
                        WrappingTextLabel(text: DateText.numericDate(latest.day, calendar: model.calendar), style: .footnote,
                                          color: UIColor(Color.secondaryText))
                    } else {
                        WrappingTextLabel.footnote("Noch keine Messung.")
                    }
                }
            }
        } value: {
            VStack(alignment: typeSize >= .xxLarge ? .leading : .trailing, spacing: 2) {
                if let kg = model.summary.mean ?? model.summary.latest?.kilograms {
                    Text(WeightFormat.kilograms(kg)).font(.headline).monospacedDigit()
                }
                if let trend = model.summary.trendPerWeek {
                    Text(WeightFormat.changePerWeek(trend)).font(.caption).foregroundStyle(.secondaryText).monospacedDigit()
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

extension TrendView where Planning == EmptyView {
    init(model: TrendModel) { self.init(model: model, planning: { EmptyView() }) }
}
