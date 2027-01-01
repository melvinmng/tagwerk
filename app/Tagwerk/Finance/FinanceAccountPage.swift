import SwiftUI
import TagwerkCore

/// The history of one account: the balances, newest first. Tap a balance to correct its amount or swipe to delete it with undo.
/// The account menu also supports archiving, reactivation and deletion.
struct FinanceAccountPage: View {
    let accountID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsAccountHeading = false
    @State private var showsEditSheet = false
    @State private var asksToDelete = false
    @State private var balanceToCorrect: BalanceCorrection?

    var body: some View {
        let model = environment.finance
        Group {
            if let account = environment.financeStore.account(accountID) {
                content(account, model: model)
            } else {
                ContentUnavailableView("Das Konto gibt es nicht mehr.", systemImage: "banknote")
            }
        }
        .modifier(DetailNavigationTitle(name: environment.financeStore.account(accountID)?.name ?? "",
                                        fallback: "Konto", showsHeading: $showsAccountHeading))
    }

    private func content(_ account: FinanceAccountRecord, model: FinanceModel) -> some View {
        let history = model.balanceHistory(of: accountID)
        let status = FinanceText.accountStatus(kind: account.kind, countsAsLiquid: account.countsAsLiquid)
        return List {
            if showsAccountHeading || account.isArchived || !account.note.isEmpty || status != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if showsAccountHeading {
                        WrappingTextLabel(text: account.name, style: .title3, identifier: "financeHistory.name", bold: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if account.isArchived {
                        Label("Archiviert", systemImage: "archivebox")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier(AccessibilityID.Finance.historyArchivedBadge)
                    }
                    if let status {
                        Text(status).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                    if !account.note.isEmpty {
                        Text(verbatim: account.note).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section {
                if history.isEmpty {
                    Text("Noch kein Stand").foregroundStyle(.secondaryText)
                }
                ForEach(history, id: \.balance.id) { line in
                    historyRow(line, model: model, isLatest: line.balance.id == history.first?.balance.id)
                        .groupedListRow()
                }
            } header: {
                Text("Verlauf").foregroundStyle(.secondaryText)
            } footer: {
                if !history.isEmpty {
                    WrappingTextLabel.footnote("Wische über einen Stand, um ihn zu löschen.")
                }
            }
        }
        .opaqueNavigationBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showsEditSheet = true } label: { Label("Ändern", systemImage: "pencil") }
                        .accessibilityIdentifier(AccessibilityID.Finance.historyEdit)
                    if account.isArchived {
                        Button { model.store.archive(accountID, false) } label: {
                            Label("Reaktivieren", systemImage: "arrow.uturn.backward")
                        }
                        .accessibilityIdentifier(AccessibilityID.Finance.historyUnarchive)
                    } else {
                        Button {
                            model.store.archive(accountID)
                            dismiss()
                        } label: { Label("Archivieren", systemImage: "archivebox") }
                            .accessibilityIdentifier(AccessibilityID.Finance.historyArchive)
                    }
                    Button(role: .destructive) { asksToDelete = true } label: { Label("Konto löschen", systemImage: "trash") }
                        .accessibilityIdentifier(AccessibilityID.Finance.historyDelete)
                } label: {
                    Label("Mehr", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showsEditSheet) { FinanceAccountSheet(accountID: accountID) }
        .sheet(item: $balanceToCorrect) { balance in
            FinanceBalanceCorrectionSheet(accountID: accountID, accountName: account.name, balance: balance)
        }
        .confirmationDialog("Konto löschen?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Konto löschen", role: .destructive) {
                model.store.deleteAccount(accountID, undo: environment.undo)
                dismiss()
            }
            .accessibilityIdentifier(AccessibilityID.Finance.historyDeleteConfirm)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(FinanceText.accountDeletionMessage(linkedGoalCount: model.store.goals(linkedTo: accountID).count))
        }
    }

    private func historyRow(_ line: FinanceModel.HistoryLine, model: FinanceModel, isLatest: Bool) -> some View {
        let balance = line.balance
        let change = FinanceText.balanceChange(line.changeCents)
        let day = NoteDayKey.day(balance.dayKey)
        let date = day.map { Self.dayText($0, calendar: model.calendar, locale: .current) } ?? balance.dayKey
        return Button {
            balanceToCorrect = BalanceCorrection(id: balance.id, dayKey: balance.dayKey, date: date, cents: balance.amountCents)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    if isLatest {
                        VStack(alignment: .leading, spacing: 5) {
                            WrappingTextLabel(text: date, style: .subheadline, color: UIColor(Color.secondaryText))
                            FinanceHeadlineAmount(cents: balance.amountCents)
                        }
                        .padding(.vertical, 4)
                    } else {
                        AdaptiveValueRow {
                            Text(verbatim: date)
                        } value: {
                            Text(FinanceText.amount(balance.amountCents)).font(.body.monospacedDigit())
                        }
                    }
                    WrappingTextLabel(text: change.visible, style: .footnote, color: UIColor(Color.secondaryText))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "pencil")
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date), \(FinanceText.spokenAmount(balance.amountCents))")
        .accessibilityValue(Text(verbatim: change.spoken))
        .accessibilityHint("Betrag korrigieren")
        .accessibilityIdentifier(AccessibilityID.Finance.historyRow(balance.dayKey))
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { delete(balance, date: date) } label: { Label("Löschen", systemImage: "trash") }
        }
        .accessibilityAction(named: Text("Löschen")) { delete(balance, date: date) }
    }

