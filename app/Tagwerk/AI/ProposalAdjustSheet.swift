import AIKit
import SwiftUI
import TagwerkCore

/// The sheet "Vorschlag anpassen" (mockups AN2a, AN4a): the fields of the function, below them the follow-up line to write
/// to ChatGPT about this card, "Zurück zum Vorschlag der KI" once the card carries a mark, and "Fertig", which writes the
/// values back into the card. Nothing is carried out here; the card is confirmed with "Bestätigen" (AN2a). The sheet hangs
/// on the chat view, never on the card (a sheet on a row of a list or form does not open reliably).
///
/// A follow-up answer fills the fields and carries the mark "von ChatGPT angepasst"; "Rückgängig" brings back the fields
/// from before the answer, until the user changes something by hand. Only "Fertig" changes the card, and the other cards and
/// the chat stay as they are.
struct ProposalAdjustSheet: View {
    let assistant: any CardAdjusting
    let call: ToolCall
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var editor: (any ProposalEditor)?
    @State private var followUp = FollowUpModel()
    @State private var revisionTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    /// What the follow-up line keeps while the sheet is open; nothing of it is stored.
    struct FollowUpModel {
        var state: FollowUpState = .ready
        var reply = ""
        /// The fields as they were before the last answer.
        var undoEditor: (any ProposalEditor)?
        /// The arguments the last answer produced; a later change by hand makes them differ from the fields.
        var answerArguments: Data?
        var lastMessage = ""
    }

    private var isMarked: Bool { assistant.isAdjusted(call) }

    private var availability: FollowUpAvailability {
        FollowUpAvailability.state(hasConsent: assistant.cardFollowUpHasConsent, isSignedIn: environment.ai.isSignedIn, isOffline: false)
    }

    /// True while the fields still hold what the last answer produced.
    private var showsAnswer: Bool {
        guard let editor, let answer = followUp.answerArguments else { return false }
        return Self.sameArguments(editor.arguments(), answer)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let editor {
                    editor.fields
                        .disabled(followUp.state == .sending)
                    Section {} footer: {
                        WrappingTextLabel.footnote("Geändert wird nur der Vorschlag. Ausgeführt wird erst, wenn du die Karte bestätigst.")
                    }
                    if isMarked {
                        Section {
                            Button(role: .destructive) {
                                assistant.resetAdjustment(call)
                                dismiss()
                            } label: {
                                FormActionLabel("Zurück zum Vorschlag der KI", systemImage: "arrow.uturn.backward", destructive: true)
                            }
                            .disabled(followUp.state == .sending)
                        }
                    }
                    followUpSection(editor)
                }
            }
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
            .toolbarBackground(Color(.systemGroupedBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("Vorschlag anpassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) {
                        if let editor { assistant.adjust(call, arguments: editor.arguments(), mark: showsAnswer ? .byAssistant : .byUser) }
                        dismiss()
                    }
                    .disabled(editor?.isValid != true || followUp.state == .sending)
                }
            }
            .task {
                if editor == nil { editor = assistant.proposalEditor(for: call) }
                await editor?.load()
            }
            .onDisappear {
                dismissRowUndo()
                revisionTask?.cancel()
                revisionTask = nil
            }
        }
        .undoCapsuleHost(.sheet)
        .formSheetPresentation(requiresFullHeight: true)
    }

    // MARK: Follow-up

    @ViewBuilder
    private func followUpSection(_ editor: any ProposalEditor) -> some View {
        Section {
            FollowUpBar(availability: availability, state: followUp.state, place: .chat,
                        quickReplies: CardReviser.quickReplies(for: call.name),
                        placeholder: "ChatGPT sagen, was anders sein soll …",
                        footer: "Senden gibt diesen Vorschlag mit deinen Änderungen und deiner Nachricht an ChatGPT. Die anderen Karten bleiben, wie sie sind.",
                        isFocused: $focused, sendIdentity: call.id, onSend: { send($0) },
                        onRetry: { send(followUp.lastMessage) }) {
                if !followUp.reply.isEmpty || showsAnswer {
                    FollowUpAnswerRow(reply: followUp.reply, mark: showsAnswer ? .byAssistant : nil,
                                      onUndo: showsAnswer && followUp.undoEditor != nil ? { undo() } : nil)
                }
            }
        } header: {
            if availability != .hidden {
                Label {
                    WrappingTextLabel(text: String(localized: "Mit ChatGPT besprechen"), style: .subheadline, bold: true)
                } icon: {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.assistantAccent)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func send(_ message: String) {
        guard let editor, !message.isEmpty else { return }
        revisionTask?.cancel()
        followUp.lastMessage = message
        followUp.state = .sending
        let current = editor.arguments()
        revisionTask = Task {
            do {
                let answer = try await assistant.reviseCard(call, current: current, comment: message)
                guard !Task.isCancelled else { return }
                followUp.reply = answer.message
                if answer.changed, let revised = assistant.proposalEditor(for: call, arguments: answer.arguments) {
                    await revised.load()
                    guard !Task.isCancelled else { return }
                    followUp.undoEditor = editor
                    followUp.answerArguments = revised.arguments()
                    dismissRowUndo()
                    self.editor = revised
                } else {
                    // Nothing changed: the sentence tells why, the fields and an earlier "Rückgängig" stay as they are.
                }
                followUp.state = .ready
            } catch is CancellationError {
                return
            } catch let failure as CardReviser.Failure {
                guard !Task.isCancelled else { return }
                followUp.state = .failed(failure.message)
            } catch {
                guard !Task.isCancelled else { return }
                followUp.state = .failed(CardReviser.Failure.failed.message)
            }
        }
    }

    private func dismissRowUndo() {
        if let id = (editor as? ShoppingProposalEditor)?.removalID { environment.undo.dismiss(id) }
    }

    /// "Rückgängig": the fields from before the answer.
    private func undo() {
        guard let previous = followUp.undoEditor else { return }
        dismissRowUndo()
        editor = previous
        followUp.undoEditor = nil
        followUp.answerArguments = nil
        followUp.reply = ""
    }

    static func sameArguments(_ lhs: Data, _ rhs: Data) -> Bool {
        guard let left = ProposalArguments.decode(lhs), let right = ProposalArguments.decode(rhs) else { return false }
        return NSDictionary(dictionary: left).isEqual(to: right)
    }
}

#if DEBUG && targetEnvironment(simulator)
extension ProposalAdjustSheet {
    /// A draft without a pending conversation. The form uses its real editor, while no tool can be confirmed or sent.
    static func layoutDraft(assistant: AssistantModel, name: String, arguments: String) -> Self {
        let call = ToolCall(id: "layout", name: name, arguments: Data(arguments.utf8))
        var context = assistant.proposalEditorContext()
        context.gitHubDirectory = { nil }
        context.assignment = { _ in ProposalAssignment(repository: "sample/app", current: ["reviewer"]) }
        context.shoppingItemName = { _ in "Organic whole grain rice" }
        var sheet = Self(assistant: assistant, call: call)
        sheet._editor = State(initialValue: ProposalEditors.make(for: call, context: context))
        return sheet
    }
}
#endif
