import SwiftUI
import TagwerkCore

/// The card at the top of the list after the language changed (mockup SPC1a): it offers to translate the open items
/// with ChatGPT or to leave them as they are.
struct ShoppingTranslationCard: View {
    let offer: ShoppingTranslationModel.Offer
    let isSignedIn: Bool
    let onTranslate: () -> Void
    let onKeep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            WrappingTextLabel(text: offer.message ?? Self.text(language: offer.language, count: offer.openCount),
                              style: .subheadline, color: UIColor(Color.secondaryText))
            PairedActionLayout {
                translateButton
                keepButton
            }
            if !isSignedIn {
                WrappingTextLabel.footnote("Anmeldung unter Einstellungen › KI")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var title: LocalizedStringKey {
        offer.language == .english ? "Einkaufsliste jetzt auf Englisch" : "Einkaufsliste jetzt auf Deutsch"
    }

    /// "Neue Artikel kommen auf Englisch. Die 10 offenen Artikel bleiben, wie sie sind."
    static func text(language: VoiceLanguage, count: Int) -> String {
        let first = language == .english ? String(localized: "Neue Artikel kommen auf Englisch.") : String(localized: "Neue Artikel kommen auf Deutsch.")
        let second = count == 1 ? String(localized: "Der offene Artikel bleibt, wie er ist.")
                                : String(localized: "Die \(count) offenen Artikel bleiben, wie sie sind.")
        return first + " " + second
    }

    private var translateButton: some View {
        Button(action: onTranslate) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                Text(offer.message == nil ? "Mit ChatGPT übersetzen" : "Noch einmal versuchen")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .disabled(!isSignedIn)
    }

    private var keepButton: some View {
        Button(action: onKeep) {
            Text("So lassen")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12))
    }
}

/// "Übersetzung": every item with its new name below the old one and a check; "Übernehmen" writes the checked ones (mockup SPC2a).
struct ShoppingTranslationResultSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    let preview: ShoppingTranslationModel.Preview
    let language: VoiceLanguage
    /// The rows as they are now: the answer of ChatGPT, the names the user typed over and what a follow-up changed (task D5).
    let draft: ShoppingTranslationDraft
    let onApply: ([ShoppingTranslationPlan.Change]) -> Void
    let onDiscard: () -> Void

    @State private var renamedID: String?
    @State private var newName = ""

    private var deselected: Set<String> { draft.deselected }
    private var applicable: [ShoppingTranslationPlan.Change] { draft.changes.filter { $0.blocked == nil } }
    private var blocked: [ShoppingTranslationPlan.Change] { draft.changes.filter { $0.blocked != nil } }
    private var selected: [ShoppingTranslationPlan.Change] { draft.selected }

    var body: some View {
        NavigationStack {
            List {
                if !applicable.isEmpty {
                    Section {
                        translationNotice
                        ForEach(applicable) { change in row(change) }
                    } header: {
                        let name = ShoppingTranslationModel.languageName(language)
                        WrappingTextLabel.footnote("\(selected.count) von \(applicable.count) ausgewählt · \(name)")
                    }
                }
                if applicable.isEmpty { Section { translationNotice } }
                if !blocked.isEmpty {
                    Section {
                        ForEach(blocked) { change in
                            HStack(spacing: 12) {
                                Image(systemName: "minus").foregroundStyle(Color.secondaryText).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(change.oldName)
                                    Text(reason(change)).font(.subheadline).foregroundStyle(Color.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("Bleibt unverändert")
                            .foregroundStyle(.secondaryText)
                    }
                }
                if draft.hasFollowUp { followUpSection }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Übersetzung")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Neuer Name", isPresented: Binding(get: { renamedID != nil }, set: { if !$0 { renamedID = nil } })) {
                TextField("Name", text: $newName)
                Button("Übernehmen") {
                    if let renamedID { draft.rename(renamedID, to: newName) }
                    renamedID = nil
                }
                Button("Abbrechen", role: .cancel) { renamedID = nil }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Verwerfen", action: onDiscard) }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.apply) { onApply(selected) }.disabled(selected.isEmpty)
                }
            }
        }
        .formSheetPresentation()
    }

    private var translationNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingTextLabel.footnote("Mengen bleiben, wie sie sind. Die Namen ändern sich in Apple Erinnerungen; in einer geteilten Liste sehen auch die anderen die neuen Namen.")
            if preview.leftOut > 0 {
                WrappingTextLabel.footnote("\(preview.leftOut) weitere Artikel: danach noch einmal über „•••“ übersetzen.")
            }
        }
    }

    private func row(_ change: ShoppingTranslationPlan.Change) -> some View {
        let isOn = !deselected.contains(change.id)
        let stacked = typeSize >= .xxLarge || change.quantity != nil
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button {
                draft.toggle(change.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        WrappingTextLabel(text: isOn ? change.newName : change.oldName, bold: true)
                        WrappingTextLabel(text: isOn ? change.oldName : String(localized: "Bleibt unverändert · Vorschlag „\(change.newName)“"),
                                          style: .subheadline, color: UIColor(Color.secondaryText))
                        PreviewRowMark(mark: draft.followUp.mark(of: change.id))
                        if typeSize >= .xxLarge, let quantity = change.quantity {
                            Text(quantity).font(.subheadline.weight(.medium)).foregroundStyle(.secondaryText)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if typeSize < .xxLarge, let quantity = change.quantity {
                        Text(quantity).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.accessibilityLabel(change, isSelected: isOn))
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            HStack(spacing: 8) {
                if stacked { Spacer(minLength: 0) }
                Button("Neuen Namen eingeben", systemImage: "pencil") {
                    newName = change.newName
                    renamedID = change.id
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).minimumTapTarget()
                if draft.hasFollowUp {
                    Button("Mit ChatGPT zu diesem Artikel schreiben", systemImage: "sparkles") { draft.followUp.focus = change.id }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.assistantAccent).minimumTapTarget()
                }
            }
        }
    }

    private var followUpSection: some View {
        PreviewFollowUpSection(
            model: draft.followUp,
            availability: FollowUpAvailability.state(hasConsent: environment.settings.hasShoppingSortConsent,
                                                     isSignedIn: environment.ai.isSignedIn, isOffline: false),
            place: .shopping,
            quickReplies: [String(localized: "Britisches Englisch"), String(localized: "Markennamen lassen")],
            placeholder: "Zur Übersetzung etwas sagen …",
            footer: Text("Senden gibt die Namen deiner offenen Artikel, die Übersetzung mit deinen Änderungen und deine Nachricht an ChatGPT. Mengen gehen nicht mit."),
            focusLabel: { String(localized: "Zu: \($0.oldName)") }, onSend: { message in Task { await draft.send(message) } })
    }

    /// "Äpfel wird Apples, ausgewählt"
    static func accessibilityLabel(_ change: ShoppingTranslationPlan.Change, isSelected: Bool) -> String {
        if !isSelected {
            return String(localized: "„\(change.oldName)“ bleibt unverändert, Vorschlag „\(change.newName)“, nicht ausgewählt")
        }
        let state = String(localized: "ausgewählt")
        return String(localized: "\(change.oldName) wird \(change.newName), \(state)")
    }

    private func reason(_ change: ShoppingTranslationPlan.Change) -> String {
        switch change.blocked {
        case .alreadyOnList, .sameTranslationTwice:
            String(localized: "„\(change.newName)“ steht dann schon auf der Liste")
        case nil:
            ""
        }
    }
}
