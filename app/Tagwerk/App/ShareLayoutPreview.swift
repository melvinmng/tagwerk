#if DEBUG && targetEnvironment(simulator)
import Observation
import SwiftUI
import TagwerkCore

/// Only the presentation crosses the target boundary. No provider, app group or inbox is used.
@MainActor
@Observable
private final class PreviewShare: SharePresentation {
    var state: SharePresentationState
    let payload: SharePayload?
    var thumbnail: UIImage? { nil }
    var fileNames: [String] { payload?.fileNames ?? [] }
    var target: ShareTarget = .task
    var title: String
    var closed = false

    init(page: UITestLayoutPage) {
        let item = page == .shareFiles
            ? SharePayload(kind: .file, title: "Meeting notes", fileNames: ["Discussion and follow-up – December.pdf"])
            : SharePayload(kind: .text, title: "Meeting agenda and next steps for the spring picnic with the whole team",
                           text: "Agenda and follow-up")
        title = item.title
        payload = page == .shareFailure ? nil : item
        state = page == .shareFailure ? .failed(String(localized: "Es gab nichts zum Sichern.")) : .ready
    }

    func load() async {}
    func save(confirmationDuration: Duration) async {
        if canSave { state = .saved(target) }
    }
    func cancel() { closed = true }
    func finish() { closed = true }
}

struct ShareLayoutPreview: View {
    @State private var content: PreviewShare
    @Environment(\.dismiss) private var dismiss

    init(page: UITestLayoutPage) {
        _content = State(initialValue: PreviewShare(page: page))
    }

    var body: some View {
        ShareView(model: content)
            .onChange(of: content.closed) { _, closed in if closed { dismiss() } }
    }
}
#endif
