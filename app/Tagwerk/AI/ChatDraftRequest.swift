import AIKit
import TagwerkCore

/// A menu or confirmation can outlive its row. Several contexts share a conversation,
/// and clearing a conversation lets a different message reuse the same history index.
struct ChatDraftRequest: Equatable {
    enum Result { case unavailable, needsConfirmation, applied }

    private let message: ChatMessage
    private let conversationID: ObjectIdentifier
    private let context: AssistantModel.Context
    private let originalDraft: String
    let revisesProposal: Bool

    @MainActor
    init?(_ message: ChatMessage, assistant: AssistantModel, draft: String, voice: VoiceInputModel?, voiceModeActive: Bool) {
        guard assistant.isPresented, !voiceModeActive, voice?.isRecording != true, voice?.phase != .explaining,
              case .user(let text) = message.content, text.contains(where: { !$0.isWhitespace }),
              let conversation = assistant.conversation, conversation.history.indices.contains(message.id),
              // Image captions also appear as user rows. Only plain text messages can become drafts.
              conversation.history[message.id] == .user(text) else { return nil }
        self.message = message
        conversationID = ObjectIdentifier(conversation)
        context = assistant.context
        originalDraft = draft
        revisesProposal = assistant.composesRevision
    }

    @MainActor
    func apply(to draft: inout String, assistant: AssistantModel, voice: VoiceInputModel?,
               voiceModeActive: Bool, confirmed: Bool = false) -> Result {
        guard self == Self(message, assistant: assistant, draft: draft, voice: voice, voiceModeActive: voiceModeActive),
              case .user(let text) = message.content else { return .unavailable }
        guard confirmed || (draft.isEmpty && !revisesProposal) else { return .needsConfirmation }
        draft = text
        assistant.composesRevision = false
        voice?.draftConsumed()
        return .applied
    }
}
