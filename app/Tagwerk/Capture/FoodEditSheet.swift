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
        /// "Etikett fotografieren" in the list opens the sheet with the camera.
        var startsWithLabelPhoto = false
    }

    let seed: Seed
    /// Called after a food was saved or deleted, with that food.
    let onChanged: (FoodValue) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    private enum ReferenceKind: String, CaseIterable, Identifiable {
        case per100g, per100ml, perPiece
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .per100g: "je 100 g"
            case .per100ml: "je 100 ml"
            case .perPiece: "je Stück"
            }
        }
    }

    @State private var name: String
    @State private var referenceKind: ReferenceKind
    @State private var pieceGrams: Double?
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var nutrients: NutrientValues
    @State private var showsFurtherNutrients: Bool
    @State private var confirmsDelete = false
    @State private var showsSaveError = false
    @State private var didSave = false
    // Reading a nutrition label (decision LM3b).
    @State private var showsCamera = false
    @State private var showsConsent = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pendingJPEG: Data?
    /// The photo the camera returned; it is read after the camera has closed.
    @State private var capturedImage: UIImage?
    @State private var isReading = false
    @State private var readTask: Task<Void, Never>?
    @State private var labelError: String?
    /// The values were read from a label photo (and are still to be compared with the package).
    @State private var readFromLabel = false
    /// Bumped when the fields are filled from outside, so the number fields (which read their value once) are rebuilt.
    @State private var fieldRevision = 0
    @State private var startedWithCamera = false

    /// The fields start with the values of the seed. A `DecimalField` reads its value once when it appears, so they are set before
    /// the first render and not in `onAppear`.
    init(seed: Seed, onChanged: @escaping (FoodValue) -> Void) {
        self.seed = seed
        self.onChanged = onChanged
        let food = seed.food
        _name = State(initialValue: food?.name ?? seed.suggestedName)
        switch food?.reference ?? .per100g {
        case .per100g: _referenceKind = State(initialValue: .per100g)
        case .per100ml: _referenceKind = State(initialValue: .per100ml)
        case .perPiece(let grams):
            _referenceKind = State(initialValue: .perPiece)
            _pieceGrams = State(initialValue: grams)
        }
        _kcal = State(initialValue: seed.energyUnknown ? nil : food?.kcal)
        _protein = State(initialValue: food?.protein)
        _carbs = State(initialValue: food?.carbs)
        _fat = State(initialValue: food?.fat)
        _nutrients = State(initialValue: food?.nutrients ?? NutrientValues())
        _showsFurtherNutrients = State(initialValue: food?.nutrients.hasAny ?? false)
    }

    private var original: FoodValue? { seed.food }

    private var reference: FoodReference {
        switch referenceKind {
        case .per100g: .per100g
        case .per100ml: .per100ml
        case .perPiece: .perPiece(grams: pieceGrams.flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// The values of the fields. A `DecimalField` shows one decimal place, but a field the user did not touch holds the exact value.
    private var typed: FoodValue {
        var food = original ?? FoodValue(id: seed.id, name: "", reference: .per100g, kcal: 0)
        food.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        food.reference = reference
        food.kcal = kcal.flatMap { $0.isFinite ? $0 : nil } ?? 0
        food.protein = protein.flatMap { $0.isFinite ? $0 : nil }
        food.carbs = carbs.flatMap { $0.isFinite ? $0 : nil }
        food.fat = fat.flatMap { $0.isFinite ? $0 : nil }
        food.nutrients = nutrients
        return food
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (kcal?.isFinite == true) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $name)
                        .accessibilityIdentifier(AccessibilityID.Food.nameField)
                    Picker("Werte", selection: $referenceKind) {
                        ForEach(ReferenceKind.allCases) { Text($0.title).tag($0) }
                    }
                    if referenceKind == .perPiece {
                        NutritionValueRow(title: Text("Gewicht je Stück"), unit: "g", value: $pieceGrams, revision: fieldRevision)
                    }
                } footer: {
                    Text("Die Werte unten gelten für diese Menge. Beim Erfassen gibst du Gramm, Milliliter oder Stück ein.")
                        .foregroundStyle(.secondaryText)
                }

                labelSection

                Section {
                    if readFromLabel {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Mit der Verpackung abgleichen", systemImage: "text.viewfinder").font(.headline)
                            Text(referenceKind.title).font(.subheadline)
                            Text("Ein Strich bedeutet unbekannt, nicht 0.").font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                    row("Kalorien", "kcal", $kcal)
                    row("Eiweiß", "g", $protein)
                    row("Kohlenhydrate", "g", $carbs)
                    row("Fett", "g", $fat)
                    DisclosureGroup(isExpanded: $showsFurtherNutrients) {
                        ForEach(Nutrient.allCases, id: \.self) { nutrient in
                            NutritionValueRow(
                                title: Text(verbatim: nutrient.displayName), unit: "g",
                                value: Binding(get: { nutrients[nutrient] }, set: { nutrients[nutrient] = $0.map { max(0, $0) } }),
                                revision: fieldRevision
                            )
                        }
                    } label: {
                        HStack {
                            Text("Weitere Nährwerte")
                            Spacer()
                            Text("\(Nutrient.allCases.filter { nutrients[$0] != nil }.count) von \(Nutrient.allCases.count)")
                                .foregroundStyle(.secondaryText).monospacedDigit()
                        }
                    }
                } header: {
                    Text("Werte").foregroundStyle(.secondaryText)
                } footer: {
                    if !readFromLabel {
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
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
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
                }
            }
            .fullScreenCover(isPresented: $showsCamera, onDismiss: {
                // The photo is handled once the camera is gone: closing a cover and presenting the consent sheet in the same
                // update drops the sheet.
                guard let image = capturedImage else { return }
                capturedImage = nil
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
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { process(image) }
                    pickerItem = nil
                }
            }
            .onAppear {
                // "Etikett fotografieren" in the list opens the camera at once (once, and only where there is one).
                guard seed.startsWithLabelPhoto, !startedWithCamera else { return }
                startedWithCamera = true
                if UIImagePickerController.isSourceTypeAvailable(.camera), environment.ai.isSignedIn { showsCamera = true }
            }
            .onDisappear { readTask?.cancel() }
            .alert("Lebensmittel konnte nicht gesichert werden.", isPresented: $showsSaveError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Deine Eingaben bleiben erhalten. Tippe erneut auf „Sichern“.")
            }
            .confirmationDialog("Lebensmittel löschen?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    if let food = original {
                        environment.foods.delete(food.id, undo: environment.undo) { onChanged(food) }
                        onChanged(food)
                    }
                    dismiss()
                }
            } message: {
                Text("Bereits erfasste Mahlzeiten ändern sich nicht.")
            }
        }
        .presentationDetents([.large])
    }

    private func row(_ title: LocalizedStringKey, _ unit: String, _ value: Binding<Double?>) -> some View {
        NutritionValueRow(title: Text(title), unit: unit, value: value, revision: fieldRevision)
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

    /// "Etikett fotografieren": only with a ChatGPT sign-in; the photo is read on a tap, the result fills the fields.
    @ViewBuilder
    private var labelSection: some View {
        if environment.ai.isSignedIn {
            Section {
                if isReading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Lese Etikett …").foregroundStyle(.secondaryText)
                        Spacer()
                        Button("Stopp") {
                            readTask?.cancel()
                            isReading = false
                        }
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

    private func process(_ image: UIImage) {
        guard let jpeg = ImageDownscaler.jpeg(from: image) else {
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
        guard let jpeg = pendingJPEG else { return }
        labelError = nil
        isReading = true
        readTask = Task {
            do {
                let reading = try await environment.labelReader.read(jpeg: jpeg)
                guard !Task.isCancelled else { return }
                apply(reading)
                isReading = false
            } catch {
                // "Stopp" or closing the sheet: the user already moved on.
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                labelError = (error as? LabelReader.Failure ?? .failed).message
                isReading = false
            }
        }
    }

    /// Puts the values read from the label into the fields; the values of a photo replace what stood there.
    private func apply(_ reading: NutritionLabelReading) {
        let food = reading.food
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = food.name }
        switch food.reference {
        case .per100g:
            referenceKind = .per100g
            pieceGrams = nil
        case .per100ml:
            referenceKind = .per100ml
            pieceGrams = nil
        case .perPiece(let grams):
            referenceKind = .perPiece
            pieceGrams = grams
        }
        kcal = reading.energyUnknown ? nil : food.kcal
        protein = food.protein
        carbs = food.carbs
        fat = food.fat
        nutrients = food.nutrients
        showsFurtherNutrients = nutrients.hasAny
        readFromLabel = true
        fieldRevision += 1
        pendingJPEG = nil
    }

    private func save() {
        guard !didSave else { return }
        var food = Self.resolved(typed: typed, against: original)
        if readFromLabel {
            // Values read from a photo and confirmed by the user are the user's own table values, not those of a third party.
            food.origin = .label
            food.sourceNote = nil
        }
        guard environment.foods.save(food) else {
            showsSaveError = true
            return
        }
        didSave = true
        onChanged(food)
        dismiss()
    }
}
