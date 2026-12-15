import SwiftUI

struct FinanceCancellationTaskAction: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsError = false
    let record: FinanceRecurringRecord

    var body: some View {
        let tasks = environment.financeTasks
        if tasks.offersCancellationTask(for: record) {
            Section {
                if record.cancelTaskKey != nil {
                    Label("Kündigungsaufgabe angelegt", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondaryText)
                } else {
                    Button {
                        Task { showsError = !(await tasks.createCancellationTask(for: record.id)) }
                    } label: { Label("Als Aufgabe anlegen", systemImage: "checklist") }
                        .disabled(tasks.creatingCancellationTasks.contains(record.id))
                        .accessibilityIdentifier("financeRecurring.cancelTask")
                }
                if showsError { Text("Die Aufgabe konnte nicht angelegt werden.").foregroundStyle(.redText) }
            } footer: {
                Text("Die Aufgabe enthält keinen Betrag. Ist die KI-Planung an, wird sie wie jede Aufgabe mitgeplant.")
            }
            .task(id: record.cancelTaskKey) { await tasks.refreshCancellationTask(for: record.id) }
        }
    }
}

struct FinanceBalanceTaskAction: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsError = false

    var body: some View {
        let tasks = environment.financeTasks
        if tasks.offersBalanceTask {
            Group {
                if tasks.hasBalanceTask {
                    Label("Monatliche Aufgabe angelegt", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("financeTasks.balanceCreated")
                } else {
                    Button {
                        Task { showsError = !(await tasks.createBalanceTask()) }
                    } label: { Label("Monatlich an die Stände erinnern", systemImage: "calendar.badge.plus") }
                        .disabled(tasks.creatingBalanceTask)
                        .accessibilityIdentifier("financeTasks.createBalance")
                }
                if showsError { Text("Die Aufgabe konnte nicht angelegt werden.").foregroundStyle(.redText) }
            }
            .task(id: environment.settings.financeBalanceTaskKey) { await tasks.refreshBalanceTask() }
        }
    }
}

struct FinanceTasksSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var settings = environment.settings
        Section {
            Toggle("Kündigungsfristen als Aufgabe anbieten", isOn: $settings.financeCancelTaskOffered)
                .accessibilityIdentifier("financeTasks.offerCancellation")
            Toggle("Kontostände eintragen als Aufgabe anbieten", isOn: $settings.financeBalanceTaskOffered)
                .accessibilityIdentifier("financeTasks.offerBalance")
            FinanceBalanceTaskAction()
        } header: {
            Text("Aufgaben")
        } footer: {
            Text("Die Aufgabe enthält keinen Betrag. Ist die KI-Planung an, wird sie wie jede Aufgabe mitgeplant.")
        }
    }
}
