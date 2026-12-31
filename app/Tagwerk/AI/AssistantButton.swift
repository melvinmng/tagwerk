import SwiftUI

/// The same glass control for contextual chat and the separate notes consent flow.
struct AssistantControl: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "sparkles")
                .font(.body.weight(.semibold))
                .foregroundStyle(.assistantAccent)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Assistent")
    }
}

struct AssistantButton: View {
    @Environment(AppEnvironment.self) private var environment
    let context: () -> AssistantModel.Context

    var body: some View {
        AssistantControl {
            let destination = context()
            switch destination {
            case .planning, .tasks, .settings: AppTelemetry.client.record(.assistantOpen)
            case .capture, .task, .notes, .note, .goals: break
            }
            environment.assistant.open(context: destination)
        }
            .accessibilityHint("Öffnet ChatGPT mit dem Kontext dieses Bildschirms")
    }
}

/// The assistant button as the outermost trailing toolbar item, kept apart from other items (mockup AK2).
/// Put it last in the toolbar block so it ends up outermost.
struct AssistantToolbarItems: ToolbarContent {
    let context: () -> AssistantModel.Context

    var body: some ToolbarContent {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) { AssistantButton(context: context) }
            .sharedBackgroundVisibility(.hidden)
    }
}

extension View {
    /// For screens without other trailing items.
    func assistantToolbarButton(_ context: @escaping () -> AssistantModel.Context) -> some View {
        toolbar { AssistantToolbarItems(context: context) }
    }
}
