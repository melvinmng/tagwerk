import ImageIO
import SwiftUI
import TagwerkCore

struct LearningMask: Identifiable {
    var rect: RecallOcclusion.Mask
    var front = ""
    var back = ""
    var id: UUID { rect.id }

    var hasAlternative: Bool {
        !front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct LearningMediaEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    let noteID: UUID
    @State private var selection: LearningImage?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            RecallContent { library in
                let lookup = RecallSources.Lookup(environment.recall.sources)
                if phase == .active, let selection, let image = lookup.image(selection) {
                    LearningMaskForm(image: image, selection: selection, decks: library.decks, failure: $failure)
                } else if phase == .active, selection == nil, let choices = try? lookup.images(in: noteID), !choices.isEmpty {
                    if choices.count == 1, let first = choices.first,
                       let value = try? lookup.selectImage(noteID: noteID, attachmentID: first.id),
                       let image = lookup.image(value) {
                        LearningMaskForm(image: image, selection: value, decks: library.decks, failure: $failure)
                    } else {
                        List {
                            Section("Choose a note image") {
                                ForEach(choices) { choice in
                                    LearningImageChoice(noteID: noteID, choice: choice) { value in
                                        guard RecallSources.Lookup(environment.recall.sources).image(value) != nil else {
                                            failure = recallMessage(RecallStore.Failure.sourceUnavailable)
                                            return
                                        }
                                        selection = value
                                    }
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No accessible image", systemImage: "photo.badge.exclamationmark")
                }
            }
            .navigationTitle("Image occlusion")
            .recallSheet(failure: $failure)
        }
    }
}

private struct LearningImageChoice: View {
    @Environment(AppEnvironment.self) private var environment
    let noteID: UUID
    let choice: RecallSources.Lookup.Choice
    let choose: (LearningImage) -> Void

    var body: some View {
        let lookup = RecallSources.Lookup(environment.recall.sources)
        if let value = try? lookup.selectImage(noteID: noteID, attachmentID: choice.id),
           let thumbnail = lookup.image(value, edge: 160) {
            Button { choose(value) } label: {
                HStack {
                    Image(uiImage: thumbnail).resizable().scaledToFit()
                        .frame(width: 64, height: 64).accessibilityHidden(true)
                    Text(verbatim: choice.name)
                }
            }
            .accessibilityIdentifier("learning.image")
        } else {
            Text("No accessible image").foregroundStyle(.secondaryText)
        }
    }
}

private struct LearningMaskForm: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    let selection: LearningImage
    let decks: [RecallDeck]
    @Binding var failure: String?
    @State private var deckID: UUID?
    @State private var addingDeck = false
    @State private var items: [LearningMask] = []
    @State private var activeID: UUID?
    @State private var hideAll = true
    @State private var revealed = false
    @State private var saved = false

    private var documentAvailable: Bool {
        guard let note = environment.recall.availableDocument(selection.source.id),
              let data = note.learningData else { return false }
        return !LearningDocument.needsReview(data, text: note.text)
    }

    private var masks: [RecallOcclusion.Mask] { items.map(\.rect) }

    var body: some View {
        Form {
            Section {
                LearningMaskedImage(image: image, masks: masks, target: activeID,
                                    hideAll: hideAll, revealed: revealed, select: select, draw: add)
                Button("Add mask without drawing") {
                    add(.init(left: 2_500, top: 2_500, right: 7_500, bottom: 5_000))
                }
                .accessibilityIdentifier("learning.addMask")
            } header: {
                Text("Masks: \(items.count)")
            } footer: {
                Text("Drag across the image or adjust the edges below. Each mask creates one card.")
            }

            if let activeID {
                Section {
                    Picker("Selected mask", selection: Binding(get: { activeID }, set: select)) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                            Text("Mask \(offset + 1)").tag(item.id)
                        }
                    }
                    Toggle("Preview answer", isOn: $revealed)
                    ForEach($items) { $item in
                        if item.id == activeID {
                            LearningMaskFields(item: $item)
                        }
                    }
                    Button("Remove mask", role: .destructive) {
                        items.removeAll { $0.id == activeID }
                        self.activeID = items.last?.id
                        revealed = false
                    }
                } footer: {
                    if !RecallOcclusion.accepts(masks) {
                        Text("Move overlapping masks apart.")
                    } else if !items.allSatisfy(\.hasAlternative) {
                        Text("Enter a question and answer for each mask so the card works without the image.")
                    }
                }
            }
            Section {
                Toggle("Hide all regions and test one at a time", isOn: $hideAll)
                if documentAvailable || !decks.isEmpty {
                    Picker("Deck", selection: $deckID) {
                        if documentAvailable { Text("In diesem Dokument").tag(nil as UUID?) }
                        if (deckID != nil || !documentAvailable) && !decks.contains(where: { $0.id == deckID }) {
                            Text("Choose a deck").tag(deckID)
                        }
                        ForEach(decks) { deck in
                            Text(verbatim: deck.name).tag(Optional(deck.id))
                        }
                    }
                }
                Button("Create deck") { addingDeck = true }
            }
        }
        .sheet(isPresented: $addingDeck) { RecallDeckEditor(deck: nil) { deckID = $0 } }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.save) {
                    guard !saved else { return }
                    do {
                        try environment.recall.saveMasks(items, on: selection, deckID: deckID, hideAll: hideAll)
                        saved = true
                        dismiss()
                    } catch { failure = recallMessage(error) }
                }
                .disabled(saved || !(deckID == nil && documentAvailable || decks.contains(where: { $0.id == deckID })) ||
                          !RecallOcclusion.accepts(masks) || !items.allSatisfy(\.hasAlternative))
                .accessibilityIdentifier("learning.saveMasks")
            }
        }
    }

    private func select(_ id: UUID) {
        activeID = id
        revealed = false
    }

    private func add(_ rect: RecallOcclusion.Mask) {
        items.append(LearningMask(rect: rect))
        select(rect.id)
    }
}

private struct LearningMaskFields: View {
    @Binding var item: LearningMask

    var body: some View {
        TextField("Question without the image", text: $item.front, axis: .vertical)
            .accessibilityIdentifier("learning.maskQuestion")
        TextField("Answer without the image", text: $item.back, axis: .vertical)
            .accessibilityIdentifier("learning.maskAnswer")
        LearningEdges(rect: $item.rect)
    }
}

struct LearningEdges: View {
    @Binding var rect: RecallOcclusion.Mask

    var body: some View {
        DisclosureGroup("Adjust edges") {
            edge("Left edge", $rect.left, 0...(rect.right - 1))
            edge("Right edge", $rect.right, (rect.left + 1)...RecallOcclusion.Mask.scale)
            edge("Top edge", $rect.top, 0...(rect.bottom - 1))
            edge("Bottom edge", $rect.bottom, (rect.top + 1)...RecallOcclusion.Mask.scale)
        }
    }

    private func edge(_ title: LocalizedStringKey, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Stepper {
            LabeledContent(title) {
                Text(Double(value.wrappedValue) / Double(RecallOcclusion.Mask.scale), format: .percent)
            }
        } onIncrement: {
            value.wrappedValue = min(range.upperBound, value.wrappedValue + 100)
        } onDecrement: {
            value.wrappedValue = max(range.lowerBound, value.wrappedValue - 100)
        }
    }
}

@MainActor
enum LearningImageInput {
    static func jpeg(_ data: Data) -> Data? {
        guard data.count <= NoteAttachmentStore.maximumFileBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: NoteAttachmentStore.maximumImageEdge
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: NoteAttachmentStore.imageQuality)
    }
}
