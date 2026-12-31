import PhotosUI
import SwiftUI
import TagwerkCore

/// "Rezept hinzufügen": one sheet with its own navigation. First the input (text, photo, link or a note), and with the last
/// tap the purpose: "Zutaten auf die Einkaufsliste" shows the ingredients found, to select and put on the list, "Nur als Rezept
/// speichern" saves the recipe as a note (EK3b). Nothing is sent before one of these taps; the consent (once) is asked at that
/// tap, and only when the chosen source needs ChatGPT.
struct RecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    let model: ShoppingModel
    /// Called after the ingredients were added, with the line for the page's notice.
    let onFinished: (String) -> Void
    /// Shared content (plan P6) or a recipe note: the input starts with this link, text, photo or note.
    var start: RecipeStart?
    /// Offered by shared items: "Verwerfen" removes the item instead of only closing the sheet.
    var onDiscard: (() -> Void)?
    /// The sheet ends in two buttons, "Zutaten auf die Einkaufsliste" and "Nur als Rezept speichern". Without it only the
    /// first one is there and the recipe always goes to the shopping list.
    var offersSaveOnly = true

    @State private var result: RecipeResult?

    /// The recipe found, identifiable for the navigation.
    struct RecipeResult: Identifiable, Hashable {
        let id = UUID()
        let recipe: RecipeImporter.Result
        /// Asks ChatGPT about the recipe again while the sheet holds its source; `nil` for a recipe read on the device.
        var reviser: RecipeReviser? = nil
        /// The recipe came from a note of the user: it is not saved as a second recipe note.
        let fromNote: Bool
        /// The user chose "Nur als Rezept speichern": the result is saved as a note, the shopping list stays untouched.
        var savesOnly = false
        static func == (lhs: RecipeResult, rhs: RecipeResult) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Whether a recipe read with this button is only saved: the button exists and it is "Nur als Rezept speichern".
    static func savesOnly(offersSaveOnly: Bool, purpose: RecipePurpose) -> Bool {
        offersSaveOnly && purpose == .saveOnly
    }

    var body: some View {
        NavigationStack {
            RecipeInputView(purpose: .shopping, model: model, start: start,
                            choice: RecipeInputView.Choice(offersSaveOnly: offersSaveOnly)) { recipe, fromNote, purpose, reviser in
                result = RecipeResult(recipe: recipe, reviser: reviser, fromNote: fromNote,
                                      savesOnly: Self.savesOnly(offersSaveOnly: offersSaveOnly, purpose: purpose))
            }
            .navigationTitle("Rezept hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                if let onDiscard {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Verwerfen", role: .destructive) {
                            onDiscard()
                            dismiss()
                        }
                    }
                }
            }
            .navigationDestination(item: $result) { found in
                if found.savesOnly {
                    // The same confirmation as "Rezept mit ChatGPT anlegen"; the shopping list is not touched.
                    RecipeNoteSaveView(result: found.recipe, reviser: found.reviser, store: environment.notes) { _ in
                        onFinished(String(localized: "Das Rezept liegt als Notiz im Ordner „Rezepte“."))
                        dismiss()
                    } onDiscard: {
                        dismiss()
                    }
                } else {
                    RecipeResultView(result: found.recipe, reviser: found.reviser, fromNote: found.fromNote, model: model) { line in
                        onFinished(line)
                        dismiss()
                    } onClose: {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
        // A sheet does not take the forced text size of the UI test mode from the window; no effect outside that mode.
        .modifier(UITestAppearance())
    }
}

// MARK: Consent

/// The one-time consent before the first recipe is read by ChatGPT.
struct RecipeConsentView: View {
    let onAgree: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ConsentPage(title: "Rezepte mit ChatGPT",
                    agreeTitle: "Einverstanden",
                    onAgree: onAgree, onDecline: onDecline) {
            WrappingTextLabel(text: String(localized: "Um ein Rezept zu lesen oder zu übersetzen, sendet Tagwerk den Rezepttext oder die Fotos und die Namen deiner Kategorien an ChatGPT (OpenAI), über das Konto, mit dem du angemeldet bist."))
            DisclosurePoint("paperplane", "**Gesendet wird:** der Rezepttext oder die Fotos und die Kategorienamen, oder der Text einer Notiz, die du ausdrücklich als Quelle wählst. Bei einem Link nur der gelesene Text der Seite, nicht die Adresse. Beim Übersetzen der Text der einen Rezept-Notiz, ohne Anhänge.")
            DisclosurePoint("eye.slash", "**Nicht gesendet werden:** deine Einkaufsliste, Mengen auf der Liste, Aufgaben, Termine, andere Notizen, Daten aus Health. Eine Notiz mit Zutaten und Zubereitung liest Tagwerk auf dem iPhone, und private Notizen stehen nie zur Auswahl.")
            DisclosurePoint("hand.tap", "**Nur auf dein Tippen:** Ohne dein Tippen auf „Zutaten auf die Einkaufsliste“, „Nur als Rezept speichern“, „Rezept holen“ oder „Übersetzen“ sendet Tagwerk dafür nichts an ChatGPT. Auch ein Link wird erst dann geladen.")
            ConsentFollowUpPoint()
            WrappingTextLabel.footnote("Du kannst das in den Einstellungen unter „Einkaufsliste“ widerrufen.")
        }
    }
}

// MARK: Input

/// What a shared item or a recipe note puts into the input of the recipe sheet.
enum RecipeStart {
    case link(String)
    case text(String)
    /// Keep a missing page as nil so a partial import can be reported.
    case photos([URL?])
    /// A recipe note: "Zutaten auf die Einkaufsliste" in the note.
    case note(UUID)
}

