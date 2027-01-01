import SwiftData
import SwiftUI
import TagwerkFinance

struct FinanceGoalsPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @State private var pendingDeletion: FinanceStore.GoalDeletion?
    @State private var deletionFailed = false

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
                            Button {
                                guard let deletion = model.store.goalDeletion(goal.id) else {
                                    deletionFailed = true
                                    return
                                }
                                if deletion.paymentIDs.isEmpty {
                                    delete(deletion)
                                } else {
                                    pendingDeletion = deletion
                                }
                            } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                }
                Button { sheet = Sheet(recordID: nil) } label: { Label("Sparziel hinzufügen", systemImage: "plus.circle") }
                    .accessibilityIdentifier("financeGoals.add")
            }
        }
        .alert("Sparziel löschen?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { deletion in
            Button("Löschen", role: .destructive) { delete(deletion) }
            Button("Abbrechen", role: .cancel) {}
        } message: { deletion in
            if deletion.paymentIDs.count == 1 {
                Text("1 verknüpfte Zahlung bleibt erhalten. Die Zuordnung zu „\(deletion.draft.title)“ wird entfernt.")
            } else {
                Text("\(deletion.paymentIDs.count) verknüpfte Zahlungen bleiben erhalten. Die Zuordnung zu „\(deletion.draft.title)“ wird entfernt.")
            }
        }
        .alert(debugTypes(environment.finance.store.context), isPresented: $deletionFailed) {
            Button("OK", role: .cancel) {}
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

    private func delete(_ deletion: FinanceStore.GoalDeletion) {
        deletionFailed = !environment.finance.store.deleteGoal(deletion, undo: environment.undo)
    }

    private func row(_ goal: FinanceGoalRecord, model: FinanceModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let tracked = model.trackedGoal(goal)
            FinanceEntryHeading(title: goal.title, amount: FinanceText.amount(goal.targetCents))
            Text(verbatim: FinanceText.goalSource(model.goalSource(goal), calendar: model.calendar))
                .font(.subheadline).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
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
                Text("\(FinanceText.forecastAmount(tracked.remaining)) fehlen noch")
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

private func debugTypes(_ context: ModelContext) -> String {
    let names = (context.changedModelsArray + context.insertedModelsArray + context.deletedModelsArray).map { String(describing: type(of: $0)) }
    return "Pending models: " + Set(names).sorted().joined(separator: ", ")
}
