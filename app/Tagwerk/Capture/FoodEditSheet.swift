import PhotosUI
import SwiftUI
import TagwerkCore

/// Creates or edits an entry of "Meine Lebensmittel": name, the amount the values refer to, energy, macros and the further
/// nutrients. An empty field is unknown, never 0. Values from a third-party source (Open Food Facts) arrive prefilled; changing
/// them turns the entry into a typed one (`FoodValue.afterEditing(from:)`).
struct FoodEditSheet: View {
    /// What the sheet starts with: an existing food, a prefilled draft (taken over from an item or a product) or nothing.
    struct Seed: Identifiable {
        let id = UUID()
        var food: FoodValue?
        var suggestedName = ""
        /// The energy of a prefilled draft is unknown (a product without an energy value): the field starts empty.
        var energyUnknown = false
        /// A saved food that is edited; `false` for a new entry, also when it starts from a draft.
        var isExisting = false
        var storedOriginal: FoodValue? { isExisting ? food : nil }
        /// "Etikett fotografieren" in the list opens the sheet with the camera.
        var startsWithLabelPhoto = false
    }

    let seed: Seed
    /// Called after a food was saved or deleted, with that food.
    let onChanged: (FoodValue) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var draft: FoodEditDraft
    @State private var showsDiscardConfirmation = false
    @State private var confirmsDelete = false
    @State private var showsSaveError = false
    @State private var showsDeleteError = false
    @State private var showsConflict = false
    @State private var didSave = false
    // Reading a nutrition label (decision LM3b).
    @State private var showsCamera = false
    @State private var showsConsent = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pendingJPEG: Data?
    /// The photo the camera returned; it is read after the camera has closed.
    @State private var capturedImage: UIImage?
    @State private var showsReplacementAlert = false
    @State private var readTask: Task<Void, Never>?
    @State private var labelError: String?
    @State private var startedWithCamera = false

    /// The fields start with the values of the seed. A `DecimalField` reads its value once when it appears, so they are set before
    /// the first render and not in `onAppear`.
    init(seed: Seed, onChanged: @escaping (FoodValue) -> Void) {
        self.seed = seed
        self.onChanged = onChanged
        let fields = FoodEditDraft.Fields(food: seed.food, suggestedName: seed.suggestedName, energyUnknown: seed.energyUnknown)
        _draft = State(initialValue: FoodEditDraft(fields: fields))
    }

    private var original: FoodValue? { seed.food }

    /// The values of the fields. A `DecimalField` shows one decimal place, but a field the user did not touch holds the exact value.
    private var typed: FoodValue {
        let fields = draft.fields
        var food = original ?? FoodValue(id: seed.id, name: "", reference: .per100g, kcal: 0)
        food.name = fields.name.trimmingCharacters(in: .whitespacesAndNewlines)
        food.reference = fields.reference
        food.kcal = fields.kcal.flatMap { $0.isFinite ? $0 : nil } ?? 0
        food.protein = fields.protein.flatMap { $0.isFinite ? $0 : nil }
        food.carbs = fields.carbs.flatMap { $0.isFinite ? $0 : nil }
        food.fat = fields.fat.flatMap { $0.isFinite ? $0 : nil }
        food.nutrients = fields.nutrients
        return food
    }

    private var canSave: Bool {
        !draft.fields.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.fields.kcal?.isFinite == true
    }