/// What the recipe is read for.
enum RecipePurpose {
    /// "Rezept hinzufügen": the ingredients go on the shopping list.
    case shopping
    /// "Rezept mit ChatGPT anlegen": the recipe is only saved as a note; the shopping list is not touched.
    case saveOnly
}

/// Text, photo, link or note, and the button that reads the recipe. Both ways to a recipe (the shopping list and the recipe
/// note) read through this one view and `RecipeImporter.read`; only what follows the result differs.
///
/// Without `choice` there is one button for the fixed `purpose` ("Rezept holen" of "Rezept mit ChatGPT anlegen"). With it the
/// source comes first and the purpose is chosen by the last tap (EK3b): one button per purpose. The purpose of a read is the
/// one of the tapped button, also when the consent sheet comes in between.
struct RecipeInputView: View {
    @Environment(AppEnvironment.self) private var environment
    /// The fixed purpose without `choice`; with it the sources of the shopping list are offered.
    let purpose: RecipePurpose
    /// The shopping list, to mark the ingredients that are on it already; `nil` when the recipe is only saved.
    let model: ShoppingModel?
    var start: RecipeStart?
    var choice: Choice?
    /// Called with the recipe, whether it came from a note of the user, the purpose of the button that was tapped and what asks
    /// ChatGPT about the recipe again (`nil` for a recipe read on the device).
    let onResult: (RecipeImporter.Result, Bool, RecipePurpose, RecipeReviser?) -> Void

    /// The input ends in one button per purpose instead of one button.
    struct Choice {
        /// "Nur als Rezept speichern" next to "Zutaten auf die Einkaufsliste".
        var offersSaveOnly = true
    }

    init(purpose: RecipePurpose, model: ShoppingModel?, start: RecipeStart? = nil, choice: Choice? = nil,
         onResult: @escaping (RecipeImporter.Result, Bool, RecipePurpose, RecipeReviser?) -> Void) {
        self.purpose = purpose
        self.model = model
        self.start = start
        self.choice = choice
        self.onResult = onResult
        switch start {
        case .link(let text): _source = State(initialValue: .link); _linkText = State(initialValue: text)
        case .text(let text): _recipeText = State(initialValue: text)
        case .photos: _source = State(initialValue: .photo)
        case .note(let id): _source = State(initialValue: .note); _noteID = State(initialValue: id)
        case nil: break
        }
    }

    private enum Source: String, CaseIterable, Identifiable {
        case text, photo, link, note
        var id: String { rawValue }
    }

    @State private var source: Source = .text
    @State private var recipeText = ""
    @State private var linkText = ""
    @State private var photos: [RecipePhoto] = []
    @State private var photoUndoID: UUID?
    @State private var noteID: UUID?
    @State private var showsOtherNotes = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showsCamera = false
    @State private var showsConsent = false
    @State private var reading: Task<Void, Never>?
    @State private var readingID: UUID?
    @State private var errorText: String?
    /// The purpose of the button that started the read; the consent sheet and the read itself use it.
    @State private var requestedPurpose: RecipePurpose = .shopping

    private var sources: [Source] { choice != nil || purpose == .shopping ? Source.allCases : [.text, .photo, .link] }

    /// A shared item or recipe note already determines the source.
    private var hasPresetSource: Bool { !RecipeInputRules.showsSourceInput(hasStart: start != nil, hasChoice: choice != nil) }

    private var purposeButtons: [RecipeInputRules.PurposeButton] {
        RecipeInputRules.purposeButtons(offersSaveOnly: choice?.offersSaveOnly ?? false, sourceIsNote: source == .note,
                                        hasInput: canRead, isReading: reading != nil)
    }

    private var photosTooLarge: Bool {
        source == .photo && RecipePhotos.validate(byteCounts: photos.map { $0.jpeg.count }) == .tooLarge
    }

    private var canRead: Bool {
        switch source {
        case .text: !recipeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .photo: !photos.isEmpty && pickerItems.isEmpty && !photosTooLarge
        case .link: !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .note: selectedNoteText != nil
        }
    }

    /// The text of the chosen note, if it may be used at all (not private, not empty).
    private var selectedNoteText: String? {
        guard let noteID, let note = environment.notes.note(id: noteID),
              RecipeNoteSource.isOffered(note, store: environment.notes) else { return nil }
        return note.text
    }

    /// A structured recipe note is read on the device: no consent, no sign-in, nothing sent.
    private var readsLocally: Bool {
        source == .note && selectedNoteText.map { RecipeNote.parse($0) != nil } == true
    }

