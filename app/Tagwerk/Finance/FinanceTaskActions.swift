import SwiftUI

struct FinanceCancellationTaskAction: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsError = false
    let record: FinanceRecurringRecord
    let fields: FinanceCancellationTaskFields

    var body: some View {
        let tasks = environment.financeTasks
        if let offer = tasks.cancellationTaskOffer(for: record, fields: fields) {
            Section {
                switch offer {
                case .linked:
                    Label("Kündigungsaufgabe angelegt", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondaryText)
                case .saveFirst:
                    WrappingTextLabel(text: String(localized: "Sichere den Posten und öffne ihn erneut, um die Kündigungsaufgabe anzulegen."),
                                      identifier: "financeRecurring.cancelTaskSaveFirst")
                case .create:
                    Button {
                        Task { showsError = !(await tasks.createCancellationTask(for: record.id, fields: fields)) }
                    } label: { Label("Als Aufgabe anlegen", systemImage: "checklist") }
                        .disabled(tasks.creatingCancellationTasks.contains(record.id))
                        .accessibilityIdentifier("financeRecurring.cancelTask")
                    if showsError { Text("Die Aufgabe konnte nicht angelegt werden.").foregroundStyle(.redText) }
                }
            } footer: {
                WrappingTextLabel(text: String(localized: "Die Aufgabe enthält keinen Betrag. Ist die KI-Planung an, wird sie wie jede Aufgabe mitgeplant."), style: .footnote)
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
                    HStack {
                        Image(systemName: "calendar.badge.plus")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        WrappingActionButton(title: String(localized: "Monatlich an die Stände erinnern"),
                                             identifier: "financeTasks.createBalance", titleColor: .label) {
                            Task { showsError = !(await tasks.createBalanceTask()) }
                        }
                    }
                    .disabled(tasks.creatingBalanceTask)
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
            Toggle(isOn: $settings.financeCancelTaskOffered) {
                WrappingTextLabel(text: String(localized: "Kündigungsfristen als Aufgabe anbieten"))
            }
            .accessibilityLabel("Kündigungsfristen als Aufgabe anbieten")
            .accessibilityIdentifier("financeTasks.offerCancellation")
            Toggle(isOn: $settings.financeBalanceTaskOffered) {
                WrappingTextLabel(text: String(localized: "Kontostände eintragen als Aufgabe anbieten"))
            }
            .accessibilityLabel("Kontostände eintragen als Aufgabe anbieten")
            .accessibilityIdentifier("financeTasks.offerBalance")
            FinanceBalanceTaskAction()
        } header: {
            WrappingTextLabel(text: String(localized: "Aufgaben"), style: .headline).accessibilityAddTraits(.isHeader)
        } footer: {
            WrappingTextLabel(text: String(localized: "Die Aufgabe enthält keinen Betrag. Ist die KI-Planung an, wird sie wie jede Aufgabe mitgeplant."), style: .footnote)
        }
    }
}
