import SwiftUI
import TagwerkCore

/// The history of one account: the balances, newest first. A swipe deletes a balance and offers "Rückgängig"; the bar menu changes,
/// archives or deletes the account. An archived or deleted account leaves the overview and its sums.
struct FinanceAccountPage: View {
    let accountID: UUID

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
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
        .navigationTitle(environment.financeStore.account(accountID)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ account: FinanceAccountRecord, model: FinanceModel) -> some View {
        let balances = environment.financeStore.balances(of: accountID)
        let latest = balances.first
        let latestDay = latest.flatMap { NoteDayKey.day($0.dayKey) }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(FinanceText.accountDetail(kind: account.kind, countsAsLiquid: account.countsAsLiquid, balanceDay: latestDay,
                                                   calendar: model.calendar))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                    if let latest {
                        Text(FinanceText.amount(latest.amountCents))
                            .font(.largeTitle.bold().monospacedDigit())
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(FinanceText.spokenAmount(latest.amountCents))
                    }
                    if !account.note.isEmpty {
                        Text(verbatim: account.note).font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                if balances.isEmpty {
                    Text("Noch kein Stand").foregroundStyle(.secondaryText)
                }
                ForEach(balances, id: \.id) { balance in
                    historyRow(balance, model: model)
                }
            } header: {
                Text("Verlauf").foregroundStyle(.secondaryText)
            } footer: {
                if !balances.isEmpty {
                    Text("Wische über einen Stand, um ihn zu löschen.").foregroundStyle(.secondaryText)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showsEditSheet = true } label: { Label("Ändern", systemImage: "pencil") }
                        .accessibilityIdentifier(AccessibilityID.Finance.historyEdit)
                    Button {
                        model.store.archive(accountID)
                        dismiss()
                    } label: { Label("Archivieren", systemImage: "archivebox") }
                        .accessibilityIdentifier(AccessibilityID.Finance.historyArchive)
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

    private func historyRow(_ balance: FinanceBalanceRecord, model: FinanceModel) -> some View {
        let day = NoteDayKey.day(balance.dayKey)
        let date = day.map { Self.dayText($0, calendar: model.calendar, locale: .current) } ?? balance.dayKey
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(verbatim: date)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Text(FinanceText.amount(balance.amountCents)).font(.body.monospacedDigit())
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
