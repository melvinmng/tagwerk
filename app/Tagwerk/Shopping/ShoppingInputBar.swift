import SwiftUI
import TagwerkCore

/// Texts and decisions of the shopping input bar, kept apart from the view so they can be tested.
@MainActor
enum ShoppingInput {
    /// Keep the source words alongside the items actually shown and submitted. A failed
    /// position refers to that batch, even when two chips have the same name and quantity.
    @MainActor
    struct Draft {
        private(set) var text: String
        let wasDictated: Bool
        let showsChips: Bool
        private(set) var batch: [(source: String, item: ParsedItem)]
        private var revision = UUID()

        init(_ text: String = "", wasDictated: Bool = false) {
            self.text = text
            self.wasDictated = wasDictated && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            batch = ShoppingInputParser.entries(text)
            showsChips = ShoppingInput.needsPreview(items: batch.map(\.item), wasDictated: wasDictated)
        }

        var items: [ParsedItem] { batch.map(\.item) }

        mutating func edit(_ value: String) {
            guard value != text else { return }
            self = Draft(value, wasDictated: wasDictated)
        }

        mutating func removeChip(at index: Int) {
            guard batch.indices.contains(index) else { return }
            revision = UUID()
            batch.remove(at: index)
            text = batch.map(\.source).joined(separator: ", ")
            if batch.isEmpty { self = Draft() }
        }

        /// A later edit owns the field, even when the user has retyped the same words.
        mutating func finish(_ submitted: Draft, report: ShoppingModel.AddReport) -> Int {
            guard revision == submitted.revision else { return 0 }
            let pending = report.failedIndices.map { submitted.batch[$0].source }
            self = Draft(pending.joined(separator: ", "), wasDictated: submitted.wasDictated)
            return pending.count
        }
    }

    /// Chips are shown for more than one recognized item or for dictated text; a single typed item is added directly.
    static func needsPreview(items: [ParsedItem], wasDictated: Bool) -> Bool {
        items.count > 1 || (wasDictated && !items.isEmpty)
    }

    /// One short line about what happened, e.g. "3 hinzugefügt · Eier steht schon drauf".
    static func feedback(_ report: ShoppingModel.AddReport, remainingCount: Int) -> String {
        var parts: [String] = []
        if !report.added.isEmpty { parts.append(String(localized: "\(report.added.count) hinzugefügt")) }
        parts.append(contentsOf: report.quantityChanges.map(\.feedback))
        let unchanged = report.unchanged
        if unchanged.count > 5 {
            parts.append(String(localized: "Schon auf der Liste: \(unchanged.count)"))
        } else if unchanged.count == 1 {
            parts.append(String(localized: "\(unchanged[0]) steht schon drauf"))
        } else if !unchanged.isEmpty {
            parts.append(String(localized: "\(unchanged.joined(separator: ", ")) stehen schon drauf"))
        }
        if report.reopened.count > 5 {
            parts.append(String(localized: "Wieder geöffnet: \(report.reopened.count)"))
        } else if !report.reopened.isEmpty {
            parts.append(String(localized: "\(report.reopened.joined(separator: ", ")) wieder geöffnet"))
        }
        if !report.failed.isEmpty, let message = report.errorMessage { parts.append(message) }
        if remainingCount > 0 { parts.append(String(localized: "\(remainingCount) im Entwurf")) }
        return parts.joined(separator: " · ")
    }

    /// VoiceOver text of the language mark: the language of the list and the one a tap switches to.
    static func chipLabel(_ language: VoiceLanguage) -> LocalizedStringKey {
        language == .german ? "Sprache der Einkaufsliste Deutsch, auf Englisch wechseln"
                            : "Sprache der Einkaufsliste Englisch, auf Deutsch wechseln"
    }

    static func chipTitle(_ item: ParsedItem) -> String {
        "＋ " + [item.quantity, item.name].compactMap { $0 }.joined(separator: " ")
    }

