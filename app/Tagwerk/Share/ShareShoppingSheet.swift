import SwiftUI
import TagwerkCore

/// Shared text as shopping items: one item per line (commas and "und" also split), checked before anything is added.
struct ShareShoppingSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let item: ShareInboxItem
    let onFinished: () -> Void

    @State private var draft: ShareShoppingDraft

    init(item: ShareInboxItem, onFinished: @escaping () -> Void) {
        self.item = item
        self.onFinished = onFinished
        _draft = State(initialValue: ShareShoppingDraft(text: item.text ?? item.title))
    }

    private var hasList: Bool { environment.settings.shoppingListID != nil }

    var body: some View {
        let entries = ShoppingInputParser.entries(draft.text)
        let total = entries.count + draft.queued.count
        let batch = entries.prefix(ShoppingInputParser.maxItems)
        let remaining = entries.dropFirst(batch.count).map(\.source) + draft.queued
        NavigationStack {
            Form {
                Section {
                    if draft.processed > 0 {
                        Label("\(draft.processed) verarbeitet", systemImage: "checkmark.circle.fill").foregroundStyle(.greenText)
                    }
                    if let errorText = draft.errorText {
                        Text(errorText).foregroundStyle(.redText)
                    }
                    if !remaining.isEmpty {
                        Text("\(batch.count) von \(total) Artikeln").font(.headline)
                        ProgressView(value: Double(draft.processed), total: Double(draft.processed + total))
                            .accessibilityLabel("Verarbeitet")
                        DisclosureGroup("Danach im Entwurf · \(remaining.count)") {
                            ForEach(remaining.indices, id: \.self) { index in
                                Text(remaining[index])
                            }
                        }
                    }
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 120)
                        .keyboardDoneButton()
                    if draft.failedSave != nil {
                        Label("Speichern fehlgeschlagen. Bitte erneut versuchen.", systemImage: "exclamationmark.triangle")
                        if draft.failedSave == .checkpoint {
                            Button("Rest sichern") { _ = draft.save(.checkpoint, using: persistRemaining) }
                                .disabled(total == 0)
                        }
                    }
                    Button("Für später sichern") {
                        if draft.save(.forLater, using: persistRemaining) { dismiss() }
                    }
                    .disabled(total == 0)
                } header: {
                    Text("Artikel, einer pro Zeile").foregroundStyle(.secondaryText)
                } footer: {
                    if !hasList {
                        Text("Zum Hinzufügen von Artikeln richte unter Einstellungen › Einkaufsliste eine Liste ein.")
                            .foregroundStyle(.secondaryText)
                    }
                }
                if !batch.isEmpty {
                    Section {
                        ForEach(batch.indices, id: \.self) { index in
                            Text(ShoppingInput.chipTitle(batch[index].item))
                        }
                    } header: {
                        Text("Wird hinzugefügt").foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Einkauf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if draft.beginDismissal() { dismiss() }
                    }
                    .disabled(!draft.canDismiss)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if batch.isEmpty {
                            draft.revealQueuedLines()
                            return
                        }
                        guard let items = draft.beginAdding(hasList: hasList) else { return }
                        Task { await add(items) }
                    } label: {
                        if draft.isAdding { ProgressView() }
                        else if batch.isEmpty && !draft.queued.isEmpty { Text("Weiter") }
                        else if draft.errorText != nil { Text("Erneut versuchen") }
                        else if remaining.isEmpty { Text("Hinzufügen") }
                        else { Text("\(batch.count) hinzufügen") }
                    }
                    .disabled(batch.isEmpty ? draft.queued.isEmpty : !hasList)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Verwerfen", role: .destructive) {
                        guard draft.beginDismissal(discarding: true) else { return }
                        environment.shareInbox.discard(item.id, undo: environment.undo)
                        dismiss()
                    }
                }
            }
            .disabled(draft.isBusy)
        }
        .interactiveDismissDisabled(!draft.canDismiss)
    }

    private func persistRemaining(_ lines: [String]) throws {
        try environment.shareInbox.retainShoppingLines(lines, for: item.id)
    }

    private func add(_ items: [ParsedItem]) async {
        let report = await environment.shopping.add(items)
        if draft.completeAddition(failedIndices: report.failedIndices, errorMessage: report.errorMessage, using: persistRemaining) {
            onFinished()
            dismiss()
        }
    }
}
