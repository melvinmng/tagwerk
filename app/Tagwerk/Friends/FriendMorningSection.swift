import SwiftUI
import TagwerkCore

/// "Heute melden bei": the one person the morning start suggests, the first red one without an open task. "Als Aufgabe übernehmen"
/// creates the task "Bei … melden" for today; "Später" sends the person away for a week and the next one moves up. After the task was
/// created the section only says so. Nothing shows without friends, with the switch off, or for another day than today.
struct FriendMorningSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Set while the task is being created, so a second tap does nothing.
    @State private var isAdopting = false

    var body: some View {
        switch environment.friends.morningState {
        case .hidden:
            EmptyView()
        case .suggestion(let suggestion):
            suggestionSection(suggestion)
        case .adopted(let title):
            Section {
                Label {
                    Text(FriendText.adoptedText(taskTitle: title))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.greenText)
                }
                .accessibilityIdentifier(AccessibilityID.Friends.morningAdopted)
            } header: {
                Text("Heute melden bei").foregroundStyle(.secondaryText)
            }
        }
    }

    private func suggestionSection(_ suggestion: FriendMorningSuggestion) -> some View {
        let model = environment.friends
        let row = suggestion.row
        return Section {
            FriendRow(data: row, showsChevron: false, showsFullHistory: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.accessibilityLabel)
                .accessibilityValue(row.history)
                .accessibilityIdentifier(AccessibilityID.Friends.morningRow)
            buttons(for: row.id, model: model)
        } header: {
            Text("Heute melden bei").foregroundStyle(.secondaryText)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(FriendText.morningFootnote(taskTitle: suggestion.taskTitle))
                if let others = FriendText.othersWaitingText(count: suggestion.othersWaiting) { Text(others) }
            }
            .foregroundStyle(.secondaryText)
        }
    }

    /// Next to each other, and under each other at the accessibility sizes of the text. Each button is bordered, so a tap on one of them
    /// never counts for the row.
    private func buttons(for id: UUID, model: FriendsModel) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button {
                isAdopting = true
                Task {
                    await model.adoptTask(for: id, fromSuggestion: true)
                    isAdopting = false
                }
            } label: {
                Text("Als Aufgabe übernehmen").multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isAdopting)
            .accessibilityIdentifier(AccessibilityID.Friends.morningAdopt)
            Button { model.postpone(id) } label: {
                Text("Später").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(AccessibilityID.Friends.morningLater)
        }
    }
}
