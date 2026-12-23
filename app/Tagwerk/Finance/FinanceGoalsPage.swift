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
            Text(verbatim: goal.title).font(.headline)
            if let tracked { goalStatus(tracked.status) }
            if let date = FinanceDay(key: goal.targetDayKey) {
                Text("\(FinanceText.amount(goal.targetCents)) bis \(FinanceText.fullDate(date, calendar: model.calendar))")
                    .foregroundStyle(.secondaryText)
            }
            if let tracked {
                // ProgressView expects a floating-point fraction, never a floating-point amount.
                ProgressView(value: NSDecimalNumber(decimal: tracked.progress).doubleValue) {
                    Text(verbatim: tracked.progress.formatted(.percent.precision(.fractionLength(0))))
                }
                Text("\(FinanceText.forecastAmount(tracked.saved)) bisher gespart")
                if !tracked.status.isReached && !tracked.status.isDue {
                    Text("\(FinanceText.forecastAmount(tracked.status.requiredPerMonth)) je Monat nötig")
                    LabeledContent("Monatlich geplant", value: FinanceText.forecastAmount(tracked.assignedPerMonth))
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func goalStatus(_ status: SavingsGoalStatus) -> some View {
        if status.isReached {
            Label("Erreicht", systemImage: "checkmark.circle.fill").foregroundStyle(.greenText)
        } else if status.isDue {
            Label("Fällig", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orangeText)
        } else if status.isOnTrack {
            Label("Im Plan", systemImage: "checkmark.circle").foregroundStyle(.greenText)
        } else {
            Label("Lücke von \(FinanceText.forecastAmount(status.gapPerMonth)) je Monat", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText)
        }
    }
}
