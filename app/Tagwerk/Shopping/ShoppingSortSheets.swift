import SwiftUI
import TagwerkCore

/// The one-time consent before the first "Mit ChatGPT sortieren" or "Artikel übersetzen" (phase 5 design §5.5, mockup SPC4b).
/// One consent covers both; the text names the one that was tapped and says what the other one sends in addition.
struct ShoppingSortConsentSheet: View {
    enum Purpose { case sort, translate }

    var purpose: Purpose = .sort
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch purpose {
                    case .sort:
                        WrappingTextLabel(text: String(localized: "Zum Sortieren sendet Tagwerk die Namen deiner offenen Artikel und die Namen deiner Kategorien an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist."))
                        DisclosurePoint("paperplane", "**Gesendet wird:** Artikelnamen und Kategorienamen. In einer geteilten Liste auch Artikel, die andere eingetragen haben.")
                        DisclosurePoint("eye.slash", "**Nicht gesendet werden:** Mengen, erledigte Artikel, Aufgaben, Termine, Notizen, Daten aus Health.")
                        DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Ohne „Sortieren“ verlässt nichts das iPhone.")
                    case .translate:
                        WrappingTextLabel(text: String(localized: "Zum Übersetzen sendet Tagwerk die Namen deiner offenen Artikel und die Zielsprache an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist."))
                        DisclosurePoint("paperplane", "**Gesendet wird:** Artikelnamen. In einer geteilten Liste auch Artikel, die andere eingetragen haben.")
                        DisclosurePoint("eye.slash", "**Nicht gesendet werden:** Mengen, erledigte Artikel, Aufgaben, Termine, Notizen, Daten aus Health.")
                        DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Ohne „Übersetzen“ verlässt nichts das iPhone.")
                    }
                    ConsentFollowUpPoint()
                    WrappingTextLabel.footnote(purpose == .sort
                         ? "Die Einwilligung gilt auch für „Artikel übersetzen“; dabei gehen die Namen deiner Artikel und die Zielsprache an ChatGPT, ohne Kategorien."
                         : "Die Einwilligung gilt auch für „Mit ChatGPT sortieren“; dabei gehen zusätzlich die Namen deiner Kategorien mit.")
                    WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „Einkaufsliste“ widerrufen.")
                    VStack(spacing: 10) {
                        Button(action: onAgree) {
                            Text(purpose == .sort ? "Einverstanden und sortieren" : "Einverstanden und übersetzen")
                                .fontWeight(.semibold)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                        }
                        .primaryFormAction()
                        .controlSize(.large)
                        Button("Nicht jetzt", action: onDecline).frame(minHeight: 44)
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding()
            }
            .navigationTitle(purpose == .sort ? "Mit ChatGPT sortieren" : "Mit ChatGPT übersetzen")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled()
    }
}