    /// "10. Dezember 2026".
    static func dayText(_ day: PlanDay, calendar: Calendar, locale: Locale) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide).year())
    }

    private func delete(_ balance: FinanceBalanceRecord, date: String) {
        environment.finance.deleteBalance(balance.id, date: date, undo: environment.undo)
    }
}

private struct BalanceCorrection: Identifiable {
    let id: UUID
    let dayKey: String
    let date: String
    let cents: Int
}

private struct FinanceBalanceCorrectionSheet: View {
    let accountID: UUID
    let accountName: String
    let balance: BalanceCorrection

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var saveFailed = false
    @State private var persistedConflict: Int?
    @State private var removed = false

    init(accountID: UUID, accountName: String, balance: BalanceCorrection) {
        self.accountID = accountID
        self.accountName = accountName
        self.balance = balance
        _amount = State(initialValue: FinanceText.fieldText(balance.cents))
    }

    var body: some View {
        let current = removed ? nil : persistedConflict ?? environment.financeStore.balance(balance.id, accountID: accountID, dayKey: balance.dayKey)?.amountCents
        NavigationStack {
            Form {
                LabeledContent("Konto") { Text(verbatim: accountName) }
                LabeledContent("Datum") { Text(verbatim: balance.date) }
                MoneyField(title: Text("Betrag"), text: $amount, allowsNegative: true,
                           identifier: AccessibilityID.Finance.balanceCorrectionAmount)
                if let current {
                    if current != balance.cents {
                        LabeledContent("Gespeicherter Betrag") {
                            Text(verbatim: FinanceText.amount(current)).monospacedDigit()
                        }
                        Text("Der Kontostand wurde inzwischen geändert. Öffne den Stand erneut, um ihn zu korrigieren.")
                    } else if saveFailed {
                        Text("Speichern fehlgeschlagen. Bitte erneut versuchen.")
                    }
                } else {
                    Text("Diesen Stand gibt es nicht mehr.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(FinanceSheetActions(title: Text("Betrag korrigieren"),
                                          cancelID: AccessibilityID.Finance.balanceCorrectionCancel,
                                          saveID: AccessibilityID.Finance.balanceCorrectionSave,
                                          canSave: current == balance.cents
                                              && MoneyField.cents(from: amount, allowsNegative: true) != nil,
                                          save: save))
        }
        .modifier(UITestAppearance())
    }

    private func save() {
        guard environment.finance.correctBalance(id: balance.id, accountID: accountID, dayKey: balance.dayKey,
                                                 expectedCents: balance.cents, text: amount) else {
            do {
                let latest = try environment.financeStore.storedBalanceAmount(
                    id: balance.id, accountID: accountID, dayKey: balance.dayKey)
                removed = latest == nil
                persistedConflict = latest == balance.cents ? nil : latest
            } catch {
                // A failed read is not evidence that the balance was deleted.
                removed = false
            }
            saveFailed = true
            return
        }
        dismiss()
    }
}
