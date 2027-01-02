import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

/// A shared item as a note: text and link, pictures and files as attachments. The note is created when the user taps
/// "Sichern"; before that nothing is stored.
struct ShareNoteSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let item: ShareInboxItem
    let onFinished: () -> Void

    private enum Exit { case cancel, discard }

    @State private var draft: ShareNoteDraft
    @State private var pendingExit: Exit?
    @State private var remaining: [ShareInboxFile]
    @State private var pickingFolder = false
    @State private var folderUnavailable = false
    @State private var checkpointFailed = false
    @State private var saveFailed = false
    @State private var unavailable = false

    init(item: ShareInboxItem, onFinished: @escaping () -> Void) {
        self.item = item
        self.onFinished = onFinished
        _remaining = State(initialValue: item.files)
        _draft = State(initialValue: ShareNoteDraft(initialText: Self.initialText(for: item), importedNoteID: item.importedNoteID))
    }

    /// Title, text without the title line, and the link; the attachments are added when saving.
    static func initialText(for item: ShareInboxItem) -> String {
        if let mail = item.mail {
            // A mail has no text of its own in the item; the note gets the readable text and the link back.
            let sender = mail.senderName.map { String(localized: "Von: \($0)") }
            let link = mail.messageID.flatMap { MailLink.url(messageID: $0) }?.absoluteString
            return [item.title, sender, mail.bodyText, link].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        // Title and text never say the same twice: `noteParts` drops a title line the text starts with already.
        let parts = NewTaskPrefill.noteParts(title: item.title, text: item.text)
        guard let url = item.url else {
            return [parts.title, parts.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        // The link is a line of its own, "[Seitentitel](https://…)", instead of the raw address. When its text is the title
        // of the item already (a plain page share), the title line would only repeat it.
        let linkTitle = Self.linkTitle(for: item)
        let link = NewTaskPrefill.markdownLink(title: linkTitle, url: url)
        if linkTitle == item.title {
            // The title is the page title, which the link carries. With a selection the link is the first line (it makes the
            // title of the note) and the selection follows once; a page share without text is just the link.
            return [link, parts.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        return [parts.title, parts.body, link]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The text of the link: the title of the page if Safari told it. Otherwise the title of the item, but only when it is
    /// the page title that was shared as text (no text, or text equal to the title); a selection is no page title, then the
    /// host stands there (`nil`).
    static func linkTitle(for item: ShareInboxItem) -> String? {
        if let pageTitle = item.pageTitle, !pageTitle.isEmpty { return pageTitle }
        guard let text = item.text, !text.isEmpty else { return item.title }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == item.title ? item.title : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if case .draft(let folderID) = draft.destination {
                    Section {
                        folderChoice(folderID)
                        TextEditor(text: $draft.text)
                            .accessibilityLabel("Notiz")
                            .frame(minHeight: 160)
                            .keyboardDoneButton()
                    }
                } else if unavailable {
                    status("Die Notiz ist gesperrt oder nicht verfügbar. Prüfe sie vor dem nächsten Versuch.",
                           symbol: "lock.fill", tint: .orangeText)
                } else if saveFailed || checkpointFailed {
                    status("Speichern fehlgeschlagen. Bitte erneut versuchen.",
                           symbol: "exclamationmark.triangle.fill", tint: .orangeText)
                } else {
                    status("Notiz gesichert", symbol: "checkmark.circle.fill", tint: .greenText)
                }
                if draft.destination.isDraft, environment.modules.isEnabled(.recall), environment.modules.isEnabled(.notes) {
                    ForEach(remaining, id: \.relativePath) { file in
                        if let url = environment.shareInbox.url(for: file, in: item), LearningFileRequest(url) != nil {
                            NavigationLink {
                                LearningTransferView(initialFile: url)
                            } label: {
                                Label("Lernvorschau für \(file.name)", systemImage: "rectangle.stack")
                            }
                            .accessibilityIdentifier("learning.share.preview")
                        }
                    }
                }
                if !remaining.isEmpty {
                    Section {
                        ForEach(remaining, id: \.relativePath) { file in
                            HStack(alignment: .top, spacing: 12) {
                                let isImage = UTType(file.typeIdentifier)?.conforms(to: .image) == true
                                Image(systemName: isImage ? "photo" : "doc")
                                    .foregroundStyle(.tint)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    WrappingTextLabel(text: file.name)
                                    Text(file.byteCount.formatted(.byteCount(style: .file)))
                                        .font(.footnote).foregroundStyle(.secondaryText)
                                }
                            }
                            .groupedListRow()
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        if draft.destination.isDraft { Text("Anhänge").foregroundStyle(.secondaryText) }
                        else { Text("Fehlende Anhänge").foregroundStyle(.secondaryText) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft.destination.isDraft ? Text("Neue Notiz") : Text("Anhänge"))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if draft.destination.isDraft { SheetToolbarButton(.cancel) { requestExit(.cancel) } }
                    else { Button("Später") { dismiss() }.disabled(checkpointFailed || saveFailed) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if draft.destination.isDraft {
                        SheetToolbarButton(.save) { save() }
                            .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        Button("Erneut versuchen", systemImage: "arrow.clockwise") { save() }
                            .labelStyle(.iconOnly)
                            .accessibilityShowsLargeContentViewer()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Verwerfen", role: .destructive) { requestExit(.discard) }
                }
            }
        }
        .interactiveDismissDisabled(draft.hasChanges || checkpointFailed || saveFailed)
        .sheet(isPresented: $pickingFolder) {
            if case .draft(let folderID) = draft.destination {
                NoteFolderPickerSheet(store: environment.notes, title: "Ordner wählen", currentFolderID: folderID,
                                      filterFolders: ShareNoteDestination.allowedFolders) { id in
                    draft.destination = .draft(folderID: id)
                }
            }
        }
        .alert("Ordner nicht verfügbar", isPresented: $folderUnavailable) {
            Button("Ordner wählen") { pickingFolder = true }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Dein Entwurf bleibt erhalten. Wähle einen anderen Ordner.")
        }
        .alert("Notizentwurf verwerfen?", isPresented: confirmingExit, presenting: pendingExit) { exit in
            switch exit {
            case .cancel:
                Button("Änderungen verwerfen", role: .destructive) { performExit(exit) }
            case .discard:
                Button("Aus dem Eingang entfernen", role: .destructive) { performExit(exit) }
            }
            Button("Weiter bearbeiten", role: .cancel) {}
        } message: { exit in
            switch exit {
            case .cancel:
                Text("Deine Änderungen gehen verloren. Der geteilte Inhalt bleibt im Eingang.")
            case .discard:
                Text("Deine Änderungen gehen verloren. Der geteilte Inhalt wird mit allen Anhängen aus dem Eingang entfernt.")
            }
        }
    }

    private var confirmingExit: Binding<Bool> {
        Binding(get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } })
    }

    private func requestExit(_ exit: Exit) {
        if draft.hasChanges { pendingExit = exit }
        else { performExit(exit) }
    }

    private func performExit(_ exit: Exit) {
        if exit == .discard {
            environment.shareInbox.discard(item.id, undo: environment.undo)
        }
        dismiss()
    }

    private func folderChoice(_ folderID: UUID?) -> some View {
        let path = ShareNoteDestination.folderPath(for: folderID, in: environment.notes)
            ?? String(localized: "Ordner nicht verfügbar")
        return Button {
            pickingFolder = true
        } label: {
            FormChoiceLabel(title: String(localized: "Ordner"), value: path)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ordner")
        .accessibilityValue(path)
        .accessibilityHint("Öffnet die Auswahl mit Suche")
    }

    private func status(_ text: LocalizedStringResource, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
            WrappingTextLabel(text: String(localized: text), bold: true)
        }
    }

    private func save() {
        let store = environment.notes
        guard let note = draft.destination.prepareNote(text: draft.text, in: store, lock: environment.noteLock) else {
            if draft.destination.isDraft { folderUnavailable = true }
            else { unavailable = true }
            return
        }
        unavailable = false
        var body = note.text
        var failed: [ShareInboxFile] = []
        for file in remaining {
            guard let url = environment.shareInbox.url(for: file, in: item), let attachments = store.attachments else {
                failed.append(file)
                continue
            }
            do {
                let isImage = UTType(file.typeIdentifier)?.conforms(to: .image) == true
                if isImage, let data = try? Data(contentsOf: url) {
                    let record = try attachments.addImage(data: data, to: note.id)
                    body += "\n\n" + MarkdownText.reference(for: record.id, name: String(localized: "Bild"), isImage: true)
                } else {
                    let record = try attachments.addFile(at: url, to: note.id)
                    body += "\n\n" + MarkdownText.reference(for: record.id, name: record.fileName, isImage: false)
                }
            } catch {
                failed.append(file)
            }
        }
        store.updateText(note.id, text: body)
        remaining = failed
        let revision = store.revision
        store.save()
        saveFailed = store.revision == revision
        guard !saveFailed else { return }
        if failed.isEmpty {
            onFinished()
            dismiss()
        } else {
            do {
                try environment.shareInbox.retainFailedFiles(failed, for: item.id, noteID: note.id)
                checkpointFailed = false
            } catch {
                checkpointFailed = true
            }
        }
    }
}