/// "Vorschlag von ChatGPT": the proposed changes, each with a checkmark, to apply or discard. A row can be moved to another
/// category by hand and talked about with ChatGPT (plan ki-vorschlaege-anpassen, task D4); nothing is stored before
/// "Vorschlag übernehmen".
struct ShoppingSortResultSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let draft: ShoppingSortDraft
    let onApply: (ShoppingSorter.Proposal) -> Void
    let onDiscard: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if draft.changes.isEmpty {
                    Text("ChatGPT schlägt keine andere Einteilung vor.").foregroundStyle(.secondaryText)
                }
                if !draft.newCategories.isEmpty {
                    Section {
                        ForEach(draft.newCategories, id: \.self) { name in
                            checkRow(isOn: !draft.deselectedCategories.contains(name)) {
                                WrappingTextLabel(text: String(localized: "Neue Kategorie „\(name)“ anlegen"))
                            } toggle: {
                                draft.toggleCategory(name)
                            }
                        }
                    } header: {
                        Text("Neue Kategorien").foregroundStyle(.secondaryText)
                    }
                }
                if !draft.changes.isEmpty {
                    Section {
                        ForEach(draft.changes) { change in
                            let categoryOff = draft.deselectedCategories.contains(change.toCategory)
                            VStack(alignment: .leading, spacing: 4) {
                                checkRow(isOn: !categoryOff && !draft.deselectedItems.contains(change.id)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        WrappingTextLabel(text: change.itemName, bold: true)
                                        WrappingTextLabel(text: "\(change.fromCategory) → \(change.toCategory)", style: .subheadline,
                                                          color: UIColor(Color.secondaryText))
                                        PreviewRowMark(mark: draft.followUp.mark(of: change.id))
                                    }
                                } toggle: {
                                    draft.toggleItem(change.id)
                                }
                                .disabled(categoryOff)
                                if categoryOff {
                                    Text("„\(change.toCategory)“ ist abgewählt. Der Artikel bleibt unverändert.")
                                        .font(.footnote).foregroundStyle(.secondaryText)
                                }
                                // Below the name, so the name keeps the width of the row at large text sizes.
                                HStack(spacing: 8) {
                                    Spacer(minLength: 0)
                                    categoryMenu(change)
                                    if draft.hasFollowUp {
                                        Button("Mit ChatGPT zu diesem Artikel schreiben", systemImage: "sparkles") { draft.followUp.focus = change.id }
                                            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.assistantAccent).minimumTapTarget()
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Änderungen").foregroundStyle(.secondaryText)
                    }
                }
                if draft.hasFollowUp { followUpSection }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Vorschlag von ChatGPT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if draft.changes.isEmpty { SheetToolbarButton(.close, action: onDiscard) }
                    else {
                        Button("Verwerfen", systemImage: "xmark", action: onDiscard)
                            .labelStyle(.iconOnly)
                            .accessibilityShowsLargeContentViewer()
                    }
                }
                if !draft.changes.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Vorschlag übernehmen", systemImage: "checkmark") { onApply(draft.selection) }
                            .labelStyle(.iconOnly)
                            .accessibilityShowsLargeContentViewer()
                            .disabled(draft.selection.changes.isEmpty)
                    }
                }
            }
            .onDisappear { draft.followUp.discard() }
        }
        .formSheetPresentation()
    }

    /// The category of one row: the categories of the list, the fixed section and the proposed new ones (AN9a).
    private func categoryMenu(_ change: ShoppingSorter.Change) -> some View {
        Menu {
            Picker("Kategorie", selection: Binding(get: { change.toCategory }, set: { draft.pick($0, for: change.id) })) {
                ForEach(draft.categoryChoices, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            if draft.deselectedCategories.contains(change.toCategory) {
                Label("Andere Kategorie wählen", systemImage: "folder").minimumTapTarget()
            } else {
                Image(systemName: "folder").minimumTapTarget()
            }
        }
        .accessibilityLabel(draft.deselectedCategories.contains(change.toCategory)
                             ? Text("Andere Kategorie wählen") : Text("Kategorie wählen"))
        .accessibilityValue(change.toCategory)
    }

    private var followUpSection: some View {
        PreviewFollowUpSection(
            model: draft.followUp,
            availability: FollowUpAvailability.state(hasConsent: environment.settings.hasShoppingSortConsent,
                                                     isSignedIn: environment.ai.isSignedIn, isOffline: false),
            place: .shopping,
            quickReplies: [String(localized: "Keine neuen Kategorien"), String(localized: "Gröber einteilen")],
            placeholder: "Zur Einteilung etwas sagen …",
            footer: "Senden gibt die Namen deiner offenen Artikel und deiner Kategorien, den Vorschlag mit deinen Änderungen und deine Nachricht an ChatGPT. Mengen gehen nicht mit.",
            focusLabel: { String(localized: "Zu: \($0.itemName)") }, onSend: { message in Task { await draft.send(message) } })
    }

    /// What "Übernehmen" stores. `deselectedItems` holds `Change.id`s. Deselecting a new category drops the
    /// changes that would move items into it.
    static func selection(proposal: ShoppingSorter.Proposal, deselectedCategories: Set<String>,
                          deselectedItems: Set<String>) -> ShoppingSorter.Proposal {
        ShoppingSorter.Proposal(
            newCategories: proposal.newCategories.filter { !deselectedCategories.contains($0) },
            changes: proposal.changes.filter { !deselectedItems.contains($0.id) && !deselectedCategories.contains($0.toCategory) })
    }

    private func toggle(_ value: String, in set: inout Set<String>) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    private func checkRow(isOn: Bool, @ViewBuilder label: () -> some View, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondaryText)
                label().frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
