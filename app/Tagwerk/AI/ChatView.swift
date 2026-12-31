import AIKit
import SwiftUI
import TagwerkCore

/// The assistant chat sheet (mockup e): context chip, messages, action cards that run only after
/// "Bestätigen", composer. Errors are rows with "Erneut versuchen", not dialogs.
struct ChatView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let assistant: AssistantModel
    @State private var draft = ""
    @State private var askingDiscard = false
    @State private var replacingDraft: ChatDraftRequest?
    @State private var reusedDraft = false
    @State private var signIn: ChatGPTSignInModel?
    @State private var showingPrivacy = false
    @State private var askingClear = false
    @State private var voice: VoiceInputModel?
    @FocusState private var composing: Bool
    /// Sheet height; the voice mode uses half height so the calendar stays visible (SP5a).
    @State private var detent: PresentationDetent = .large
    @State private var explainingVoiceMode = false
    /// The note card whose proposal is shown in `NoteChangeSheet`.
    @State private var noteDetail: NoteDetailRequest?
    /// The card whose sheet "Vorschlag anpassen" is open; set by "Anpassen" on a card with an editor.
    @State private var adjusting: ToolCall?
    /// The goal card with a warning whose "Übernehmen" waits for the second confirmation.
    @State private var confirmingGoal: ToolCall?

    private var conversation: Conversation? { assistant.conversation }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if assistant.clearFailed { clearFailure }
                if voiceModeRunning {
                    if detent == .large { messages }
                    VoiceModePanel(assistant: assistant, contextText: contextText, showsExchange: detent != .large,
                                   onShowHistory: { detent = .large })
                        .background(.bar)
                } else {
                    contextChip
                    messages
                    composer
                }
            }
            .presentationDetents(voiceModeRunning ? [.medium, .large] : [.large], selection: $detent)
            .presentationBackgroundInteraction(voiceModeRunning ? .enabled(upThrough: .medium) : .disabled)
            .navigationTitle("ChatGPT")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                setUpVoice()
                // "Fortschritt besprechen" prepares the first message; the user sends it with a tap.
                if let prefill = assistant.takeGoalsPrefill() { draft = prefill }
            }
            .alert("Mögliche Zugangsdaten erkannt", isPresented: Bindable(assistant).blockedCredential) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Entferne Zugangsdaten aus deiner Nachricht. Sie wurde nicht gesendet.")
            }
            .sheet(item: Binding(get: { assistant.sharing.pending }, set: { _ in })) { request in
                ChatSharingPrompt(sharing: assistant.sharing, request: request)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
                assistant.sharing.cancel()
            }
            .onDisappear {
                replacingDraft = nil
                assistant.sharing.cancel()
                voice?.cancel()
                environment.voiceMode.end()
                environment.voiceOutput.stop()
            }
            .onChange(of: draft) { _, text in
                if text.isEmpty {
                    reusedDraft = false
                    voice?.draftConsumed()
                }
            }
            .onChange(of: assistant.context) {
                replacingDraft = nil
                if reusedDraft { draft = "" }
            }
            // Nothing left to revise: the reference of the next message goes away with the cards.
            .onChange(of: conversation?.pendingActions.isEmpty) { _, isEmpty in if isEmpty == true { assistant.composesRevision = false } }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Label("ChatGPT", systemImage: "sparkles").labelStyle(.titleAndIcon).font(.headline)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done, action: requestDismissal)
                        .disabled(dismissal == .waitForVoiceSend)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        clearButton
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Mehr")
                }
            }
            .confirmationDialog("Verlauf löschen?", isPresented: $askingClear, titleVisibility: .visible) {
                Button("Verlauf löschen", role: .destructive) { assistant.clear() }
            }
            // The second confirmation hangs on the chat view, never on the card in the list (a dialog on a row does not open reliably).
            .confirmationDialog("Trotzdem übernehmen?", isPresented: Binding(get: { confirmingGoal != nil }, set: { if !$0 { confirmingGoal = nil } }),
                                titleVisibility: .visible, presenting: confirmingGoal) { call in
                Button("Trotzdem übernehmen", role: .destructive) { Task { await assistant.confirm(call, acknowledgedWarning: true) } }
                    .accessibilityIdentifier(AccessibilityID.GoalPlanning.confirmAnyway)
            } message: { call in
                Text(assistant.goalCardContent(for: call)?.warning ?? "")
            }
            .sheet(item: $adjusting) { call in
                ProposalAdjustSheet(assistant: assistant, call: call)
            }
            .sheet(item: $noteDetail) { request in
                if let detail = request.card.detail {
                    NoteChangeSheet(card: request.card, detail: detail,
                                    onDecline: { Task { await assistant.decline(request.call) } },
                                    onConfirm: { Task { await assistant.confirm(request.call) } })
                }
            }
        }
        .interactiveDismissDisabled(dismissal != .close)
        .alert("Ungesendete Nachricht verwerfen?", isPresented: $askingDiscard) {
            Button("Verwerfen", role: .destructive) {
                assistant.composesRevision = false
                dismiss()
            }
            Button("Weiter bearbeiten", role: .cancel) { composing = true }
        }
    }

    private var clearButton: some View {
        Button("Verlauf löschen", role: .destructive) { askingClear = true }
            .disabled(conversation?.isBusy == true)
    }

    private var clearFailure: some View {
        WrappingRowLayout(spacing: 8) {
            Label("Verlauf konnte nicht gelöscht werden.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText).fixedSize(horizontal: false, vertical: true)
            clearButton.frame(minHeight: 44)
        }
        .font(.subheadline)
        .padding(.horizontal)
    }

    private var dismissal: ChatDismissal {
        ChatDismissal(draft: draft, dictation: voice?.machine, voiceMode: environment.voiceMode.machine)
    }

    private func requestDismissal() {
        let decision = dismissal
        guard decision != .waitForVoiceSend else { return }
        // Stop the countdown before presenting the alert. Ending voice mode moves heard text into the draft.
        if voiceModeRunning { environment.voiceMode.end() }
        if decision == .confirmDiscard {
            if let voice, voice.isRecording { voice.finish() }
            askingDiscard = true
        } else {
            dismiss()
        }
    }

    // MARK: Voice

    private var signInPanel: some View {
        VStack(spacing: 8) {
            ChatGPTPlanNotice()
            if let message = signIn?.message { AIStatusRow(message: message) }
            if signIn?.isSigningIn == true {
                ProgressView("Anmeldung läuft …")
            } else {
                Button {
                    let account = ChatGPTSignInModel(ai: environment.ai)
                    signIn = account
                    Task { _ = await account.signIn() }
                } label: {
                    Text("Mit ChatGPT anmelden")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .primaryFormAction()
                .tint(.assistantAccent)
            }
            Button("Datenschutzhinweis") { showingPrivacy = true }
                .frame(minHeight: 44)
                .foregroundStyle(.assistantAccent)
                .sheet(isPresented: $showingPrivacy) {
                    NavigationStack {
                        AIPrivacyView()
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    SheetToolbarButton(.done) { showingPrivacy = false }
                                }
                            }
                    }
                }
            Text("Dein Entwurf wird erst gesendet, wenn du auf Senden tippst.")
                .font(.footnote).foregroundStyle(.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical)
    }

    private var showsMicrophone: Bool { environment.settings.voiceInputEnabled }
    private var canSend: Bool { conversation?.isBusy != true && environment.ai.isSignedIn }
    private var recognitionLanguage: VoiceLanguage {
        environment.settings.dictationLanguage(at: .chat)
    }

    private var voiceModeRunning: Bool { environment.voiceMode.isRunning }
    /// The send button turns into the voice mode entry while the field is empty (SP5 Einstieg).
    private var offersVoiceMode: Bool {
        showsMicrophone && environment.ai.isSignedIn && assistant.allowsVoiceMode
            && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func requestVoiceMode() {
        if environment.settings.voiceModeExplained { startVoiceMode() } else { explainingVoiceMode = true }
    }

    private func startVoiceMode() {
        explainingVoiceMode = false
        environment.settings.voiceModeExplained = true
        voice?.cancel()
        composing = false
        let mode = environment.voiceMode
        mode.onMoveToDraft = { text in
            let combined = draft.isEmpty ? text : draft + " " + text
            if let voice { voice.fillDraft(combined) } else { draft = combined }
        }
        mode.onEnded = { detent = .large }
        detent = .medium
        mode.start()
    }

    private func setUpVoice() {
        guard voice == nil else { return }
        let model = VoiceInputFactory.make(environment, place: .chat)
        model.readDraft = { draft }
        model.writeDraft = { draft = $0 }
        model.rejectSend = assistant.rejectIfCredential
        model.onSend = { text in
            environment.voiceOutput.stop()
            Task { await assistant.send(text, spoken: true) }
        }
        voice = model
    }

    // MARK: Parts

    private var contextChip: some View {
        ChatContextChip(text: contextText, isPrivate: isNotesContext, editing: composing)
    }

    /// The chip text already starts with "Kontext:" in most contexts; only the bare planning text lacks it.
    /// Prefixing blindly made VoiceOver read "Kontext: Kontext: …".
    static func contextAccessibilityLabel(for text: String) -> String {
        // Reuses the "Kontext: %@" key, so the prefix follows the language and no extra catalog entry is needed.
        let prefix = String(localized: "Kontext: \("")")
        return text.hasPrefix(prefix) ? text : String(localized: "Kontext: \(text)")
    }

    private var contextText: String {
        switch assistant.context {
        case .planning(let scope, _):
            let days = environment.planning.days
            guard let first = days.first?.day, let last = days.last?.day else { return String(localized: "Planen") }
            let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
            let range = first == last ? first.startDate(in: environment.planning.calendar).formatted(format)
                : "\(first.startDate(in: environment.planning.calendar).formatted(format))–\(last.startDate(in: environment.planning.calendar).formatted(format))"
            return String(localized: "Kontext: \(AIPlanBar.actionName(scope)) \(range)")
        case .tasks: return String(localized: "Kontext: Aufgaben")
        case .settings: return String(localized: "Kontext: allgemein")
        case .capture: return String(localized: "Kontext: Erfassen")
        case .goals: return String(localized: "Kontext: Ziele planen")
        case .task: return assistant.task.map { String(localized: "Kontext: \($0.title)") } ?? String(localized: "Kontext: Aufgabe")
        case .notes(let folderID):
            // The line says what stays out, so the user sees why the assistant does not find the private folders.
            let excluded = NoteToolAccess.listText(assistant.privateFolderNames)
            if let folderID, let name = assistant.noteFolderName(folderID) {
                return String(localized: "Kontext: Notizen in „\(name)“ · ohne \(excluded)")
            }
            return String(localized: "Kontext: Notizen · ohne \(excluded)")
        case .note(let id):
            let excluded = NoteToolAccess.listText(assistant.privateFolderNames)
            guard let title = assistant.noteTitle(id) else { return String(localized: "Kontext: Notizen · ohne \(excluded)") }
            return String(localized: "Kontext: Notiz „\(title)“ · ohne \(excluded)")
        }
    }

    private var isNotesContext: Bool {
        switch assistant.context {
        case .notes, .note: true
        default: false
        }
    }

    @ViewBuilder
    private var introduction: some View {
        switch assistant.context {
        case .goals:
            welcome("Was möchtest du erreichen?",
                    "ChatGPT schlägt Ziele anhand deiner freigegebenen Daten vor. Tagwerk prüft jeden Vorschlag. Du bestätigst jedes Ziel einzeln.")
        case .notes, .note:
            welcome("Was möchtest du in deinen Notizen finden?",
                    "Du kannst auch Änderungen vorschlagen lassen. Jede Änderung bestätigst du einzeln.")
        case .capture:
            welcome("Wobei brauchst du Hilfe?",
                    "Deine Einträge zu Essen, Trinken und Training sind in diesem Chat nicht verfügbar. Änderungen bestätigst du vor der Übernahme.")
        case .task, .tasks, .planning, .settings:
            welcome("Was möchtest du planen?",
                    "Frag nach deinem Tag oder deinen Aufgaben. Tagwerk übernimmt Änderungen erst, wenn du sie bestätigst.")
        }
    }

    private func welcome(_ title: LocalizedStringResource, _ details: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingTextLabel(text: String(localized: title), style: .title3, identifier: "chat.introduction", bold: true)
                .accessibilityAddTraits(.isHeader)
            WrappingTextLabel(text: String(localized: details), style: .subheadline, color: UIColor(Color.secondaryText))
        }
        .padding(.vertical, 8)
    }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Not lazy on purpose: a card is several hundred points tall in the largest text sizes, and with estimated row
                // heights the animated scroll to "end" could land where the lazy stack had realized no row. The chat then stayed
                // blank below the user's message and the proposed card (and its buttons) never entered the view hierarchy.
                // The saved history is only shortened when the user clears the chat, so a long chat lays out every row; that
                // costs layout time on open, which is accepted over a chat that can lose its newest card.
                VStack(alignment: .leading, spacing: 10) {
                    if !environment.ai.isSignedIn { signInPanel }
                    if conversation?.truncatedNotice == true {
                        Text("Ältere Nachrichten werden nicht mehr mitgeschickt.")
                            .font(.caption).foregroundStyle(.secondaryText).frame(maxWidth: .infinity)
                    }
                    if environment.ai.isSignedIn && conversation?.history.isEmpty != false {
                        introduction
                    }
                    ForEach(conversation?.messages ?? []) { message in
                        row(message).id(message.id)
                    }
                    if let text = conversation?.streamingText, !text.isEmpty {
                        // The same blocks as the finished message, so the answer does not change its look when it ends.
                        ChatMarkdownView(text: text, isStreaming: true).equatable().id("streaming")
                    } else if conversation?.state == .streaming {
                        ProgressView().frame(maxWidth: .infinity, alignment: .leading).id("streaming")
                    }
                    if case .failed(let error) = conversation?.state {
                        WrappingRowLayout(spacing: 8) {
                            Label(error.userMessage, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orangeText).fixedSize(horizontal: false, vertical: true)
                            Button("Erneut versuchen") { Task { await assistant.retry() } }
                                .frame(minHeight: 44)
                        }
                        .font(.subheadline)
                    }
                    if conversation?.roundLimitReached == true {
                        Text("Der Assistent hat zu viele Schritte gebraucht und angehalten. Formuliere die Bitte genauer.")
                            .font(.caption).foregroundStyle(.secondaryText)
                    }
                    if !voiceModeRunning, let pending = conversation?.pendingActions, !pending.isEmpty {
                        proposalActions(pending).keepsKeyboardOnTap()
                    }
                    // A long explanation must scroll with the conversation, leaving the input reachable.
                    if explainingVoiceMode {
                        VoiceModeExplanation(onStart: startVoiceMode, onCancel: { explainingVoiceMode = false })
                            .id("voiceExplanation")
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .onChange(of: explainingVoiceMode) { _, visible in
                if visible { proxy.scrollTo("voiceExplanation", anchor: .top) }
            }
            .onChange(of: assistant.composesRevision) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: conversation?.messages.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: conversation?.streamingText) { _, text in
                // The new message already scrolls the completed answer into view.
                if text?.isEmpty == false { proxy.scrollTo("end", anchor: .bottom) }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder
    private func row(_ message: ChatMessage) -> some View {
        switch message.content {
        case .user(let text):
            VStack(alignment: .trailing, spacing: 2) {
                let bubble = Text(text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.25), in: RoundedRectangle(cornerRadius: 16))
                if let request = ChatDraftRequest(message, assistant: assistant, draft: draft, voice: voice,
                                                  voiceModeActive: voiceModeRunning || explainingVoiceMode) {
                    bubble
                        .contextMenu {
                            Button("Als Entwurf verwenden", systemImage: "square.and.pencil") { useAsDraft(request) }
                        }
                        .accessibilityAction(named: Text("Als Entwurf verwenden")) { useAsDraft(request) }
                } else {
                    bubble
                }
                if assistant.isSpoken(message) {
                    Label("gesprochen", systemImage: "mic.fill").font(.caption2).foregroundStyle(.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant(let text):
            VStack(alignment: .leading, spacing: 6) {
                SpokenAnswerText(id: "message-\(message.id)", text: text).textSelection(.enabled)
                WrappingRowLayout(spacing: 8) {
                    ReadAloudButton(id: "message-\(message.id)", text: text)
                    CopyAnswerButton(text: text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .action(let call, let status):
            let card = assistant.describe(call, isOpen: status == .pending)
            ActionCardView(card: card, status: status, time: assistant.actionTimes[call.id],
                           onConfirm: { if card.asksTwice { confirmingGoal = call } else { Task { await assistant.confirm(call) } } },
                           onDecline: { Task { await assistant.decline(call) } },
                           canConfirm: !card.blocksConfirmation,
                           isBusy: conversation?.isBusy == true,
                           proposal: proposalPosition(of: call),
                           onShowDetail: card.detail == nil ? nil : { noteDetail = NoteDetailRequest(call: call, card: card) },
                           onAdjust: status == .pending && card.canAdjust ? { adjusting = call } : nil)
        case .activity(let call, let output):
            // A read call the user should see ("Gelesen: „Titel“"); small and grey, not an answer.
            if let text = assistant.activityText(call, output: output) {
                Label(text, systemImage: "doc.text").font(.caption).foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// "Vorschlag i von n" while several note cards are open; `nil` for one card and for other cards.
    private func proposalPosition(of call: ToolCall) -> (index: Int, count: Int)? {
        let open = (conversation?.pendingActions ?? []).filter { NoteChatTools.noteWriteTools.contains($0.name) }
        guard open.count > 1, let index = open.firstIndex(where: { $0.id == call.id }) else { return nil }
        return (index + 1, open.count)
    }

    /// The next message includes the current state of the open cards (AN5a).
    private func reviseAllButton(count: Int) -> some View {
        Button {
            assistant.composesRevision = true
            composing = true
        } label: {
            Text(count == 1 ? String(localized: "Im Chat anpassen …") : String(localized: "Alle anpassen …"))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(PlanningChoiceStyle(tone: .assistant))
        .disabled(!canSend)
    }

    private func confirmAllButton(_ batch: Int) -> some View {
        Button {
            Task { await assistant.confirmAll() }
        } label: {
            Text("Alle bestätigen (\(batch))")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(PlanningChoiceStyle(tone: .prominent))
        .disabled(conversation?.isBusy == true)
    }

    /// Keep a single active reference above the input, with separate controls for focusing and cancelling it.
    private func revisionChip(count: Int) -> some View {
        HStack(spacing: 4) {
            Button { composing = true } label: {
                Text(count == 1 ? String(localized: "Zum offenen Vorschlag") : String(localized: "Zu allen \(count) Vorschlägen"))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            Button { assistant.composesRevision = false } label: {
                Image(systemName: "xmark.circle.fill")
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .minimumTapTarget()
            }
            .accessibilityLabel("Bezug entfernen")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.assistantAccent)
        .background(Color.assistantAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    /// Keep the group actions with the cards in the same scroll view. A second, fixed-height
    /// scroll view between the cards and the keyboard can cut a confirmation button in half.
    @ViewBuilder private func proposalActions(_ pending: [ToolCall]) -> some View {
        let batch = assistant.batchConfirmable.count
        if pending.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                if let notice = AssistantModel.singleConfirmationNotice(for: pending, me: assistant.gitHubDirectory()?.login) {
                    Text(notice).font(.footnote).foregroundStyle(.secondaryText)
                }
                ActionGridLayout {
                    if !assistant.composesRevision { reviseAllButton(count: pending.count) }
                    if batch > 1 { confirmAllButton(batch) }
                }
            }
            .padding(.top, 6)
        } else if pending.count == 1 && typeSize.isAccessibilitySize && !assistant.composesRevision {
            // At the largest sizes this action needs multiple lines. Keep them with
            // the proposal so the keyboard cannot squeeze them into the input.
            reviseAllButton(count: 1)
        }
        if assistant.composesRevision {
            Text(pending.count == 1
                 ? String(localized: "Du sendest den Vorschlag mit deinen Änderungen an ChatGPT.")
                 : String(localized: "Du sendest die offenen Vorschläge mit deinen Änderungen an ChatGPT."))
                .font(.footnote).foregroundStyle(.secondaryText)
        }
    }

    private func sendDraft() {
        let text = draft
        guard canSend, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !assistant.rejectIfCredential(text) else { return }
        let spoken = voice?.draftIsSpoken ?? false
        draft = ""
        voice?.draftConsumed()
        environment.voiceOutput.stop()
        Task { await assistant.send(text, spoken: spoken) }
    }

    private func useAsDraft(_ request: ChatDraftRequest, confirmed: Bool = false) {
        switch request.apply(to: &draft, assistant: assistant, voice: voice,
                             voiceModeActive: voiceModeRunning || explainingVoiceMode, confirmed: confirmed) {
        case .unavailable: return
        case .needsConfirmation: replacingDraft = request
        case .applied:
            reusedDraft = true
            composing = true
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let pending = conversation?.pendingActions, !pending.isEmpty {
                if assistant.composesRevision {
                    revisionChip(count: pending.count)
                } else if pending.count == 1 && !typeSize.isAccessibilitySize {
                    reviseAllButton(count: 1)
                }
            }
            if let voice { VoiceNoticeRow(voice: voice) }
            if let voice, voice.isRecording {
                VoiceRecordingBar(voice: voice, canSend: canSend)
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        TextField("Nachricht …", text: $draft, prompt: Text("Nachricht …").foregroundStyle(.secondaryText),
                                  axis: .vertical)
                            .lineLimit(1...(typeSize.isAccessibilitySize ? 3 : 5))
                            .focused($composing)
                            .accessibilityLabel("Nachricht …")
                            .accessibilityIdentifier("chat.composer")
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                        if showsMicrophone, let voice {
                            VoiceMicrophoneButton(voice: voice, isEnabled: environment.ai.isSignedIn, language: recognitionLanguage)
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, showsMicrophone ? 2 : 12)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 19))
                    .overlay {
                        RoundedRectangle(cornerRadius: 19)
                            .strokeBorder(composing ? Color.assistantAccent.opacity(0.65) : Color.clear, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                    if offersVoiceMode {
                        Button(action: requestVoiceMode) {
                            Image(systemName: "waveform.circle.fill").font(.title)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).minimumTapTarget()
                        }
                        .disabled(!canSend)
                        .accessibilityLabel("Sprechmodus starten")
                    } else {
                        Button(action: sendDraft) {
                            Image(systemName: "arrow.up.circle.fill").font(.title)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).minimumTapTarget()
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !canSend)
                        .accessibilityLabel("Senden")
                    }
                }
                .tint(.assistantAccent)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .keepsKeyboardOnTap()
        .alert("Entwurf ersetzen?", isPresented: Binding(get: { replacingDraft != nil }, set: { if !$0 { replacingDraft = nil } }),
               presenting: replacingDraft) { request in
            Button("Ersetzen", role: .destructive) { useAsDraft(request, confirmed: true) }
            Button("Abbrechen", role: .cancel) {}
        } message: { request in
            if request.revisesProposal {
                Text("Der Bezug zu den offenen Vorschlägen wird entfernt.")
            }
        }
    }
}

/// Long note titles and the list of private folders can span more lines than fit above the keyboard.
/// Keep the entire label available to read and let just the excess scroll.
enum ChatContextFit {
    /// Keep a separator with the text after it, even when only one line fits above the keyboard.
    static func displayedText(_ text: String, compact: Bool = false) -> String {
        let prefix = String(localized: "Kontext: \("")")
        let dropPrefix = compact && text.hasPrefix(prefix) && text.count > prefix.count
        let visible = dropPrefix ? String(text.dropFirst(prefix.count)) : text
        return visible.replacingOccurrences(of: " · ", with: " ·\u{00a0}")
    }

    /// Keep a whole number of lines between the fixed insets. The composer needs the rest of the sheet.
    static func viewportHeight(lineHeight: CGFloat, compact: Bool) -> CGFloat {
        let line = max(1, ceil(lineHeight))
        let budget: CGFloat = compact ? 70 : 138
        return max(1, floor(budget / line)) * line
    }
}

private struct ChatContextChip: View {
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize
    let text: String
    let isPrivate: Bool
    let editing: Bool
    @State private var contentHeight: CGFloat = 44

    var body: some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let compact = editing || verticalSize == .compact
        let limit = ChatContextFit.viewportHeight(lineHeight: font.lineHeight, compact: compact)
        let visible = ChatContextFit.displayedText(text, compact: compact && typeSize.isAccessibilitySize)
        let scrolls = contentHeight > limit
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: isPrivate ? "lock" : "scope")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
            ScrollView {
                WrappingTextLabel(text: visible, style: .caption1, color: UIColor(Color.secondaryText),
                                  spokenText: ChatView.contextAccessibilityLabel(for: text))
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { contentHeight = $0 }
            }
            .scrollDisabled(!scrolls)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(contentHeight, limit))
            if scrolls {
                Image(systemName: "arrow.up.and.down").font(.caption2)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(height: limit)
                    .accessibilityHidden(true)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondaryText)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
        .padding(.vertical, 6)
    }
}

/// An action card (mockup e): "Vorschlag · noch nicht ausgeführt" with "Verwerfen" and
/// "Bestätigen"; afterwards a record "✓ Ausgeführt · 09:38" or the error.
struct ActionCardView: View {
    let card: AssistantModel.ActionCard
    let status: ChatMessage.ActionStatus
    let time: Date?
    let onConfirm: () -> Void
    let onDecline: () -> Void
    /// False while the card lacks something the user has to choose first: "Bestätigen" is then disabled.
    var canConfirm = true
    /// True while a conversation turn is already running, so action buttons are temporarily disabled.
    var isBusy = false
    /// A row below the change text, e.g. the target of an issue suggested from a note.
    var accessory: AnyView? = nil
    /// The place of a note card among several open ones: "Vorschlag 2 von 3 · noch nicht ausgeführt".
    var proposal: (index: Int, count: Int)? = nil
    /// Opens the sheet "Änderung ansehen"; `nil` for cards without a proposal to look at.
    var onShowDetail: (() -> Void)? = nil
    /// Opens the sheet "Vorschlag anpassen"; `nil` for cards without an editor (no third button, AN11a).
    var onAdjust: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Text(card.title).font(.headline)
            if let mark = card.mark, status == .pending { ProposalMarkLabel(mark: mark) }
            changeText
            if let accessory { accessory }
            if let onShowDetail {
                Button(action: onShowDetail) {
                    Label(detailTitle, systemImage: "doc.text.magnifyingglass")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumTapTarget()
                }
                .buttonStyle(.borderless)
            }
            if let warning = card.warning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.redText)
            }
            if case .done(let output) = status, let error = Self.error(in: output) {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orangeText)
            }
            if status == .pending { buttons }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            if status == .pending {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.assistantAccent.opacity(0.45))
                    .allowsHitTesting(false)
            }
        }
        .accessibilityActions {
            if status == .pending, let onAdjust { Button("Anpassen", action: onAdjust) }
        }
    }

    /// What the card changes. An adjusted card shows the old value of each changed part struck through before the new one
    /// (AN2a); when the two texts do not have the same parts, the whole proposal of the model follows below.
    @ViewBuilder
    private var changeText: some View {
        if let proposed = card.proposedChange, status == .pending {
            if let parts = ProposalChangeText.parts(current: card.change, proposed: proposed) {
                Text(ProposalChangeText.attributed(parts)).font(.subheadline).foregroundStyle(.secondaryText)
                    .accessibilityLabel(Text(ProposalChangeText.spoken(parts)))
            } else {
                Text(card.change).font(.subheadline).foregroundStyle(.secondaryText)
                Text("Vorschlag der KI: \(proposed)").font(.caption).foregroundStyle(.secondaryText).strikethrough()
                    .accessibilityLabel(Text("Vorschlag der KI: \(proposed)"))
            }
        } else {
            Text(card.change).font(.subheadline).foregroundStyle(.secondaryText)
        }
    }

    /// Keep the actions in reading order and give each its own row if the longest title needs more space.
    private var buttons: some View {
        ActionGridLayout(gap: 6) {
            Button(action: onDecline) { actionTitle(String(localized: "Verwerfen")) }
                .secondaryFormAction()
                .disabled(isBusy)
            if let onAdjust {
                Button(action: onAdjust) { actionTitle(String(localized: "Anpassen")) }
                    .secondaryFormAction()
                    .disabled(isBusy)
            }
            Button(role: card.isDestructive ? .destructive : nil, action: onConfirm) {
                actionTitle(card.confirmTitle ?? String(localized: "Bestätigen"))
            }
            .primaryFormAction()
            .tint(card.isDestructive ? Color.redText : Color.primary)
            .disabled(!canConfirm || isBusy)
        }
        .padding(.top, 4)
    }

    private func actionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 32)
    }

    @ViewBuilder
    private var header: some View {
        switch status {
        case .pending:
            if let proposal {
                Text("Vorschlag \(proposal.index) von \(proposal.count) · noch nicht ausgeführt").font(.caption).foregroundStyle(.assistantAccent)
            } else {
                Text("Vorschlag · noch nicht ausgeführt").font(.caption).foregroundStyle(.assistantAccent)
            }
        case .running:
            HStack(spacing: 6) { ProgressView(); Text("Wird ausgeführt …").font(.caption).foregroundStyle(.secondaryText) }
        case .done(let output):
            if Self.error(in: output) != nil {
                Text("Nicht ausgeführt").font(.caption).foregroundStyle(.orangeText)
            } else {
                let done = time.map { String(localized: "✓ Ausgeführt · \($0.formatted(date: .omitted, time: .shortened))") } ?? String(localized: "✓ Ausgeführt")
                Text(card.doneNote.map { done + " · " + $0 } ?? done).font(.caption).foregroundStyle(.greenText)
            }
        case .declined:
            Text("Verworfen").font(.caption).foregroundStyle(.secondaryText)
        case .revised:
            Text("Überarbeitet").font(.caption).foregroundStyle(.secondaryText)
        }
    }

    /// "Notiz ansehen" for a new note and a deletion, "Änderung ansehen" for a revision.
    private var detailTitle: LocalizedStringKey {
        if case .update = card.detail { return "Änderung ansehen" }
        return "Notiz ansehen"
    }

    /// The `error` of a function output, if it reports one.
    static func error(in output: String) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any] else { return nil }
        if let error = json["error"] as? String { return error }
        if json["status"] as? String == "not_run" { return json["message"] as? String }
        return nil
    }
}
