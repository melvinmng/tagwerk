import SwiftUI
import TagwerkCore

/// The first step of "Mail zu Aufgabe": the mail as a card, a proposal for the task, and the optional summary from ChatGPT.
/// Fields that carry a proposal of ChatGPT are tinted and marked with a symbol until the user changes them.
struct MailTaskSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let model: MailTaskModel
    let onContinue: () -> Void
    /// Offered by shared items; the clipboard route has nothing to discard.
    var onDiscard: (() -> Void)?
    /// Whether the card shows the full message instead of the excerpt.
    @State private var showsFullBody = false
    @FocusState private var followUpFocused: Bool

    @State private var showsMail = false

    private var calendar: Calendar { environment.planning.calendar }
    /// A faint tint behind a proposed field; a fill, so it does not carry any text.
    private static let suggestionTint = Color.assistantAccent.opacity(0.12)

    var body: some View {
        NavigationStack {
            Form {
                mailCard
                taskSection
                dueSection
                followUpSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Mail zu Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        model.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Weiter", action: onContinue).disabled(!model.canContinue)
                }
                if let onDiscard {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Verwerfen", role: .destructive) {
                            model.cancel()
                            onDiscard()
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: Bindable(model).showsConsent) {
                MailSummaryConsentSheet(onAgree: { model.consentGiven() }, onDecline: { model.showsConsent = false })
            }
        }
        .onDisappear { model.cancel() }
    }

    // MARK: Mail card

    /// One section: subject, sender and date, the first lines of the mail, and the button for the summary.
    private var mailCard: some View {
        Section {
            DisclosureGroup(isExpanded: $showsMail) {
                if !model.bodyText.isEmpty { bodyText }
                summaryControl
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.subject.isEmpty ? String(localized: "Ohne Betreff") : model.subject)
                        .font(.headline).lineLimit(showsMail ? nil : 2)
                    if let byline {
                        Text(byline).font(.subheadline).foregroundStyle(.secondaryText).lineLimit(showsMail ? nil : 2)
                    }
                }
            }
        } footer: {
            if case .failed(let message) = model.phase {
                Text(message).foregroundStyle(.redText)
            } else if showsMail && environment.settings.mailSummaryConsent && environment.ai.isSignedIn {
                Text("Gesendet werden nur Betreff, Absendername und Text, nur auf dein Tippen.")
            } else if showsMail && !environment.ai.isSignedIn && environment.ai.hasLocalFallback {
                Text("Bleibt auf diesem Gerät – ohne Übertragung an ChatGPT.")
            }
        }
    }

    /// "Absender · Datum", whichever of the two exist.
    private var byline: String? {
        let parts = [model.senderLine, model.date?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var bodyText: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.bodyIsTruncated {
                Button {
                    showsFullBody.toggle()
                } label: {
                    if showsFullBody { Text("Weniger anzeigen") }
                    else { Text("Ganze Mail anzeigen") }
                }.buttonStyle(.borderless)
            }
            Text(showsFullBody ? model.bodyText : model.bodyPreview)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var summaryControl: some View {
        if environment.ai.isSignedIn {
            Button {
                model.summarize()
            } label: {
                HStack {
                    Label("Mit ChatGPT zusammenfassen", systemImage: "sparkles")
                    if model.phase == .loading {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.phase == .loading || model.bodyText.isEmpty)
        } else if environment.ai.hasLocalFallback {
            Button {
                model.summarizeLocally()
            } label: {
                HStack {
                    Label("Lokal zusammenfassen", systemImage: "cpu")
                    if model.phase == .loading {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.phase == .loading || model.bodyText.isEmpty)
        } else {
            Text("Für die Zusammenfassung melde dich unter Einstellungen › KI bei ChatGPT an.")
                .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Follow-up

    /// The input line below the fields (task E1): the mail, the fields with the ones set by hand and the message go to ChatGPT.
    /// Only with the consent of the summary and a ChatGPT sign-in; the fields stay editable by hand either way.
    @ViewBuilder private var followUpSection: some View {
        let availability = FollowUpAvailability.state(hasConsent: model.canFollowUp, isSignedIn: environment.ai.isSignedIn, isOffline: false)
        Section {
            FollowUpBar(availability: availability, state: model.followUpState, place: .chat,
                        quickReplies: [String(localized: "Kürzer"), String(localized: "Frist prüfen"), String(localized: "Auf Deutsch")],
                        placeholder: "Zum Vorschlag etwas sagen …",
                        footer: "Senden gibt Betreff, Absendername und Text der Mail, die Aufgabe mit deinen Änderungen und deine Nachricht an ChatGPT. Adressen gehen nicht mit.",
                        isFocused: $followUpFocused, onSend: { message in Task { await model.revise(message) } },
                        onRetry: { Task { await model.revise(model.lastFollowUpMessage) } }) {
                if !model.followUpReply.isEmpty {
                    FollowUpAnswerRow(reply: model.followUpReply, mark: model.canUndoRevision ? .byAssistant : nil,
                                      onUndo: model.canUndoRevision ? { model.undoRevision() } : nil)
                }
            }
        } header: {
            if availability != .hidden { AssistantDiscussionHeading() }
        }
    }

    // MARK: Task

    private var taskSection: some View {
        Section {
            suggestionRow(.title) {
                TextField(form: "Titel", text: Binding(get: { model.title }, set: { model.editTitle($0) }), axis: .vertical)
                    .accessibilityLabel("Titel")
                    .accessibilityIdentifier(AccessibilityID.Tasks.sharedTitle)
                    .lineLimit(1...4)
                    .keyboardDoneButton()
            }
            suggestionRow(.notes) {
                TextField(form: "Notiz", text: Binding(get: { model.notes }, set: { model.editNotes($0) }), axis: .vertical)
                    .keyboardDoneButton()
            }
            if let reference {
                // Sender and link go into the notes of the task as before; here they are only shown.
                Text(reference).font(.footnote).foregroundStyle(.secondaryText)
            }
        } header: {
            Text("Aufgabe").foregroundStyle(.secondaryText)
        }
    }

    /// "Von: …  · Link zur Mail"; nil when the mail has neither.
    private var reference: String? {
        let parts = [model.senderNote, model.hasMailLink ? String(localized: "Link zur Mail") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Fällig" is one row with the switch and the date; a proposed date is tinted like the other fields. "Uhrzeit" stays a row.
    private var dueSection: some View {
        Section {
            suggestionRow(.due) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { dueLabel; Spacer(minLength: 8); dueDatePicker; dueToggle }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { dueLabel; Spacer(minLength: 8); dueToggle }
                        dueDatePicker
                    }
                }
            }
            if let due = model.due {
                Toggle("Uhrzeit", isOn: Binding(
                    get: { due.hasTime },
                    set: { on in
                        let moment = due.startDate(in: calendar)
                        model.editDue(DueDate(date: on ? moment.addingTimeInterval(9 * 3600) : moment, includeTime: on, calendar: calendar))
                    }))
            }
        } footer: {
            if !model.suggestedFields.isEmpty {
                Text("✦ Vorschlag von ChatGPT. Ändern oder so lassen; gesichert wird erst im nächsten Schritt.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var dueLabel: some View { Text("Fällig") }

    private var dueToggle: some View {
        Toggle("Fällig", isOn: Binding(
            get: { model.due != nil },
            set: { on in model.editDue(on ? (model.due ?? defaultDue) : nil) }))
            .labelsHidden()
    }

    @ViewBuilder
    private var dueDatePicker: some View {
        if let due = model.due {
            FormDateTimePicker(title: "Datum", selection: Binding(
                get: { due.startDate(in: calendar) },
                set: { model.editDue(DueDate(date: $0, includeTime: due.hasTime, calendar: calendar)) }),
                               includesTime: due.hasTime)
                .labelsHidden()
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)
        }
    }

    /// A row with a proposal of ChatGPT: a symbol on the left and a tinted background until the user changes the value. The
    /// structure stays the same in both states, so a focused field keeps its focus when the mark goes. VoiceOver gets the
    /// action "Vorschlag übernehmen" instead of a button.
    private func suggestionRow<Content: View>(_ field: MailTaskModel.Field, @ViewBuilder content: () -> Content) -> some View {
        let isSuggested = model.suggestedFields.contains(field)
        return HStack(spacing: 8) {
            if isSuggested {
                Image(systemName: "sparkles").foregroundStyle(.assistantAccent).accessibilityHidden(true)
            }
            content()
                .accessibilityHint(isSuggested ? Text("Vorschlag von ChatGPT") : Text(verbatim: ""))
                .accessibilityActions {
                    if isSuggested { Button("Vorschlag übernehmen") { model.confirm(field) } }
                }
        }
        .listRowBackground(isSuggested ? Self.suggestionTint : nil)
    }

    private var defaultDue: DueDate {
        DueDate(date: calendar.date(byAdding: .day, value: 1, to: .now) ?? .now, includeTime: false, calendar: calendar)
    }
}
