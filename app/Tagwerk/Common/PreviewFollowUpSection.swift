import SwiftUI
import TagwerkCore

/// The same heading precedes a follow-up in cards, proposals, mail and notes.
struct AssistantDiscussionHeading: View {
    var body: some View {
        Label {
            WrappingTextLabel(text: String(localized: "Mit ChatGPT besprechen"), style: .subheadline,
                              color: UIColor(Color.secondaryText), bold: true)
        } icon: {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.assistantAccent)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// The block "Mit ChatGPT besprechen" of a preview sheet (plan ki-vorschlaege-anpassen, strand D): the follow-up bar with the
/// sentence of the last answer, "Rückgängig", a note about items of the user that an answer overwrote, and the chip that says
/// what the message is about. The sheet gives it the model and what "Senden" does; it never sends by itself.
struct PreviewFollowUpSection<Item: Identifiable & Equatable & Sendable>: View where Item.ID: Sendable {
    let model: PreviewFollowUpModel<Item>
    let availability: FollowUpAvailability
    let place: DictationPlace
    let quickReplies: [String]
    let placeholder: LocalizedStringResource
    /// What "Senden" sends, in the words of the function.
    let footer: LocalizedStringResource
    /// The chip text for the focused item, e.g. "Zu: Feta".
    let focusLabel: (Item) -> String
    let onSend: (String) -> Void
    /// A preview that owns additional fields restores them together with the rows.
    var onUndo: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var undoAction: (() -> Void)? {
        guard model.canUndo else { return nil }
        return onUndo ?? { model.undo() }
    }

    private var scope: FollowUpScope? {
        guard let id = model.focus, let item = model.items.first(where: { $0.id == id }) else { return nil }
        return FollowUpScope(label: focusLabel(item), onClear: { model.focus = nil })
    }

    var body: some View {
        Section {
            FollowUpBar(availability: availability, state: model.state, place: place, quickReplies: quickReplies,
                        placeholder: placeholder, scope: scope, isFocused: $focused,
                        sendIdentity: model.focus.map { AnyHashable("\($0)") } ?? AnyHashable("all"), onSend: onSend,
                        onRetry: { onSend(model.lastMessage) }) {
                if !model.reply.isEmpty || model.canUndo {
                    FollowUpAnswerRow(reply: model.reply, mark: model.canUndo ? .byAssistant : nil,
                                      onUndo: undoAction)
                }
                if !model.overwritten.isEmpty {
                    Label("Von dir geänderte Zeilen wurden überschrieben. „Rückgängig“ bringt sie zurück.", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orangeText)
                }
            }
        } header: {
            if availability != .hidden { AssistantDiscussionHeading() }
        } footer: {
            // The footer of the section, not a row, in the tone of the other secondary texts (the system grey is too light in the light appearance).
            if availability != .hidden { WrappingTextLabel.footnote(footer) }
        }
    }
}

/// The mark of a row of a preview ("von dir angepasst" / "von ChatGPT angepasst"); nothing for an untouched row.
struct PreviewRowMark: View {
    let mark: ProposalMark?

    var body: some View {
        if let mark { ProposalMarkLabel(mark: mark) }
    }
}
