import SwiftUI
import TagwerkCore

/// Shared text as shopping items: one item per line (commas and "und" also split), checked before anything is added.
struct ShareShoppingSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let item: ShareInboxItem
    let onFinished: () -> Void

    @State private var checkpointFailed = false
    @State private var processed = 0
    @State private var queued: [String] = []
    @State private var text: String
    @State private var isAdding = false
    @State private var errorText: String?

    init(item: ShareInboxItem, onFinished: @escaping () -> Void) {
        self.item = item
        self.onFinished = onFinished
        _text = State(initialValue: item.text ?? item.title)
    }

    private var hasList: Bool { environment.settings.shoppingListID != nil }

    var body: some View {
        let entries = ShoppingInputParser.entries(text)
        let batch = entries.prefix(ShoppingInputParser.maxItems)
        let remaining = entries.dropFirst(batch.count).map(\.source) + queued
        NavigationStack {
            Form {
                Section {
                    if checkpointFailed {
                        Label("Speichern fehlgeschlagen. Bitte erneut versuchen.", systemImage: "exclamationmark.triangle")
                        Button("Rest sichern") { persistRemaining(entries.map(\.source) + queued) }
                    }
                    if processed > 0 {
                        Label("\(processed) verarbeitet", systemImage: "checkmark.circle.fill").foregroundStyle(.greenText)
                    }
                    if let errorText {
                        Text(errorText).foregroundStyle(.redText)
                    }
                    if !remaining.isEmpty {
                        Text("\(batch.count) von \(entries.count + queued.count) Artikeln").font(.headline)
                        ProgressView(value: Double(processed), total: Double(processed + entries.count + queued.count))
                            .accessibilityLabel("Verarbeitet")
                        DisclosureGroup("Danach im Entwurf · \(remaining.count)") {
                            ForEach(remaining.indices, id: \.self) { index in
                                Text(remaining[index])
                            }
                        }
                    }
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .keyboardDoneButton()
                } header: {
                    Text("Artikel, einer pro Zeile").foregroundStyle(.secondaryText)
                } footer: {
                    if !hasList {
                        Text("Richte zuerst unter Einstellungen › Einkaufsliste eine Liste ein.")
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
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() }.disabled(checkpointFailed) }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        guard !isAdding else { return }
                        if batch.isEmpty {
                            text = queued.joined(separator: "\n")
                            queued = []
                            errorText = nil
                            return
                        }
                        isAdding = true
                        Task { await add(entries) }
                    } label: {
                        if isAdding { ProgressView() }
                        else if batch.isEmpty && !queued.isEmpty { Text("Weiter") }
                        else if errorText != nil { Text("Erneut versuchen") }
                        else if remaining.isEmpty { Text("Hinzufügen") }
                        else { Text("\(batch.count) hinzufügen") }
                    }
                    .disabled(!hasList || (batch.isEmpty && queued.isEmpty))
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Verwerfen", role: .destructive) {
                        environment.shareInbox.discard(item.id, undo: environment.undo)
                        dismiss()
                    }
                }
            }
            .disabled(isAdding)
        }
        .interactiveDismissDisabled(isAdding || checkpointFailed)
    }

    private func persistRemaining(_ lines: [String]) {
        do {
            try environment.shareInbox.retainShoppingLines(lines, for: item.id)
            checkpointFailed = false
        } catch {
            checkpointFailed = true
        }
    }

    private func add(_ entries: [(source: String, item: ParsedItem)]) async {
        defer { isAdding = false }
        let batch = entries.prefix(ShoppingInputParser.maxItems)
        let report = await environment.shopping.add(batch.map(\.item))
        let failed = report.failedIndices.map { batch[$0].source }
        processed += batch.count - failed.count
        let remaining = entries.dropFirst(batch.count).map(\.source) + queued
        queued = failed.isEmpty ? [] : remaining
        let pending = failed.isEmpty ? remaining : failed
        if pending.isEmpty {
            onFinished()
            dismiss()
        } else {
            text = pending.joined(separator: "\n")
            errorText = report.errorMessage
            persistRemaining(pending + queued)
        }
    }
}
