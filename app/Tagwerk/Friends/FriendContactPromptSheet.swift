import SwiftUI

/// The question "Kontakt mit … festhalten?" after the task of a friend was ticked off, as a sheet over the tabs. The root view decides
/// when it may open (`offer`, once no other sheet is open) and keeps the target; this modifier presents it, hosts the capsule so that
/// "Rückgängig" of the tick stays within reach, and closes it when the question goes away (the tick was taken back, or it was answered).
struct FriendContactPromptSheet: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Binding var target: FriendContactPrompt?
    let offer: @MainActor (FriendContactPrompt) async -> Void

    func body(content: Content) -> some View {
        let prompt = environment.friends.contactPrompt
        content
            .sheet(item: $target, onDismiss: { environment.friends.dismissContactPrompt() }) { prompt in
                FriendContactSheet(friendID: prompt.friendID, today: environment.friends.today, prompt: prompt)
                    .undoCapsuleHost(.belowNavigation)
                    .modifier(UITestAppearance())
            }
            .onChange(of: prompt) { _, prompt in
                if prompt == nil { target = nil }
            }
            .task(id: prompt) {
                if let prompt { await offer(prompt) }
            }
    }
}
