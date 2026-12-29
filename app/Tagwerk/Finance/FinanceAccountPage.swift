import SwiftUI
import TagwerkCore

/// The history of one account: the balances, newest first. A swipe deletes a balance and offers "Rückgängig"; the bar menu changes,
/// archives, reactivates or deletes the account.
struct FinanceAccountPage: View {
    let accountID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsAccountHeading = false
    @State private var showsEditSheet = false
    @State private var asksToDelete = false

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
        let balances = environment.financeStore.balances(of: accountID)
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
                if balances.isEmpty {
                    Text("Noch kein Stand").foregroundStyle(.secondaryText)
                }
                ForEach(balances, id: \.id) { balance in
                    historyRow(balance, model: model, isLatest: balance.id == balances.first?.id)
                }
            } header: {
                Text("Verlauf").foregroundStyle(.secondaryText)
            } footer: {
                if !balances.isEmpty {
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
        .confirmationDialog("Konto löschen?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Konto löschen", role: .destructive) {
                model.store.deleteAccount(accountID, undo: environment.undo)
                dismiss()
            }
            .accessibilityIdentifier(AccessibilityID.Finance.historyDeleteConfirm)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das Konto und alle seine Stände werden gelöscht.")
        }
    }

    private func historyRow(_ balance: FinanceBalanceRecord, model: FinanceModel, isLatest: Bool) -> some View {
        let day = NoteDayKey.day(balance.dayKey)
        let date = day.map { Self.dayText($0, calendar: model.calendar, locale: .current) } ?? balance.dayKey
        return Group {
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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date), \(FinanceText.spokenAmount(balance.amountCents))")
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
        let model = environment.finance
        guard let deleted = model.deleteBalance(balance) else { return }
        var notice = UndoCenter.Notice(title: date, action: { model.restore(deleted) })
        notice.caption = "Gelöscht"
        notice.symbol = "trash.circle.fill"
        notice.actionHint = "Trägt den Stand wieder ein"
        environment.undo.show(notice)
    }
}