    var body: some View {
        Form {
            if hasPresetSource {
                presetSourceSection
            } else {
                Section {
                    AdaptiveSegments(title: "Quelle", selection: $source, options: sources) {
                        switch $0 {
                        case .text: Text("Text")
                        case .photo: Text("Foto")
                        case .link: Text("Link")
                        case .note: Text("Notiz")
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                switch source {
                case .text: textSection
                case .photo: photoSection
                case .link: linkSection
                case .note: RecipeNoteSection(store: environment.notes, selectedID: $noteID, showsOthers: $showsOtherNotes)
                }
            }
            if photosTooLarge {
                Section { Text(RecipeImporter.Failure.photosTooLarge.message).foregroundStyle(.redText) }
            } else if let errorText {
                Section { Text(errorText).foregroundStyle(.redText) }
            }
            readSection
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if reading != nil { readingOverlay }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            CameraPicker { image in
                showsCamera = false
                if let image, let photo = RecipePhoto(image: image) { add([photo]) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showsConsent) {
            RecipeConsentView {
                environment.settings.shoppingRecipeConsent = true
                showsConsent = false
                read(for: requestedPurpose)
            } onDecline: {
                showsConsent = false
            }
        }
        .sheet(isPresented: $showsOtherNotes) {
            RecipeOtherNotesSheet(store: environment.notes, selectedID: $noteID)
        }
        .task {
            guard case .photos(let urls)? = start, photos.isEmpty else { return }
            await loadPhotos(urls.map(RecipePhoto.Source.file))
        }
        .task(id: pickerItems) {
            guard !pickerItems.isEmpty else { return }
            await loadPhotos(pickerItems.map(RecipePhoto.Source.picker))
            guard !Task.isCancelled else { return }
            pickerItems = []
        }
        .undoCapsuleHost(.sheet)
        .onDisappear {
            if let photoUndoID { environment.undo.dismiss(photoUndoID) }
            cancel()
        }
    }

    /// The buttons that end the input: one per purpose, or the single "Rezept holen" of the fixed purpose. Both are greyed out
    /// until there is an input; the text of a button never changes.
    private var readSection: some View {
        Section {
            if choice != nil {
                VStack(spacing: 12) {
                    ForEach(purposeButtons) { button in
                        purposeButton(button)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } else {
                Button { tapRead(purpose) } label: {
                    Text("Rezept holen")
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .primaryFormAction()
                .disabled(!canRead || reading != nil)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        } footer: {
            // Without a line there is no footer at all: an empty stack would be an element without a description for VoiceOver.
            let hint = choice != nil && purposeButtons.contains(where: { $0.purpose == .saveOnly })
            let signIn = !readsLocally && !environment.ai.isSignedIn
            if hint || signIn {
                VStack(alignment: .leading, spacing: 6) {
                    if hint { Text("Beides legt auf Wunsch eine Notiz im Ordner „Rezepte“ an.").foregroundStyle(.secondaryText) }
                    if signIn { Text("Anmeldung unter Einstellungen › KI").foregroundStyle(.secondaryText) }
                }
            }
        }
    }

    @ViewBuilder private func purposeButton(_ button: RecipeInputRules.PurposeButton) -> some View {
        switch button.purpose {
        case .shopping:
            Button { tapRead(.shopping) } label: {
                Text("Zutaten auf die Einkaufsliste").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .primaryFormAction()
            .controlSize(.large)
            .disabled(!button.isEnabled)
            .accessibilityIdentifier(AccessibilityID.Shopping.recipeToList)
        case .saveOnly:
            Button { tapRead(.saveOnly) } label: {
                Text("Nur als Rezept speichern").fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .secondaryFormAction()
            .controlSize(.large)
            .disabled(!button.isEnabled)
            .accessibilityIdentifier(AccessibilityID.Shopping.recipeSaveOnly)
        }
    }

    /// Preview only content already on this device. A shared link is never fetched just to draw the sheet.
    private var presetSourceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: presetSourceSymbol)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: presetSourceText, style: .subheadline, bold: true)
                }
                if source == .text, !recipeText.isEmpty {
                    WrappingTextLabel(text: RecipeInputRules.sharedTextPreview(recipeText),
                                      identifier: AccessibilityID.Shopping.recipeExcerpt)
                        .privacySensitive()
                } else if source == .photo, photos.isEmpty, errorText == nil {
                    ProgressView("Wird geladen …")
                } else if source == .photo, !photos.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), alignment: .leading)], alignment: .leading) {
                        ForEach(photos) { photo in
                            Image(uiImage: photo.image).resizable().scaledToFill()
                                .frame(width: 68, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .privacySensitive()
                    .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var presetSourceSymbol: String {
        switch source {
        case .text: "text.alignleft"
        case .photo: "photo.on.rectangle"
        case .link: "link"
        case .note: "note.text"
        }
    }

    private var presetSourceText: String {
        switch source {
        case .text: String(localized: "Quelle: geteilter Text")
        case .photo: String(localized: "Quelle: Fotos (\(photos.count))")
        case .link:
            if let host = RecipeImporter.url(from: linkText)?.host { String(localized: "Quelle: Link, \(host)") } else { String(localized: "Quelle: Link") }
        case .note:
            if let noteID, let note = environment.notes.note(id: noteID) { String(localized: "Quelle: Notiz „\(NoteText.title(note.text))“") } else { String(localized: "Quelle: Notiz") }
        }
    }

    // MARK: Sources

    private var textSection: some View {
        let prompt = String(localized: "Zutatenliste oder ganzes Rezept einfügen")
        let overLimit = recipeText.trimmingCharacters(in: .whitespacesAndNewlines).count > RecipeText.maximumLength
        return Section {
            // Size the editing surface to the full prompt even when it wraps past the minimum height.
            WrappingTextLabel(text: prompt, color: UIColor(Color.secondaryText))
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
                .opacity(recipeText.isEmpty ? 1 : 0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .overlay {
                    TextEditor(text: $recipeText)
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("Rezepttext")
                        .accessibilityHint(prompt)
                        .keyboardDoneButton()
                }
        } header: {
            Text("Rezepttext")
                .foregroundStyle(.secondaryText)
        } footer: {
            if overLimit {
                Label {
                    WrappingTextLabel(text: String(localized: "Nur die ersten \(RecipeText.maximumLength) Zeichen werden gelesen."),
                                      style: .footnote, color: UIColor(Color.orangeText))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orangeText)
                        .accessibilityHidden(true)
                }
            } else {
                WrappingTextLabel(text: String(localized: "Bis zu \(RecipeText.maximumLength) Zeichen"), style: .footnote,
                                  color: UIColor(Color.secondaryText))
            }
        }
    }

    private func removePhotos(_ offsets: IndexSet) {
        guard let index = offsets.first else { return }
        errorText = nil
        photoUndoID = environment.undo.removeRows(offsets, from: $photos, limit: RecipePhotos.maximumCount,
                                                  title: String(localized: "Foto \(index + 1)"))
    }

    private var photoSection: some View {
        let count = photos.count
        let remainingSlots = RecipePhotos.remainingSlots(current: count)
        return Section {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                HStack(spacing: 12) {
                    Image(uiImage: photo.image).resizable().scaledToFill().frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                    Text("Foto \(index + 1)")
                    Spacer()
                    Button { removePhotos(IndexSet(integer: index)) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondaryText).minimumTapTarget()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Foto \(index + 1) entfernen")
                }
            }
            .onDelete(perform: removePhotos)
            if !pickerItems.isEmpty {
                ProgressView("Wird geladen …")
            } else if remainingSlots > 0 {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: remainingSlots,
                             selectionBehavior: .ordered, matching: .images) {
                    Label(count == 0 ? "Fotos auswählen" : "Weitere Fotos auswählen", systemImage: "photo.on.rectangle")
                }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showsCamera = true } label: { Label("Foto aufnehmen", systemImage: "camera") }
                }
                PasteButton(payloadType: RecipePhoto.self) { add($0) }
            }
        } header: {
            Text("Fotos des Rezepts")
                .foregroundStyle(.secondaryText)
        } footer: {
            if remainingSlots == 0 && !photosTooLarge {
                Text("Höchstens \(RecipePhotos.maximumCount) Fotos pro Rezept.").foregroundStyle(.secondaryText)
            } else if !photosTooLarge {
                Text("Zum Beispiel die Seiten aus einem Kochbuch oder mehrere Screenshots: bis zu \(RecipePhotos.maximumCount) Fotos, die zusammen als ein Rezept gelesen werden. Die Fotos werden verkleinert und nicht gespeichert.").foregroundStyle(.secondaryText)
            }
        }
    }

    private func loadPhotos(_ sources: [RecipePhoto.Source]) async {
        let pages = await RecipePhoto.load(sources)
        guard !Task.isCancelled else { return }
        add(pages)
        if pages.count < sources.count {
            errorText = String(localized: "Nicht alle Fotos konnten geladen werden. Prüfe die Auswahl.")
        }
    }

    /// Adds photos in order, up to the limit; the rest is dropped and the limit is named.
    private func add(_ pages: [RecipePhoto]) {
        let take = RecipePhotos.accepted(current: photos.count, incoming: pages.count)
        guard take > 0 else { return }
        if let photoUndoID { environment.undo.dismiss(photoUndoID) }
        errorText = nil
        photos.append(contentsOf: pages.prefix(take))
    }

    private var linkSection: some View {
        Section {
            TextField(form: "https://…", text: $linkText)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            PasteButton(payloadType: String.self) { strings in
                if let first = strings.first { linkText = first }
            }
        } header: {
            Text("Link zum Rezept")
                .foregroundStyle(.secondaryText)
        } footer: {
            if choice != nil {
                Text("Tagwerk lädt die Seite erst beim Tippen auf einen der Knöpfe und sendet nur den gelesenen Text, nicht die Adresse.").foregroundStyle(.secondaryText)
            } else {
                Text("Tagwerk lädt die Seite erst, wenn du „Rezept holen“ tippst, und sendet nur den gelesenen Text, nicht die Adresse.").foregroundStyle(.secondaryText)
            }
        }
    }

    private var readingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView("ChatGPT liest das Rezept …")
            Button("Abbrechen", action: cancel)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Reading

    /// The tap on the button: a source that needs ChatGPT asks for the consent first (once); a recipe note on the device
    /// needs none.
    private func tapRead(_ tapped: RecipePurpose) {
        guard reading == nil, canRead else { return }
        // The purpose is the one of this button, kept for the consent sheet: it decides what the request sends.
        requestedPurpose = tapped
        if !readsLocally, !environment.settings.shoppingRecipeConsent {
            showsConsent = true
            return
        }
        read(for: tapped)
    }

    private func read(for purpose: RecipePurpose) {
        guard reading == nil, let input = makeInput() else {
            if source == .link, reading == nil { errorText = RecipeImporter.Failure.linkUnreadable.message }
            return
        }
        guard readsLocally || environment.ai.isSignedIn else {
            errorText = RecipeImporter.Failure.signedOut.message
            return
        }
        errorText = nil
        let language = environment.settings.resolvedRecipeLanguage
        // Only the shopping list knows categories and open items; a recipe that is only saved sends neither. The list's own
        // language only matters when ingredients go onto the list, and only when it differs from the recipe's.
        let context = RecipeInputRules.requestContext(
            for: purpose, openItemKeys: Set((model?.openItems ?? []).map { ShoppingName.key($0.name) }),
            categoryNames: environment.shoppingCategories.categories().map(\.name),
            shoppingLanguage: environment.settings.contentLanguages.shoppingLanguageIfDifferent())
        let openKeys = context.openItemKeys, names = context.categoryNames, shoppingLanguage = context.shoppingLanguage
        let otherName = environment.shoppingCategories.otherName()
        let classifier = RecipeImporter.localClassifier(assignments: environment.shoppingCategories.assignments(),
                                                        categories: environment.shoppingCategories.categories())
        let fromNote = source == .note
        let id = UUID()
        readingID = id
        reading = Task {
            defer { if readingID == id { reading = nil } }
            do {
                if case .note(let sourceID, let text) = input, RecipeNote.parse(text) == nil,
                   !(await environment.notes.mayTransfer(sourceID, text: text)) {
                    errorText = NoteStore.transferDenied
                    return
                }
                let found = try await environment.recipeImporter.read(input, language: language, shoppingLanguage: shoppingLanguage,
                                                                      categoryNames: names, otherName: otherName,
                                                                      openItemKeys: openKeys, localClassifier: classifier)
                // A cancelled request must not show a late answer.
                guard !Task.isCancelled else { return }
                // The follow-up sends the source again while the sheet holds it (AN7b); a link sends the text read from the page.
                let importer = environment.recipeImporter
                var reviser: RecipeReviser?
                if !found.readLocally {
                    reviser = { current, pinned, focus, comment in
                        if case .note(let sourceID, let text) = input, !(await environment.notes.mayTransfer(sourceID, text: text)) {
                            throw RecipeImporter.Failure.consentMissing
                        }
                        return try await importer.revise(input, current: current, pinned: pinned, focus: focus, comment: comment, language: language,
                                                  shoppingLanguage: shoppingLanguage, categoryNames: names, otherName: otherName,
                                                  openItemKeys: openKeys)
                    }
                }
                onResult(found, fromNote, purpose, reviser)
            } catch let failure as RecipeImporter.Failure {
                if !Task.isCancelled { errorText = failure.message }
            } catch {
                // Cancelled by the user: nothing to report.
            }
        }
    }

    private func makeInput() -> RecipeImporter.Input? {
        switch source {
        case .text: return .text(recipeText)
        case .photo: return photos.isEmpty ? nil : .photos(photos.map(\.jpeg))
        case .link: return RecipeImporter.url(from: linkText).map { .link($0) }
        case .note: return noteID.flatMap { id in selectedNoteText.map { .note(id, text: $0) } }
        }
    }

    private func cancel() {
        reading?.cancel()
        reading = nil
        readingID = nil
    }
}

// MARK: Result

/// Both recipe previews undo the complete draft, including changes outside the ingredient rows.
extension PreviewFollowUpSection where Item == RecipeRow {
    init(draft: RecipeDraftModel, availability: FollowUpAvailability, place: DictationPlace, footer: LocalizedStringResource) {
        self.init(model: draft.followUp, availability: availability, place: place,
                  quickReplies: [String(localized: "Ohne Gewürze"), String(localized: "Mengen runden"), String(localized: "Fehlt etwas?")],
                  placeholder: "Zum Rezept etwas sagen …", footer: footer,
                  focusLabel: { String(localized: "Zu: \($0.candidate.listName)") },
                  onSend: { message in Task { await draft.send(message) } }, onUndo: draft.undo)
    }
}

/// The ingredients found: a checkmark per row. New items come first and start selected; items that are on the list already stand
/// in their own section, start unselected and say what checking them does (EK4b). At the top the question for how many servings
/// to buy; the amounts follow it, and each amount can be changed with a tap.
struct RecipeResultView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    let result: RecipeImporter.Result
    let fromNote: Bool
    let model: ShoppingModel
    let onAdded: (String) -> Void
    let onClose: () -> Void

    /// The rows with their marks, the checkmarks and the follow-up (plan ki-vorschlaege-anpassen, task D2).
    @State private var draft: RecipeDraftModel
    /// The row whose small sheet "Zutat" is open.
    @State private var editedRowID: UUID?
    /// "Rezept für": the servings the recipe is written for; `nil` when the recipe names none, then it has to be set.
    private var baseServings: Int? { draft.servings }
    /// "Ich koche für"; `nil` follows "Rezept für".
    @State private var cookingServings: Int?
    @State private var savesNote: Bool
    @State private var submission = RecipeSubmission.ready
    @AccessibilityFocusState private var summaryFocused: Bool
    /// Amounts the user typed instead of the scaled ones, by stable row id. They stay when the servings change afterwards.
    @State private var quantityOverrides: [UUID: String] = [:]
    /// The ingredient row whose amount the small field changes, and the text in it.
    @State private var quantityEditID: UUID?
    @State private var quantityDraft = ""

    init(result: RecipeImporter.Result, reviser: RecipeReviser? = nil, fromNote: Bool, model: ShoppingModel,
         onAdded: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.result = result
        self.fromNote = fromNote
        self.model = model
        self.onAdded = onAdded
        self.onClose = onClose
        _draft = State(initialValue: RecipeDraftModel(result: result, reviser: reviser))
        _savesNote = State(initialValue: Self.defaultSavesNote(fromNote: fromNote))
    }

    private var candidates: [RecipeImporter.Candidate] { draft.candidates }
    private var selected: [RecipeImporter.Candidate] { draft.selectedCandidates }
    private var target: Int? { Self.targetServings(base: baseServings, cooking: cookingServings) }
    private var locale: Locale { result.language.locale }
    /// The language the items go on the list in: the second language of the import, else the recipe's.
    private var listLocale: Locale { (result.shoppingLanguage ?? result.language).locale }

    // MARK: Servings

    static let servingsRange = RecipeImporter.servingsRange
    /// The number a stepper starts from when it has none yet.
    static let startServings = 4

    /// "Ich koche für": the number the user chose, otherwise the one of the recipe.
    static func targetServings(base: Int?, cooking: Int?) -> Int? { cooking ?? base }

    /// Whether "hinzufügen" is possible: at least one item is chosen, and the recipe's servings are known (the amounts cannot
    /// be scaled without them).
    static func canAdd(base: Int?, selectedCount: Int) -> Bool { base != nil && selectedCount > 0 }

    /// The candidates with their amounts for `target` servings of a recipe written for `base`. Names and ids stay (a name on
    /// the list is not put into the plural). Without a number for both, or with equal numbers, nothing changes; a free
    /// quantity that cannot be read stays as it is.
    static func scaled(candidates: [RecipeImporter.Candidate], base: Int?, target: Int?, locale: Locale) -> [RecipeImporter.Candidate] {
        guard let base, let target, base != target else { return candidates }
        return candidates.map { candidate in
            var scaled = candidate
            if let line = candidate.line {
                let changed = RecipeScaler.scale(line, from: base, to: target, adjustsName: false)
                scaled.line = changed
                scaled.quantity = RecipeImporter.quantityText(of: changed, locale: locale) ?? candidate.quantity
            } else {
                scaled.quantity = RecipeScaler.scale(candidate.quantity, from: base, to: target, locale: locale)
            }
            return scaled
        }
    }

    /// The amounts typed into the small field, after the ingredient of `old` was renamed to `new`: the typed amount follows the
    /// ingredient, whose id is its name.
    static func overrides(_ overrides: [String: String], renamingFrom old: String, to new: String) -> [String: String] {
        guard old != new, let typed = overrides[old] else { return overrides }
        var moved = overrides
        moved[old] = nil
        moved[new] = typed
        return moved
    }

    /// The candidates as they go on the list: scaled for the servings, with the amounts the user typed instead (a typed amount
    /// is free text: the amount in numbers and the unit of the shopping language are dropped, so it goes on the list as typed).
    static func effective(_ candidates: [RecipeImporter.Candidate], base: Int?, target: Int?, locale: Locale,
                          overrides: [String: String]) -> [RecipeImporter.Candidate] {
        scaled(candidates: candidates, base: base, target: target, locale: locale).map { candidate in
            applyOverride(overrides[candidate.id], to: candidate)
        }
    }

    static func effective(_ rows: [RecipeRow], base: Int?, target: Int?, locale: Locale,
                          overrides: [UUID: String]) -> [(RecipeRow, RecipeImporter.Candidate)] {
        let scaledCandidates = scaled(candidates: rows.map(\.candidate), base: base, target: target, locale: locale)
        return zip(rows, scaledCandidates).map { row, candidate in
            (row, applyOverride(overrides[row.id], to: candidate))
        }
    }

    private static func applyOverride(_ typed: String?, to candidate: RecipeImporter.Candidate) -> RecipeImporter.Candidate {
        guard let typed else { return candidate }
        var changed = candidate
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        changed.quantity = text.isEmpty ? nil : text
        changed.line = nil
        changed.shoppingUnit = nil
        return changed
    }

    // MARK: Items that are on the list

    /// The line under an item that is on the list already: what is there and what checking it does.
    static func existingLine(listed: ShoppingItem?, added: String?, locale: Locale) -> String {
        guard let listed else { return String(localized: "schon auf der Liste") }
        let current = listed.quantity
        let merge = ShoppingQuantity.merge(existing: current, added: added, hasLongNotes: listed.hasLongNotes, locale: locale)
        switch (merge, current) {
        case (.raise(let total), let current?): return String(localized: "auf der Liste: \(current) · anhaken erhöht auf \(total)")
        case (.raise(let total), nil): return String(localized: "auf der Liste: ohne Menge · anhaken setzt \(total)")
        case (.secondEntry, let current?): return String(localized: "auf der Liste: \(current) · anhaken legt einen zweiten Eintrag an")
        case (.secondEntry, nil): return String(localized: "auf der Liste: ohne Menge · anhaken legt einen zweiten Eintrag an")
        case (.keep, let current?): return String(localized: "auf der Liste: \(current) · bleibt unverändert")
        case (.keep, nil): return String(localized: "schon auf der Liste · bleibt unverändert")
        }
    }

    /// "Neu · 3" and "Schon auf der Liste · 1": the headers of the two sections.
    static func newHeader(count: Int) -> String { String(localized: "Neu · \(count)") }
    static func listedHeader(count: Int) -> String { String(localized: "Schon auf der Liste · \(count)") }

    /// "Portionen · 4 im Rezept": the header of the servings, which names the number the recipe is written for.
    static func servingsHeader(recipeServings: Int?) -> String {
        recipeServings.map { String(localized: "Portionen · \($0) im Rezept") } ?? String(localized: "Portionen")
    }

    // MARK: Recipe note

    /// Whether "Auch als Rezept-Notiz sichern" starts on: not for a recipe that came from a note.
    static func defaultSavesNote(fromNote: Bool) -> Bool { !fromNote }

    /// The recipe note "hinzufügen" saves along with the items; `nil` when the switch is off or the recipe came from a note
    /// already. It holds the confirmed recipe with its base servings.
    static func noteToSave(_ result: RecipeImporter.Result, fromNote: Bool, savesNote: Bool, servings: Int?) -> RecipeNote? {
        guard savesNote, !fromNote else { return nil }
        return RecipeNoteWriter.recipeNote(from: result, title: result.title, servings: servings)
    }

    /// Capture both outputs together before adding items asynchronously. Only the list uses scaled or typed amounts.
    static func addition(for draft: RecipeDraftModel, cookingServings: Int?, overrides: [UUID: String],
                         fromNote: Bool, savesNote: Bool) -> (items: [RecipeImporter.Candidate], note: RecipeNote?) {
        let recipe = draft.current
        let selected = draft.rows.filter { draft.isSelected($0.id) }
        let target = targetServings(base: recipe.servings, cooking: cookingServings)
        let items = effective(selected, base: recipe.servings, target: target, locale: recipe.language.locale, overrides: overrides)
        let note = noteToSave(recipe, fromNote: fromNote, savesNote: savesNote, servings: recipe.servings)
        return (items.map(\.1), note)
    }

    // MARK: Body

    var body: some View {
        Group {
            if case .review(let feedback) = submission {
                importReview(feedback)
            } else {
                selection.disabled(submission != .ready)
            }
        }
        .navigationTitle("Zutaten")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(submission != .ready)
    }

    private var selection: some View {
        let shown = Self.effective(draft.rows, base: baseServings, target: target, locale: locale,
                                   overrides: quantityOverrides)
        let fresh = shown.filter { !$0.1.alreadyOnList }
        let listed = shown.filter(\.1.alreadyOnList)
        return List {
            servingsSection
            if !fresh.isEmpty {
                Section {
                    ForEach(fresh, id: \.0.id) { row, candidate in self.row(row, candidate) }
                } header: {
                    Text(Self.newHeader(count: fresh.count))
                        .foregroundStyle(.secondaryText)
                } footer: {
                    if listed.isEmpty { categoryFooter }
                }
            }
            if !listed.isEmpty {
                Section {
                    ForEach(listed, id: \.0.id) { row, candidate in self.row(row, candidate) }
                } header: {
                    Text(Self.listedHeader(count: listed.count))
                        .foregroundStyle(.secondaryText)
                } footer: {
                    categoryFooter
                }
            }
            if draft.hasFollowUp { recipeFollowUp }
            if !fromNote {
                Section {
                    Toggle("Auch als Rezept-Notiz sichern", isOn: $savesNote)
                } footer: {
                    Text("Legt eine Notiz im Ordner „Rezepte“ an, mit den Zutaten in den Mengen des Rezepts.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .alert(quantityEditTitle, isPresented: Binding(get: { quantityEditID != nil }, set: { if !$0 { quantityEditID = nil } })) {
            TextField("Menge", text: $quantityDraft)
            Button("Übernehmen") {
                if let id = quantityEditID { quantityOverrides[id] = quantityDraft }
                quantityEditID = nil
            }
            Button("Abbrechen", role: .cancel) { quantityEditID = nil }
        }
        .sheet(item: Binding(get: { editedRowID.flatMap { id in draft.rows.first { $0.id == id } } }, set: { editedRowID = $0?.id })) { row in
            RecipeRowEditor(row: row, categories: categoryChoices) { edited in
                // Row identity is stable across renames, so overrides follow automatically.
                draft.edit(edited)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Verwerfen") {
                    guard submission == .ready else { return }
                    submission = .finished
                    onClose()
                }
                .disabled(submission != .ready)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: add) {
                Text(Self.addTitle(count: selected.count)).fontWeight(.semibold).frame(maxWidth: .infinity)
            }
            .primaryFormAction()
            .controlSize(.large)
            .disabled(!Self.canAdd(base: baseServings, selectedCount: selected.count))
            .padding()
            .background(.bar)
        }
    }

    /// One row for the servings when the recipe names them: "Ich koche für" with the recipe's number in the header. Without a
    /// number in the recipe there are two rows, because "Rezept für" has to be set first.
    private var servingsSection: some View {
        Section {
            if result.servings == nil {
                ValueStepper("Rezept für", value: $draft.servings, start: Self.startServings, in: Self.servingsRange)
            }
            ValueStepper("Ich koche für", value: Binding(get: { target }, set: { cookingServings = $0 }),
                         start: Self.startServings, in: Self.servingsRange)
        } header: {
            Text(Self.servingsHeader(recipeServings: result.servings))
                .foregroundStyle(.secondaryText)
        } footer: {
            if baseServings == nil {
                Text("Im Rezept steht keine Portionszahl.").foregroundStyle(.redText)
            }
        }
    }

    /// The names of the list's categories and the fixed section, for the small sheet of an ingredient.
    private var categoryChoices: [String] {
        environment.shoppingCategories.categories().map(\.name) + [environment.shoppingCategories.otherName()]
    }

    /// The input line below the ingredients: the source (while the sheet holds it), the ingredients with the changes of the
    /// user and the message go out; the shopping list and everything else stay on the device.
    private var recipeFollowUp: some View {
        PreviewFollowUpSection(
            draft: draft,
            availability: FollowUpAvailability.state(hasConsent: environment.settings.shoppingRecipeConsent,
                                                     isSignedIn: environment.ai.isSignedIn, isOffline: false),
            place: .shopping,
            footer: "Senden gibt das Rezept (Text, Fotos oder der gelesene Text der Seite), die Zutaten mit deinen Änderungen und deine Nachricht an ChatGPT. Deine Liste und Mengen darauf gehen nicht mit.")
    }

    @ViewBuilder private var categoryFooter: some View {
        if result.readLocally {
            Text("Die Kategorien kommen aus deiner Einkaufsliste.").foregroundStyle(.secondaryText)
            if result.keepsNoteLanguage, let noteLanguage = result.noteLanguage {
                Text("Die Zutaten stehen in der Sprache der Notiz (\(LanguageSettingsText.name(noteLanguage))). Neue Artikel aus dieser Notiz kommen so auf die Liste. Über „•••“ › „Artikel übersetzen …“ kannst du sie danach übersetzen.").foregroundStyle(.secondaryText)
            }
        } else {
            Text("Die Kategorien kommen von ChatGPT und lassen sich später in der Liste ändern.").foregroundStyle(.secondaryText)
        }
    }

    /// The row: a checkmark that chooses, the name with its second line (a tap on it opens the values of the ingredient, AN9a), the
    /// amount as a button of its own that opens the small field (EK4b) and, with the follow-up, a button to write about this one.
    private func row(_ row: RecipeRow, _ candidate: RecipeImporter.Candidate) -> some View {
        let isOn = draft.isSelected(row.id)
        let quantity = RecipeImporter.listItem(for: candidate, locale: listLocale).quantity
        let stacked = typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
        return layout {
            HStack(alignment: .top, spacing: 0) {
                Button { draft.toggle(row.id) } label: {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondaryText)
                        .minimumTapTarget()
                }
                .buttonStyle(.borderless)  // inside a list row, default buttons all fire together
                .accessibilityLabel(candidate.listName)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                Button { editedRowID = row.id } label: { rowText(candidate, mark: draft.followUp.mark(of: row.id)) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Öffnet die Werte der Zutat")
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 6) {
                Button {
                    quantityDraft = quantity ?? ""
                    quantityEditID = row.id
                } label: {
                    Text(quantity ?? String(localized: "Menge"))
                        .foregroundStyle(quantity == nil ? AnyShapeStyle(Color.secondaryText) : AnyShapeStyle(.tint))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Menge ändern, \(candidate.listName)"))
                .accessibilityValue(quantity ?? String(localized: "ohne Menge"))
                if draft.hasFollowUp {
                    Button("Mit ChatGPT zu dieser Zutat schreiben", systemImage: "sparkles") { draft.followUp.focus = row.id }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).minimumTapTarget()
                }
            }
            .padding(.leading, stacked ? 44 : 0)
        }
    }

    private func rowText(_ candidate: RecipeImporter.Candidate, mark: ProposalMark?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            WrappingTextLabel(text: candidate.listName, bold: true)
            if candidate.shoppingName != nil, candidate.shoppingName != candidate.name {
                Text("Rezept: \(candidate.name)").font(.footnote).foregroundStyle(Color.secondaryText)
            }
            // A fixed grey: the hierarchical `.secondary` takes the tint of the button around the row and fails the contrast audit.
            WrappingTextLabel(text: secondLine(candidate, quantity: RecipeImporter.listItem(for: candidate, locale: listLocale).quantity),
                              style: .subheadline, color: UIColor(Color.secondaryText))
            PreviewRowMark(mark: mark)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Under the name: the category, or for an item on the list what is there and what checking it does.
    private func secondLine(_ candidate: RecipeImporter.Candidate, quantity: String?) -> String {
        guard candidate.alreadyOnList else { return candidate.category }
        let listed = model.openItems.first { ShoppingName.key($0.name) == candidate.id }
        return Self.existingLine(listed: listed, added: quantity, locale: listLocale)
    }

    private var quantityEditTitle: String {
        let name = draft.rows.first { $0.id == quantityEditID }?.candidate.listName ?? ""
        return String(localized: "Menge von \(name)")
    }

    static func addTitle(count: Int) -> String {
        String(localized: "\(count) Artikel hinzufügen")
    }

    private func add() {
        guard Self.canAdd(base: baseServings, selectedCount: selected.count), submission.begin() else { return }
        let (chosen, note) = Self.addition(for: draft, cookingServings: cookingServings, overrides: quantityOverrides,
                                           fromNote: fromNote, savesNote: savesNote)
        Task {
            let report = await RecipeImporter.apply(chosen, model: model, categories: environment.shoppingCategories, locale: listLocale)
            let finished = submission.complete(report) {
                guard let note else { return false }
                return RecipeNoteWriter.save(note, language: result.language, store: environment.notes) != nil
            }
            if let finished { onAdded(finished.notice) }
        }
    }

    private func importReview(_ feedback: RecipeSubmission.Feedback) -> some View {
        List {
            Section {
                WrappingTextLabel(text: feedback.summary, style: .headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($summaryFocused)
                WrappingTextLabel(text: feedback.reason, color: UIColor(Color.redText))
                if let note = feedback.note { WrappingTextLabel(text: note) }
            }
            Section {
                ForEach(feedback.failed.indices, id: \.self) { index in
                    WrappingTextLabel(text: feedback.failed[index])
                }
            } header: {
                Text("Nicht übernommene Zutaten").foregroundStyle(.secondaryText)
            }
        }
        .onAppear { summaryFocused = true }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.done) {
                    guard let finished = submission.acknowledge() else { return }
                    // Closing without a single write must not consume a shared recipe.
                    if finished.didSave { onAdded(finished.notice) } else { onClose() }
                }
            }
        }
    }
}

/// A submission owns both writes. Reviewing or acknowledging a failure can never start another import.
enum RecipeSubmission: Equatable {
    case ready, adding, review(Feedback), finished

    struct Feedback: Equatable {
        let report: ShoppingModel.AddReport
        let note: String?

        var failed: [String] { report.failed }
        private var count: Int { report.added.count + report.reopened.count + report.raised.count }
        var didSave: Bool { count > 0 || note != nil }

        var summary: String {
            if failed.isEmpty { return String(localized: "\(count) Artikel aus dem Rezept hinzugefügt.") }
            if count == 0 { return String(localized: "Keine Zutat wurde übernommen.") }
            return String(localized: "\(count) übernommen, \(failed.count) fehlgeschlagen.")
        }

        var reason: String {
            if let message = report.errorMessage, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return message
            }
            return String(localized: "Ein Artikel ließ sich nicht schreiben.")
        }

        var notice: String {
            let line = count == 0 && !failed.isEmpty ? reason : summary
            return [line, note].compactMap { $0 }.joined(separator: " ")
        }
    }

    mutating func begin() -> Bool {
        guard self == .ready else { return false }
        self = .adding
        return true
    }

    mutating func complete(_ report: ShoppingModel.AddReport, saveNote: () -> Bool) -> Feedback? {
        guard self == .adding else { return nil }
        let note = saveNote() ? String(localized: "Das Rezept liegt als Notiz im Ordner „Rezepte“.") : nil
        let feedback = Feedback(report: report, note: note)
        if !feedback.failed.isEmpty {
            self = .review(feedback)
            return nil
        }
        self = .finished
        return feedback
    }

    mutating func acknowledge() -> Feedback? {
        guard case .review(let feedback) = self else { return nil }
        self = .finished
        return feedback
    }
}