    /// VoiceOver text of a row: name, quantity and state.
    static func accessibilityLabel(_ item: ShoppingItem) -> String {
        let state = item.isCompleted ? String(localized: "erledigt") : String(localized: "nicht erledigt")
        return [item.name, item.quantity, state].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The field at the bottom of the shopping page: type or dictate one or several items.
/// Several items and dictated text are shown as chips first; nothing dictated is saved without a tap.
struct ShoppingInputBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    let model: ShoppingModel
    /// The line above the field: what was added, or the text of a write error.
    @Binding var notice: String?

    @State private var draft = ShoppingInput.Draft()
    @State private var voice: VoiceInputModel?
    @State private var isAdding = false
    @State private var processed = 0

    private var shoppingLanguage: VoiceLanguage { environment.settings.contentLanguages.shoppingLanguage() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isAdding {
                ProgressView(value: Double(processed), total: Double(draft.batch.count)) {
                    Text("\(processed) von \(draft.batch.count) Artikeln")
                }
            } else if let notice {
                Text(notice).font(.footnote).foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let voice { VoiceNoticeRow(voice: voice) }
            if draft.showsChips { chips.disabled(isAdding || voice?.isRecording == true) }
            if let voice, voice.isRecording {
                VoiceRecordingBar(voice: voice)
            } else {
                field
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
        .keepsKeyboardOnTap()
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { notice = nil }
        }
        .onAppear(perform: prepareVoice)
        .onDisappear { voice?.cancel() }
    }

    private var chips: some View {
        let items = draft.batch
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { index in
                    Button {
                        draft.removeChip(at: index)
                    } label: {
                        HStack(spacing: 6) {
                            Text(ShoppingInput.chipTitle(items[index].item))
                            Image(systemName: "xmark").font(.caption.weight(.semibold))
                                .foregroundStyle(.secondaryText).accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                        .minimumTapTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Entfernt den Artikel aus der Eingabe")
                }
            }
        }
    }

    private var field: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ZStack(alignment: .leading) {
                if draft.text.isEmpty {
                    let placeholder = typeSize.isAccessibilitySize ? String(localized: "Artikel")
                        : model.openItems.isEmpty && model.completedItems.isEmpty
                            ? String(localized: "z. B. 1 l Milch") : String(localized: "Artikel hinzufügen")
                    WrappingTextLabel(text: placeholder, color: UIColor(Color.secondaryText))
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                ShoppingTextField(text: Binding(get: { draft.text }, set: { draft.edit($0) }), submit: submit)
                    .fixedSize(horizontal: false, vertical: true)
                    .disabled(isAdding)
                    .accessibilityLabel("Artikel hinzufügen")
                    .frame(minHeight: 44)
            }
            HStack(spacing: 4) {
                // The language of the list is also the language of new items from recipes and the assistant, so the mark stays when
                // the microphone is off.
                LanguageChip(language: shoppingLanguage, style: .short, label: ShoppingInput.chipLabel(shoppingLanguage)) {
                    environment.settings.toggleShoppingLanguage()
                }
                if environment.settings.voiceInputEnabled, let voice {
                    VoiceMicrophoneButton(voice: voice, isEnabled: !isAdding,
                                          language: environment.settings.dictationLanguage(at: .shopping))
                }
                if stacked { Spacer(minLength: 0) }
                Button(action: submit) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .touchTargetLabel()
                }
                .buttonStyle(.plain)
                .foregroundStyle(draft.batch.isEmpty || isAdding ? Color.secondaryText : Color.accentColor)
                .disabled(draft.batch.isEmpty || isAdding)
                .accessibilityLabel("Hinzufügen")
                .accessibilityIdentifier("shopping.add")
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 44)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 22))
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private func prepareVoice() {
        guard voice == nil else { return }
        let model = VoiceInputFactory.make(environment, place: .shopping)
        model.readDraft = { draft.text }
        model.writeDraft = { spoken in draft = ShoppingInput.Draft(spoken, wasDictated: true) }
        // ↑ in the recording bar only fills the field: dictated items appear as chips and wait for a tap.
        model.onSend = model.writeDraft
        voice = model
    }

    private func submit() {
        guard !draft.batch.isEmpty, !isAdding else { return }
        AppTelemetry.client.record(.shoppingAdd)
        let submitted = draft
        processed = 0
        isAdding = true
        Task {
            let report = await model.add(submitted.items, progress: { processed = $0 })
            let remaining = draft.finish(submitted, report: report)
            let feedback = ShoppingInput.feedback(report, remainingCount: remaining)
            notice = feedback.isEmpty ? nil : feedback
            isAdding = false
        }
    }
}

/// Preserve line boundaries before the single-line field can flatten a paste. UIKit owns
/// paste permission, selection and undo. Pressing Return still submits the draft.
private struct ShoppingTextField: UIViewRepresentable {
    @Binding var text: String
    let submit: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .done
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.pasteDelegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.edit), for: .editingChanged)
        return field
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        // The bottom inset proposes the entire available height. Leave the list above it tappable.
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: max(44, uiView.intrinsicContentSize.height))
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        let coordinator = context.coordinator
        coordinator.allowsInput = isEnabled
        guard field.isEnabled != isEnabled else { return }
        // Disabling a focused field resigns first responder and asks SwiftUI for
        // its responder graph. Do that outside the current view update.
        if !isEnabled && field.isFirstResponder {
            DispatchQueue.main.async { [weak field, weak coordinator] in
                guard let field, let coordinator, !coordinator.allowsInput else { return }
                field.isEnabled = false
            }
        } else {
            field.isEnabled = isEnabled
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate, UITextPasteDelegate {
        var parent: ShoppingTextField
        var allowsInput = true
        init(_ parent: ShoppingTextField) { self.parent = parent }

        @objc func edit(_ field: UITextField) { parent.text = field.text ?? "" }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            allowsInput
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard allowsInput else { return false }
            parent.submit()
            return false
        }

        func textPasteConfigurationSupporting(_ supporting: any UITextPasteConfigurationSupporting,
                                              combineItemAttributedStrings strings: [NSAttributedString],
                                              for textRange: UITextRange) -> NSAttributedString {
            let lines = strings.flatMap { $0.string.split(whereSeparator: \.isNewline) }
            return NSAttributedString(string: lines.joined(separator: "; "))
        }
    }
}
