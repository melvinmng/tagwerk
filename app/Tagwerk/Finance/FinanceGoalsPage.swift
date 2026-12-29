import SwiftUI
import TagwerkFinance

struct FinanceGoalsPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?

    private struct Sheet: Identifiable {
        let recordID: UUID?
        let id = UUID()
    }

    var body: some View {
        let model = environment.finance
        List {
            Section {
                if model.store.goals().isEmpty {
                    Text("Noch keine Sparziele").foregroundStyle(.secondaryText)
                }
                ForEach(model.store.goals(), id: \.id) { goal in
                    Button { sheet = Sheet(recordID: goal.id) } label: { row(goal, model: model) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("financeGoals.goal.\(goal.title)")
                        .swipeActions {
                            Button(role: .destructive) { model.store.deleteGoal(goal.id, undo: environment.undo) } label: { Label("Löschen", systemImage: "trash") }
                        }
                }
                Button { sheet = Sheet(recordID: nil) } label: { Label("Sparziel hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeGoals.add")
            }
        }
        .navigationTitle("Sparziele")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddToolbarButton(title: "Sparziel hinzufügen", identifier: "financeGoals.add.toolbar") {
                    sheet = Sheet(recordID: nil)
                }
            }
        }
        .sheet(item: $sheet) { FinanceGoalSheet(recordID: $0.recordID) }
    }

    private func row(_ goal: FinanceGoalRecord, model: FinanceModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let tracked = model.trackedGoal(goal)
            FinanceEntryHeading(title: goal.title, amount: FinanceText.amount(goal.targetCents))
            if let date = FinanceDay(key: goal.targetDayKey) {
                Text("bis \(FinanceText.fullDate(date, calendar: model.calendar))")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            if let tracked {
                // ProgressView expects a floating-point fraction, never a floating-point amount.
                ProgressView(value: NSDecimalNumber(decimal: tracked.progress).doubleValue) {
                    Text(verbatim: tracked.progress.formatted(.percent.precision(.fractionLength(0))))
                }
                Text("\(FinanceText.forecastAmount(tracked.saved)) bisher gespart")
                    .font(.subheadline).foregroundStyle(.secondaryText)
                Text("\(FinanceText.forecastAmount(Self.remaining(for: goal, tracked: tracked))) fehlen noch")
                    .font(.subheadline).foregroundStyle(.secondaryText)
                if !tracked.status.isReached && tracked.status.remainingMonths > 0 {
                    Text("\(FinanceText.forecastAmount(tracked.status.requiredPerMonth)) je Monat nötig")
                        .font(.subheadline.monospacedDigit())
                    AdaptiveValueRow {
                        Text("Monatlich geplant")
                    } value: {
                        Text(verbatim: FinanceText.forecastAmount(tracked.assignedPerMonth)).monospacedDigit()
                    }
                    .font(.subheadline)
                }
                goalStatus(tracked.status).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }

    static func remaining(for goal: FinanceGoalRecord, tracked: FinanceTrackedGoal) -> Money {
        let target = Int64(goal.targetCents)
        return Money(cents: target > tracked.saved.cents ? target - tracked.saved.cents : 0)
    }

    @ViewBuilder private func goalStatus(_ status: SavingsGoalStatus) -> some View {
        if status.isReached {
            Label("Erreicht", systemImage: "checkmark.circle.fill").foregroundStyle(.greenText)
        } else if status.isDue {
            Label("Fällig", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orangeText)
        } else if let days = status.countdownDays {
            if days == 1 {
                Label("Noch 1 Tag", systemImage: "calendar")
            } else {
                Label("Noch \(days) Tage", systemImage: "calendar")
            }
        } else if status.isOnTrack {
            Label("Im Plan", systemImage: "checkmark.circle").foregroundStyle(.greenText)
        } else {
            Label("Lücke von \(FinanceText.forecastAmount(status.gapPerMonth)) je Monat", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText)
        }
    }
}