    /// A scan can finish while another dialog is open. Keep its proposal until the editor is available again.
    private var canPromptForReplacement: Bool {
        draft.pendingReading != nil && !showsDiscardConfirmation && !confirmsDelete && !showsSaveError
            && !showsDeleteError && !showsConflict
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $draft.fields.name)
                        .accessibilityIdentifier(AccessibilityID.Food.nameField)
                    Picker("Werte", selection: $draft.fields.referenceKind) {
                        ForEach(FoodEditDraft.ReferenceKind.allCases) { Text($0.title).tag($0) }
                    }
                    if draft.fields.referenceKind == .perPiece {
                        NutritionValueRow(title: Text("Gewicht je Stück"), unit: "g",
                                          value: $draft.fields.pieceGrams, revision: draft.fieldRevision)
                    }
                } footer: {
                    Text("Die Werte unten gelten für diese Menge. Beim Erfassen gibst du Gramm, Milliliter oder Stück ein.")
                        .foregroundStyle(.secondaryText)
                }

                labelSection

                Section {
                    if draft.readFromLabel {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Mit der Verpackung abgleichen", systemImage: "text.viewfinder").font(.headline)
                            Text(draft.fields.referenceKind.title).font(.subheadline)
                            Text("Ein Strich bedeutet unbekannt, nicht 0.").font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                    row("Kalorien", "kcal", $draft.fields.kcal)
                    row("Eiweiß", "g", $draft.fields.protein)
                    row("Kohlenhydrate", "g", $draft.fields.carbs)
                    row("Fett", "g", $draft.fields.fat)
                    DisclosureGroup(isExpanded: $draft.showsFurtherNutrients) {
                        ForEach(Nutrient.allCases, id: \.self) { nutrient in
                            NutritionValueRow(
                                title: Text(verbatim: nutrient.displayName), unit: "g",
                                value: Binding(
                                    get: { draft.fields.nutrients[nutrient] },
                                    set: { draft.fields.nutrients[nutrient] = $0.map { max(0, $0) } }
                                ),
                                revision: draft.fieldRevision
                            )
                        }
                    } label: {
                        HStack {
                            Text("Weitere Nährwerte")
                            Spacer()
                            Text("\(Nutrient.allCases.filter { draft.fields.nutrients[$0] != nil }.count) von \(Nutrient.allCases.count)")
                                .foregroundStyle(.secondaryText).monospacedDigit()
                        }
                    }
                } header: {
                    Text("Werte").foregroundStyle(.secondaryText)
                } footer: {
                    if !draft.readFromLabel {
                        Text("Nur Kalorien sind nötig. Ein leeres Feld ist unbekannt, nicht 0, und wird nicht nach Health geschrieben.")
                            .foregroundStyle(.secondaryText)
                    }
                }

                if let note = original?.sourceNote {
                    Section {
                        Text(note).font(.footnote).foregroundStyle(.secondaryText)
                    }
                }

                if seed.isExisting {
                    Section {
                        Button("Lebensmittel löschen", role: .destructive) { confirmsDelete = true }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(seed.isExisting ? "Lebensmittel" : "Neues Lebensmittel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if draft.hasChanges {
                            showsDiscardConfirmation = true
                        } else {
                            close()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) { save() }
                        .disabled(!canSave || didSave)
                        .accessibilityIdentifier(AccessibilityID.Food.saveButton)
                }
            }
            .sheet(isPresented: $showsConsent) {
                MealConsentSheet(purpose: .label) {
                    environment.settings.mealEstimationConsent = true
                    showsConsent = false
                    startReading()
                } onDecline: {
                    showsConsent = false
                    stopReading()
                }
            }
            .fullScreenCover(isPresented: $showsCamera, onDismiss: {
                // The photo is handled once the camera is gone: closing a cover and presenting the consent sheet in the same
                // update drops the sheet.
                guard let image = capturedImage else { return }
                capturedImage = nil
                beginScan()
                process(image)
            }) {
                CameraPicker { image in
                    capturedImage = image
                    showsCamera = false
                }
                .ignoresSafeArea()
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                pickerItem = nil
                loadPhoto(item)
            }
            .onAppear {
                // "Etikett fotografieren" in the list opens the camera at once (once, and only where there is one).
                guard seed.startsWithLabelPhoto, !startedWithCamera else { return }
                startedWithCamera = true
                if UIImagePickerController.isSourceTypeAvailable(.camera), environment.ai.isSignedIn { showsCamera = true }
            }
            .onDisappear { stopReading() }
            .onChange(of: canPromptForReplacement) { _, show in showsReplacementAlert = show }
            .alert("Lebensmittel konnte nicht gesichert werden.", isPresented: $showsSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Deine Eingaben bleiben erhalten. Tippe erneut auf „Sichern“.")
            }
            .alert("Lebensmittel konnte nicht gelöscht werden.", isPresented: $showsDeleteError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Versuche erneut, das Lebensmittel zu löschen.")
            }
            .alert("Lebensmittel wurde inzwischen geändert oder gelöscht.", isPresented: $showsConflict) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Deine Eingaben bleiben im Formular erhalten. Kopiere wichtige Werte, bevor du das Formular schließt und die Liste prüfst.")
            }
            .alert("Werte vom Etikett übernehmen?", isPresented: $showsReplacementAlert) {
                Button("Werte ersetzen", role: .destructive) { draft.confirmReplacement() }
                Button("Eingaben behalten", role: .cancel) { draft.cancelScan() }
            } message: {
                Text("Seit Scanbeginn hast du Eingaben geändert. Beim Übernehmen werden die Bezugsmenge und alle Nährwerte ersetzt. Ein eingegebener Name bleibt erhalten.")
            }
            .confirmationDialog("Lebensmittel löschen?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    guard let food = seed.storedOriginal, !didSave else { return }
                    let result = environment.foods.delete(food, undo: environment.undo) { onChanged(food) }
                    switch result {
                    case .success:
                        didSave = true
                        onChanged(food)
                        close()
                    case .conflict: showsConflict = true
                    case .failed: showsDeleteError = true
                    }
                }
            } message: {
                Text("Bereits erfasste Mahlzeiten ändern sich nicht.")
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(draft.hasChanges)
        .alert("Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
            Button("Weiterbearbeiten", role: .cancel) {}
            Button("Verwerfen", role: .destructive) { close() }
        }
    }

    private func row(_ title: LocalizedStringKey, _ unit: String, _ value: Binding<Double?>) -> some View {
        NutritionValueRow(title: Text(title), unit: unit, value: value, revision: draft.fieldRevision)
    }

    // MARK: Result of the fields

    /// `typed` is what the fields hold. A number field shows one decimal place but keeps the full value of a field the user did not
    /// touch (239.006 kcal is shown as 239,0 and stays 239.006), so opening a food and saving it without a change neither rounds its
    /// values nor, for a product of Open Food Facts, counts as a change of the third-party values.
    static func resolved(typed: FoodValue, against original: FoodValue?) -> FoodValue {
        guard let original else { return typed }
        return typed.afterEditing(from: original)
    }

    // MARK: Label photo

    /// The user can keep editing while the photo is being loaded and read.
    @ViewBuilder
    private var labelSection: some View {
        if environment.ai.isSignedIn {
            Section {
                if draft.scanID != nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Lese Etikett …").foregroundStyle(.secondaryText)
                        Spacer()
                        Button("Stopp") { stopReading() }
                            .buttonStyle(.borderless)
                    }
                } else {
                    if let labelError {
                        Text(labelError).foregroundStyle(.orangeText).font(.subheadline)
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("Etikett fotografieren", systemImage: "camera") { showsCamera = true }
                            .accessibilityIdentifier(AccessibilityID.Food.labelCamera)
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Foto vom Etikett auswählen", systemImage: "photo")
                    }
                }
            } footer: {
                Text("Das Foto wird verkleinert und ohne Ortsangabe an ChatGPT gesendet und nicht in Tagwerk gespeichert. Die gelesenen Werte füllen die Felder; gesichert wird erst, wenn du auf „Sichern“ tippst.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    @discardableResult
    private func beginScan() -> UUID {
        stopReading()
        labelError = nil
        return draft.beginScan()
    }

    private func stopReading() {
        readTask?.cancel()
        readTask = nil
        pendingJPEG = nil
        showsReplacementAlert = false
        draft.cancelScan()
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        let id = beginScan()
        readTask = Task {
            guard !Task.isCancelled else { return }
            let data = try? await item.loadTransferable(type: Data.self)
            guard !Task.isCancelled, draft.scanID == id else { return }
            guard let data, let image = UIImage(data: data) else {
                stopReading()
                labelError = LabelReader.Failure.failed.message
                return
            }
            process(image)
        }
    }

    private func process(_ image: UIImage) {
        guard let jpeg = ImageDownscaler.jpeg(from: image) else {
            stopReading()
            labelError = LabelReader.Failure.failed.message
            return
        }
        pendingJPEG = jpeg
        if environment.settings.mealEstimationConsent {
            startReading()
        } else {
            showsConsent = true
        }
    }

    private func startReading() {
        guard let jpeg = pendingJPEG, let id = draft.scanID else { return }
        pendingJPEG = nil
        readTask = Task {
            do {
                try Task.checkCancellation()
                let reading = try await environment.labelReader.read(jpeg: jpeg)
                guard !Task.isCancelled, draft.scanID == id else { return }
                readTask = nil
                draft.receive(reading, for: id)
            } catch {
                guard !Task.isCancelled, draft.scanID == id else { return }
                stopReading()
                if !(error is CancellationError) {
                    labelError = (error as? LabelReader.Failure ?? .failed).message
                }
            }
        }
    }

    private func close() {
        stopReading()
        dismiss()
    }

    private func save() {
        guard !didSave else { return }
        var food = Self.resolved(typed: typed, against: original)
        if draft.readFromLabel {
            // Values read from a photo and confirmed by the user are the user's own table values, not those of a third party.
            food.origin = .label
            food.sourceNote = nil
        }
        switch environment.foods.save(food, replacing: seed.storedOriginal) {
        case .success:
            didSave = true
            onChanged(food)
            close()
        case .conflict: showsConflict = true
        case .failed: showsSaveError = true
        }
    }
}

private extension FoodEditDraft.ReferenceKind {
    var title: LocalizedStringKey {
        switch self {
        case .per100g: "je 100 g"
        case .per100ml: "je 100 ml"
        case .perPiece: "je Stück"
        }
    }
}
