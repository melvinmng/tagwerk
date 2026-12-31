import PhotosUI
import SwiftUI
import TagwerkCore

/// "Essen" (mockup E2a, E3a, E7a): text and/or photo → ChatGPT estimate → editable preview → save.
/// Without sign-in or with "Ohne Schätzung eintragen" the same sheet takes typed values.
struct MealSheet: View {
    let model: CaptureModel
    let estimator: MealEstimator
    let existing: MealValue?
    /// Text from Siri ("Mahlzeit erfassen"); only prefilled, never estimated without a tap.
    var initialText: String? = nil
    /// A specific diary entry, even when it is older than the recent suggestions.
    var copyForToday: MealValue? = nil

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    private enum Phase { case input, estimating, editing }
    private enum ListMode: String, CaseIterable, Identifiable {
        case recent, foods
        var id: String { rawValue }
    }

    @State private var phase: Phase = .input
    @State private var text = ""
    @State private var selection = MealPhotoSelection<MealPhoto>()
    @State private var showsCamera = false
    @State private var showsConsent = false
    @State private var errorText: String?
    @State private var estimateTask: Task<Void, Never>?
    @State private var draft = MealDraft()
    @State private var showsDiscardConfirmation = false
    @State private var showsFurtherNutrients = false
    /// The list below the input: earlier meals or "Meine Lebensmittel" (decision LM1b). Earlier meals are the default.
    @State private var listMode: ListMode = .recent
    @State private var foodCoordinator: FoodPickerCoordinator?
    @State private var showsFoodPicker = false
    @State private var editingItem: EditedItem?
    @State private var prepared = false
    @State private var saving = false
    @State private var showsConflict = false
    @State private var itemUndoID: UUID?
    @State private var voice: VoiceInputModel?
    /// The items with their marks and the follow-up about them (plan ki-vorschlaege-anpassen, task D1).
    @State private var followUp = PreviewFollowUpModel<MealItem>(items: [])
    @State private var followUpTask: Task<Void, Never>?
    @State private var editGeneration = 0
    @FocusState private var textFocused: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    private var photo: UIImage? { selection.photo?.preview }
    private var photoJPEG: Data? { selection.photo?.jpeg }
    private var isSignedIn: Bool { environment.ai.isSignedIn }
    /// Keep a diary copy on today's date even if the user goes back to the input form to estimate it again.
    private var entryDate: Date { copyForToday == nil ? model.entryDate : model.currentDate }
    private var needsDiscardConfirmation: Bool { phase == .editing && draft.hasUnsavedChanges }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .input, .estimating: inputForm
                case .editing: editForm
                }
            }
            .navigationTitle("Essen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if needsDiscardConfirmation {
                            showsDiscardConfirmation = true
                        } else {
                            cancel()
                        }
                    }
                }
                if phase == .editing {
                    ToolbarItem(placement: .confirmationAction) {
                        SheetToolbarButton(.save) {
                            guard !saving else { return }
                            saving = true
                            let meal = draft.value
                            let estimatedAt = draft.estimatedAt
                            let original = draft.original
                            Task {
                                if await model.saveMeal(meal, estimatedAt: estimatedAt, original: original) {
                                    dismiss()
                                } else {
                                    saving = false
                                    showsConflict = true
                                }
                            }
                        }
                        .disabled(!draft.canSave || saving)
                    }
                }
            }
            .onAppear(perform: prepare)
            .disabled(saving)
            .interactiveDismissDisabled(needsDiscardConfirmation || saving)
            .alert("Mahlzeit nicht gesichert", isPresented: $showsConflict) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Die Mahlzeit wurde inzwischen geändert oder gelöscht. Dein Entwurf bleibt offen. Öffne die Mahlzeit erneut, falls sie noch vorhanden ist.")
            }
            .alert("Änderungen an der Mahlzeit verwerfen?", isPresented: $showsDiscardConfirmation) {
                Button("Verwerfen", role: .destructive) { cancel() }
                Button("Weiter bearbeiten", role: .cancel) {}
            }
            .sheet(isPresented: $showsConsent) {
                MealConsentSheet {
                    environment.settings.mealEstimationConsent = true
                    showsConsent = false
                    startEstimate()
                } onDecline: {
                    showsConsent = false
                }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker { image in
                    showsCamera = false
                    if let image {
                        errorText = nil
                        selection.load { MealPhoto(image) }
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showsFoodPicker) {
                FoodPickerSheet { item in
                    showsFoodPicker = false
                    addFoodItem(item)
                }
            }
            .modifier(OptionalFoodSheets(coordinator: foodCoordinator))
            .sheet(item: $editingItem) { edited in
                MealItemEditor(item: edited.item, onSave: { updated in
                    if let index = draft.items.firstIndex(where: { $0.id == updated.id }) {
                        draft.items[index] = updated
                    } else {
                        draft.items.append(updated)
                    }
                }, visibleNutrients: model.settings.visibleNutrients)
            }
        }
        .undoCapsuleHost(.sheet)
        .onDisappear {
            if let itemUndoID { environment.undo.dismiss(itemUndoID) }
        }
    }

    // MARK: Input

    private var inputForm: some View {
        Form {
            Section {
                if let voice { VoiceNoticeRow(voice: voice) }
                if let voice, voice.isRecording {
                    // ↑ estimates right away when signed in; a tap on the text only fills the field.
                    VoiceRecordingBar(voice: voice, compact: true, canSend: isSignedIn && selection.canEstimate(hasText: true))
                } else {
                    let layout = isSignedIn || typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        let prompt: LocalizedStringResource = photo == nil
                            ? "Was hast du gegessen?" : "Hinweis, z. B. „halbe Portion“"
                        WrappingFieldPrompt(prompt, isEmpty: text.isEmpty) {
                            TextField("", text: $text, axis: .vertical)
                                .focused($textFocused)
                                .lineLimit(1...4)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .disabled(phase == .estimating)
                        }
                        HStack(spacing: 6) {
                            if isSignedIn || typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                            if environment.settings.voiceInputEnabled, let voice, phase != .estimating {
                                VoiceMicrophoneButton(voice: voice, isEnabled: true,
                                                      language: environment.settings.dictationLanguage(at: .meal))
                            }
                            if isSignedIn {
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    Button { showsCamera = true } label: { Image(systemName: "camera").minimumTapTarget() }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel("Foto aufnehmen")
                                }
                                PhotosPicker(selection: photoPicker, matching: .images) { Image(systemName: "photo").minimumTapTarget() }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Foto auswählen")
                            }
                        }
                        .foregroundStyle(.tint)
                        .disabled(phase == .estimating)
                    }
                }
                photoRow
                    .disabled(phase == .estimating)
            } footer: {
                if photo != nil {
                    Text("Das Foto wird verkleinert und ohne Ortsangabe gesendet und nicht in Tagwerk gespeichert.")
                        .foregroundStyle(.secondaryText)
                }
            }

            Section {
                if phase == .estimating {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Schätze …").foregroundStyle(.secondaryText)
                        Spacer()
                        Button("Stopp") {
                            estimateTask?.cancel()
                            phase = .input
                        }
                        .buttonStyle(.borderless)
                    }
                } else if isSignedIn {
                    if let errorText {
                        Text(errorText).foregroundStyle(.orangeText).font(.subheadline)
                    }
                    Button(errorText == nil ? "Schätzen" : "Erneut versuchen") { requestEstimate() }
                        .disabled(!hasInput)
                        .fontWeight(.semibold)
                    Button("Ohne Schätzung eintragen") { startManual() }
                } else {
                    Button { startManual() } label: {
                        FormActionLabel("Nährwerte eintragen", systemImage: "square.and.pencil")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        WrappingTextLabel(text: String(localized: "Für Schätzungen aus Text oder Foto melde dich unter Einstellungen › KI bei ChatGPT an."),
                                          style: .subheadline, color: UIColor(Color.secondaryText))
                        Button {
                            environment.openSettings(.ai)
                            dismiss()
                        } label: {
                            FormActionLabel("Zu den KI-Einstellungen", systemImage: "sparkles", tint: .assistantAccent)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            listSections
                .disabled(phase == .estimating || saving)
        }
        // The system keyboard toolbar can be absent on the sheet's first automatic focus.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if textFocused {
                HStack {
                    Spacer()
                    Button { textFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").minimumTapTarget()
                    }
                    .accessibilityLabel("Tastatur ausblenden")
                    .accessibilityIdentifier(AccessibilityID.Common.hideKeyboard)
                }
                .padding(.horizontal)
                .background(.bar)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            textFocused = existing == nil && copyForToday == nil
            if voice == nil {
                let model = VoiceInputFactory.make(environment, place: .meal)
                model.readDraft = { text }
                model.writeDraft = { text = $0 }
                model.onSend = { spoken in
                    text = spoken
                    // Estimating sends the text to ChatGPT; it only follows the tap on ↑ (§8.4).
                    if isSignedIn { requestEstimate() }
                }
                voice = model
            }
        }
        .onDisappear { voice?.cancel() }
    }

    private var hasInput: Bool {
        selection.canEstimate(hasText: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// The switch between earlier meals and "Meine Lebensmittel", and the list that goes with it.
    @ViewBuilder
    private var listSections: some View {
        Section {
            AdaptiveSegments(title: "Quelle", selection: $listMode, options: ListMode.allCases) {
                $0 == .recent ? Text("Zuletzt") : Text("Meine Lebensmittel")
            }
            .labelsHidden()
            .accessibilityIdentifier("meal.listMode")
        }
        switch listMode {
        case .recent:
            repeatSection
        case .foods:
            if let foodCoordinator {
                FoodPickerSection(query: photo == nil ? text : "", coordinator: foodCoordinator)
            }
        }
    }

    @ViewBuilder
    private var repeatSection: some View {
        let suggestions = model.repeatSuggestions(filter: photo == nil ? text : "")
        Section {
            if suggestions.isEmpty {
                Text("Hier erscheinen Mahlzeiten, die du schon einmal erfasst hast.")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            ForEach(suggestions) { meal in
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Button { startEditing(copyOf: meal) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meal.title).fixedSize(horizontal: false, vertical: true)
                            Text(IntakeFormat.kcal(meal.kcal, estimated: meal.hasEstimate))
                                .font(.subheadline).foregroundStyle(.secondaryText)
                            Text(String(localized: "zuletzt \(CaptureText.lastUsedDay(PlanDay(date: meal.date, calendar: model.calendar), today: model.today, calendar: model.calendar))"))
                                .font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                    .buttonStyle(.borderless)
                    .tint(.primary)
                    .multilineTextAlignment(.leading)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button {
                        guard !saving else { return }
                        saving = true
                        Task {
                            await model.repeatMeal(meal, at: entryDate)
                            dismiss()
                        }
                    } label: {
                        Label("Jetzt", systemImage: "plus.circle.fill").font(.subheadline.bold()).frame(minHeight: 44).fixedSize()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(meal.title) jetzt erfassen")
                }
            }
        } header: {
            Text("Zuletzt und häufig").foregroundStyle(.secondaryText)
            if !suggestions.isEmpty {
                Text("Tippe zum Anpassen auf die Zeile. „Jetzt“ speichert sofort.").foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Editing

    private var editForm: some View {
        Form {
            Section {
                TextField(form: "Name der Mahlzeit", text: $draft.title)
                Picker("Mahlzeit", selection: $draft.kind) {
                    ForEach(MealKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                DatePicker("Zeit", selection: $draft.date, in: ...model.currentDate)
            }

            if draft.isManualSingle {
                manualValues
            } else {
                estimateSummary
                itemsSection
                followUpSection
            }

            if let existing {
                Section {
                    Text(provenance).font(.footnote).foregroundStyle(.secondaryText)
                    Button("Mahlzeit löschen", role: .destructive) {
                        Task {
                            await model.delete(existing.id)
                            dismiss()
                        }
                    }
                }
            } else if isSignedIn {
                Section {
                    Button("Neu schätzen") {
                        if text.isEmpty { text = draft.title }
                        phase = .input
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        // A new draft (estimate, "Neu schätzen", a saved meal) starts a new proposal; changes by hand follow the list.
        .onChange(of: draft.id) { _, _ in
            editGeneration &+= 1
            followUp.replaceItems(draft.items)
        }
        .onChange(of: draft.items) { _, items in
            editGeneration &+= 1
            followUp.syncByHand(items)
        }
        .onDisappear {
            followUpTask?.cancel()
            followUp.discard()
        }
    }

    private var provenance: String {
        var lines: [String] = []
        if let estimatedAt = draft.estimatedAt {
            let date = CaptureText.date(PlanDay(date: estimatedAt, calendar: model.calendar), calendar: model.calendar)
            let time = CaptureText.time(estimatedAt, calendar: model.calendar)
            lines.append(String(localized: "Geschätzt von ChatGPT am \(date) um \(time)."))
        } else if existing?.origin == .manual {
            lines.append(String(localized: "Von dir eingetragen."))
        }
        if let existing, model.access?.wasAsked == true {
            lines.append(model.isInHealth(existing.id) ? String(localized: "In Health gespeichert.")
                : String(localized: "Noch nicht in Health gespeichert. Tagwerk versucht es erneut."))
        }
        return lines.joined(separator: " ")
    }

    private var manualValues: some View {
        Section {
            numberRow("Kalorien", unit: "kcal", value: $draft.manualKcal)
            numberRow("Eiweiß", unit: "g", value: $draft.manualProtein)
            numberRow("Kohlenhydrate", unit: "g", value: $draft.manualCarbs)
            numberRow("Fett", unit: "g", value: $draft.manualFat)
            furtherNutrients
        } header: {
            Text("Werte").foregroundStyle(.secondaryText)
        } footer: {
            Text("Nur Kalorien sind nötig. Leere Felder sind unbekannt und werden nicht nach Health geschrieben.")
                .foregroundStyle(.secondaryText)
        }
    }

    /// "Weitere Nährwerte 2 von 4": the further nutrients fold out (decision NU3b); an empty field is unknown, not 0.
    private var furtherNutrients: some View {
        let visible = model.settings.visibleNutrients
        return DisclosureGroup(isExpanded: $showsFurtherNutrients) {
            ForEach(visible, id: \.self) { nutrient in
                nutrientRow(nutrient, value: Binding(get: { draft.manualNutrient(nutrient) },
                                                     set: { draft.setManualNutrient(nutrient, $0) }))
            }
        } label: {
            HStack {
                Text("Weitere Nährwerte")
                Spacer()
                Text("\(draft.knownManualNutrients(in: visible)) von \(visible.count)")
                    .foregroundStyle(.secondaryText).monospacedDigit()
            }
        }
        .accessibilityIdentifier("meal.furtherNutrients")
    }

    private func numberRow(_ title: LocalizedStringResource, unit: String, value: Binding<Double?>) -> some View {
        NutritionValueRow(title: Text(title), unit: unit, value: value)
    }

    /// A row of a further nutrient; its name is already localized by `Nutrient.displayName`.
    private func nutrientRow(_ nutrient: Nutrient, value: Binding<Double?>) -> some View {
        NutritionValueRow(title: Text(verbatim: nutrient.displayName), unit: "g", value: value,
                          identifier: "meal.nutrient.\(nutrient.rawValue)")
    }

    private var estimateSummary: some View {
        let meal = draft.value
        let estimated = meal.hasEstimate
        return Section {
            HStack {
                Text("Gesamt").fontWeight(.semibold)
                Spacer()
                Text(IntakeFormat.kcal(meal.kcal, estimated: estimated)).fontWeight(.semibold).monospacedDigit()
            }
            if estimated, let range = IntakeFormat.rangeIfEstimated(min: meal.kcalMin, max: meal.kcalMax) {
                Text(range).font(.subheadline).foregroundStyle(.secondaryText)
            }
            let protein = IntakeFormat.grams(meal.protein, estimated: estimated)
            let carbs = IntakeFormat.grams(meal.carbs, estimated: estimated)
            let fat = IntakeFormat.grams(meal.fat, estimated: estimated)
            Text([String(localized: "\(protein) Eiweiß"), String(localized: "\(carbs) Kohlenhydrate"),
                  String(localized: "\(fat) Fett")].joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondaryText)
            let known = IntakeRules.dayIntake(meals: [meal], drinks: [])
            let further = model.settings.visibleNutrients.compactMap { nutrient -> String? in
                known[nutrient].value == nil ? nil : "\(nutrient.displayName) \(IntakeFormat.nutrient(nutrient, sum: known[nutrient]))"
            }
            if !further.isEmpty {
                Text(further.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondaryText)
            }
        } header: {
            Text(draft.origin == .estimated ? "Schätzung von ChatGPT" : "Werte").foregroundStyle(.secondaryText)
        }
    }

    private var itemsSection: some View {
        Section {
            ForEach($draft.items) { $item in
                VStack(alignment: .leading, spacing: 6) {
                    Button { editingItem = EditedItem(item: item) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                if !item.amount.isEmpty {
                                    Text(item.amount).font(.caption).foregroundStyle(.secondaryText)
                                }
                            }
                            Spacer()
                            Text(IntakeFormat.kcal(item.totalKcal, estimated: item.isEstimated)).monospacedDigit()
                        }
                    }
                    .tint(.primary)
                    ValueStepper("Menge", value: $item.factor, in: MealItem.factorRange, step: MealItem.factorStep,
                                 kind: .decimal(fractionDigits: 2)) { IntakeFormat.factor($0) }
                        .font(.subheadline)
                    HStack {
                        PreviewRowMark(mark: followUp.mark(of: item.id))
                        Spacer()
                        Button("Als Lebensmittel sichern", systemImage: "square.and.arrow.down") {
                            saveAsFood(item)
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).minimumTapTarget()
                        if followUpAvailability != .hidden {
                            Button("Mit ChatGPT zu diesem Posten schreiben", systemImage: "sparkles") { followUp.focus = item.id }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).minimumTapTarget()
                        }
                    }
                }
                .swipeActions {
                    let id = item.id
                    Button(role: .destructive) {
                        guard let index = draft.items.firstIndex(where: { $0.id == id }) else { return }
                        let removed = draft.items.remove(at: index)
                        environment.undo.showDeletion(removed.name) {
                            guard !draft.items.contains(where: { $0.id == id }) else { return }
                            draft.items.insert(removed, at: min(index, draft.items.count))
                        }
                        itemUndoID = environment.undo.notice?.id
                    } label: {
                        Label("Entfernen", systemImage: "trash")
                    }
                }
            }
            Button("Lebensmittel hinzufügen", systemImage: "fork.knife") { showsFoodPicker = true }
                .accessibilityIdentifier("meal.addFood")
            Button("Posten hinzufügen", systemImage: "plus") {
                editingItem = EditedItem(item: MealItem(name: "", amount: "", kcalMin: 0, kcal: 0, kcalMax: 0,
                                                                    protein: 0, carbs: 0, fat: 0))
            }
        } header: {
            Text("Posten").foregroundStyle(.secondaryText)
        } footer: {
            Text("Schätzung, keine Messung. Passe Mengen und Werte an, bevor du sicherst. Tippe auf einen Posten, um seine Werte zu ändern; wische, um ihn zu entfernen.")
                .foregroundStyle(.secondaryText)
        }
        .disabled(followUp.isSending)
    }

    // MARK: Follow-up

    private var followUpAvailability: FollowUpAvailability {
        FollowUpAvailability.state(hasConsent: environment.settings.mealEstimationConsent, isSignedIn: isSignedIn, isOffline: false)
    }

    /// The input line below the items. What goes out is named in its note: the description and the photo while the sheet holds
    /// them, the items with the changes of the user, the message. Health values, goals and earlier meals never go.
    private var followUpSection: some View {
        let footer: LocalizedStringResource = draft.estimatedAt != nil && existing == nil && photoJPEG != nil
            ? "Senden gibt deine Beschreibung, das Foto, die Posten mit deinen Änderungen und deine Nachricht an ChatGPT. Daten aus Health, deine Ziele und frühere Einträge gehen nicht mit."
            : "Senden gibt die Posten mit deinen Änderungen und deine Nachricht an ChatGPT, dazu deine Beschreibung, solange sie hier steht. Daten aus Health, deine Ziele und frühere Einträge gehen nicht mit."
        return PreviewFollowUpSection(
            model: followUp, availability: followUpAvailability, place: .meal,
            quickReplies: [String(localized: "Größere Portion"), String(localized: "Kleinere Portion"), String(localized: "Genauer aufteilen")],
            placeholder: "Zur Schätzung etwas sagen …", footer: footer,
            focusLabel: { String(localized: "Zu: \($0.name)") }, onSend: sendFollowUp)
    }

    private func sendFollowUp(_ message: String) {
        // A meal that was saved earlier counts as the current meal: only its items go out, no description.
        let sendsInput = draft.estimatedAt != nil && existing == nil
        let input = sendsInput ? text : ""
        let jpeg = sendsInput ? photoJPEG : nil
        followUp.syncByHand(draft.items)
        followUpTask?.cancel()
        let generation = editGeneration
        followUpTask = Task {
            await followUp.send(message, using: { request in
                var focus: UUID?
                if case .one(let id) = request.scope { focus = id }
                let answer = try await estimator.revise(text: input, jpeg: jpeg, items: request.items, pinned: Set(request.pinned),
                                                        focus: focus, comment: request.comment)
                let aligned = MealEstimator.align(answer.items, with: request.items, focus: focus)
                return .init(items: aligned, message: aligned == request.items ? String(localized: "Keine Änderung.")
                                                                                  : String(localized: "Schätzung überarbeitet."))
            }, failure: { ($0 as? MealEstimator.Failure ?? .failed).message })
            guard !Task.isCancelled, editGeneration == generation else { return }
            draft.items = followUp.items
        }
    }

    // MARK: Actions

    private func cancel() {
        selection.remove()
        estimateTask?.cancel()
        followUpTask?.cancel()
        dismiss()
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        foodCoordinator = FoodPickerCoordinator { item in addFoodItem(item) }
        if let existing {
            draft = MealDraft(meal: existing, estimatedAt: model.estimatedAt(meal: existing.id))
            phase = .editing
        } else if let copyForToday {
            startEditing(copyOf: copyForToday)
        } else if let initialText {
            text = initialText
        }
    }

    // Consume each pick immediately so the same asset can be selected again after a failure.
    private var photoPicker: Binding<PhotosPickerItem?> {
        Binding(get: { nil }, set: { item in
            guard let item, phase == .input else { return }
            errorText = nil
            selection.load {
                guard let data = try await item.loadTransferable(type: Data.self),
                      !Task.isCancelled, let image = UIImage(data: data) else { return nil }
                return MealPhoto(image)
            }
        })
    }

    @ViewBuilder
    private var photoRow: some View {
        switch selection.state {
        case .empty:
            EmptyView()
        case .loading:
            ProgressView("Foto wird geladen …")
            removePhotoButton
        case .failed:
            Text("Das Foto konnte nicht geladen werden. Wähle es erneut aus oder entferne es.")
                .foregroundStyle(.orangeText).font(.subheadline)
            PhotosPicker(selection: photoPicker, matching: .images) {
                Label("Foto erneut auswählen", systemImage: "photo").minimumTapTarget()
            }
            .buttonStyle(.borderless)
            removePhotoButton
        case .ready(let photo):
            HStack {
                Image(uiImage: photo.preview).resizable().scaledToFill().frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                Spacer()
                removePhotoButton
            }
        }
    }

    private var removePhotoButton: some View {
        Button { selection.remove() } label: {
            Label("Foto entfernen", systemImage: "xmark.circle.fill").minimumTapTarget()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondaryText)
    }

    private func requestEstimate() {
        guard phase == .input, hasInput else { return }
        if environment.settings.mealEstimationConsent {
            startEstimate()
        } else {
            showsConsent = true
        }
    }

    private func startEstimate() {
        guard phase == .input, hasInput else { return }
        errorText = nil
        phase = .estimating
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let jpeg = photoJPEG
        estimateTask = Task {
            do {
                let estimate = try await estimator.estimate(text: input, jpeg: jpeg)
                guard !Task.isCancelled else { return }
                let date = entryDate
                draft = MealDraft(title: estimate.title, kind: MealKind.forTime(date, calendar: model.calendar), date: date,
                                  items: estimate.items, origin: .estimated, estimatedAt: Date())
                phase = .editing
            } catch {
                // "Stopp" or closing the sheet: the user already moved on; change nothing.
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                handle(error)
            }
        }
    }

    private func handle(_ error: Error) {
        let failure = error as? MealEstimator.Failure ?? .failed
        if failure == .consentMissing {
            showsConsent = true
        } else {
            errorText = failure.message
        }
        phase = .input
    }

    private func startManual() {
        let date = entryDate
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = MealDraft(manualTitle: title, kind: MealKind.forTime(date, calendar: model.calendar), date: date)
        phase = .editing
    }

    /// An item of an own food and an amount: starts a meal with it, or joins the items of the meal being edited.
    private func addFoodItem(_ item: MealItem) {
        if phase == .editing {
            draft.items.append(item)
            draft.usesItemList = true
            return
        }
        let date = entryDate
        draft = MealDraft(title: item.name, kind: MealKind.forTime(date, calendar: model.calendar), date: date, items: [item],
                          origin: .manual, estimatedAt: nil)
        phase = .editing
    }

    /// "Als Lebensmittel sichern": the item becomes the prefilled draft of a new food, saved only after the user confirms.
    private func saveAsFood(_ item: MealItem) {
        var food = FoodValue.fromItem(item)
        if !item.isEstimated { food.origin = .typed }
        foodCoordinator?.edit = FoodEditSheet.Seed(food: food)
    }

    private func startEditing(copyOf meal: MealValue) {
        draft = MealDraft(copying: meal, at: entryDate, calendar: model.calendar)
        phase = .editing
    }

}

private struct MealPhoto {
    let jpeg: Data
    let preview: UIImage

    @MainActor init?(_ image: UIImage) {
        guard let jpeg = ImageDownscaler.jpeg(from: image), let preview = UIImage(data: jpeg) else { return nil }
        self.jpeg = jpeg
        self.preview = preview
    }
}

// MARK: - Draft

/// The editable meal of the sheet.
struct MealDraft {
    var id = UUID()
    var title = ""
    var kind: MealKind = .snack
    var date = Date()
    var items: [MealItem] = []
    var origin: MealOrigin = .manual
    var estimatedAt: Date?
    /// The meal has editable portions: show its items instead of the four value fields of a typed meal.
    var usesItemList = false

    /// Copies, estimates and selected foods already contain unsaved input when the editor opens.
    private var baseline: MealValue?
    /// Only edits have a stored original. A blank manual form also has a discard baseline.
    private(set) var original: MealValue?

    var hasUnsavedChanges: Bool {
        guard let baseline else { return true }
        return title != baseline.title || date != baseline.date || kind != baseline.kind || items != baseline.items
    }

    init() { baseline = value }

    init(manualTitle: String, kind: MealKind, date: Date) {
        let item = MealItem(name: manualTitle, amount: "", kcalMin: 0, kcal: 0, kcalMax: 0, protein: 0, carbs: 0, fat: 0)
        self.init(title: manualTitle, kind: kind, date: date, items: [item], origin: .manual, estimatedAt: nil)
        // The placeholder and suggested time are defaults. A title typed on the input screen is already an edit.
        baseline = MealValue(id: id, date: date, kind: kind, title: "", items: items, origin: .manual)
    }

    init(title: String, kind: MealKind, date: Date, items: [MealItem], origin: MealOrigin, estimatedAt: Date?) {
        self.title = title
        self.kind = kind
        self.date = date
        self.items = items
        self.origin = origin
        self.estimatedAt = estimatedAt
        // A saved food still has a portion to edit when its factor is back at one.
        usesItemList = items.contains { !$0.amount.isEmpty || $0.factor != 1 }
    }

    init(meal: MealValue, estimatedAt: Date?) {
        self.init(title: meal.title, kind: meal.kind, date: meal.date, items: meal.items, origin: meal.origin,
                  estimatedAt: estimatedAt)
        id = meal.id
        baseline = meal
        original = meal
    }

    /// A new entry starts with fresh identities and no estimate timestamp of its own.
    init(copying meal: MealValue, at date: Date, calendar: Calendar) {
        self.init(title: meal.title, kind: MealKind.forTime(date, calendar: calendar), date: date,
                  items: meal.items, origin: meal.origin, estimatedAt: nil)
        for index in items.indices { items[index].id = UUID() }
        // The typed form would hide the quantity and replace an individual food name with the meal title.
        usesItemList = items.contains { !$0.amount.isEmpty || $0.factor != 1 || $0.name != meal.title }
    }

    /// Typed meals with one item show the four value fields instead of the item list (mockup E2a, manual form).
    var isManualSingle: Bool { origin == .manual && items.count <= 1 && !(items.first?.isEstimated ?? false) && !usesItemList }

    var value: MealValue {
        var finalItems = items
        if isManualSingle, !finalItems.isEmpty { finalItems[0].name = title }
        return MealValue(id: id, date: date, kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                         items: finalItems, origin: origin)
    }

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.kcal > 0
    }

    /// The shown value includes the quantity factor, so what is shown is what gets saved.
    private func manualValue(_ keyPath: KeyPath<MealItem, Double>) -> Double? {
        guard let item = items.first else { return nil }
        let value = item[keyPath: keyPath] * item.factor
        return value > 0 ? value : nil
    }

    /// Makes sure there is one item and that its values are what is shown (the quantity factor folded in, nutrients included).
    private mutating func prepareManualItem() {
        if items.isEmpty {
            items = [MealItem(name: title, amount: "", kcalMin: 0, kcal: 0, kcalMax: 0, protein: 0, carbs: 0, fat: 0)]
        }
        if items[0].factor != 1 {
            let factor = items[0].factor
            let nutrients = items[0].nutrients.scaled(by: factor)
            items[0] = items[0].overridden(kcal: items[0].kcal * factor, protein: items[0].protein * factor,
                                           carbs: items[0].carbs * factor, fat: items[0].fat * factor)
            items[0].nutrients = nutrients
            items[0].factor = 1
        }
    }

    private mutating func setManual(_ value: Double?, _ apply: (inout MealItem, Double) -> Void) {
        prepareManualItem()
        apply(&items[0], max(0, value ?? 0))
    }

    /// A further nutrient of the typed item as shown. A stated 0 stays 0; only an empty field is unknown (`nil`).
    func manualNutrient(_ nutrient: Nutrient) -> Double? {
        guard let item = items.first else { return nil }
        return item.totalNutrient(nutrient)
    }

    /// Sets or clears a further nutrient: `nil` (an empty field) makes it unknown, never 0.
    mutating func setManualNutrient(_ nutrient: Nutrient, _ value: Double?) {
        if items.isEmpty && value == nil { return }
        prepareManualItem()
        items[0].nutrients[nutrient] = value.map { max(0, $0) }
    }

    /// How many of `nutrients` the typed item knows ("2 von 4").
    func knownManualNutrients(in nutrients: [Nutrient]) -> Int {
        nutrients.filter { manualNutrient($0) != nil }.count
    }

    var manualKcal: Double? {
        get { manualValue(\.kcal) }
        set { setManual(newValue) { item, value in item.kcal = value; item.kcalMin = value; item.kcalMax = value } }
    }
    var manualProtein: Double? {
        get { manualValue(\.protein) }
        set { setManual(newValue) { $0.protein = $1 } }
    }
    var manualCarbs: Double? {
        get { manualValue(\.carbs) }
        set { setManual(newValue) { $0.carbs = $1 } }
    }
    var manualFat: Double? {
        get { manualValue(\.fat) }
        set { setManual(newValue) { $0.fat = $1 } }
    }
}

/// Attaches the sheets of the food list once the list exists.
private struct OptionalFoodSheets: ViewModifier {
    let coordinator: FoodPickerCoordinator?

    func body(content: Content) -> some View {
        if let coordinator {
            content.foodSheets(coordinator)
        } else {
            content
        }
    }
}

struct EditedItem: Identifiable {
    var id: UUID { item.id }
    let item: MealItem
}

/// Values of one item. Saving typed values makes the item exact (no "~").
struct MealItemEditor: View {
    let item: MealItem
    let onSave: (MealItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var amount: String
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    /// The further nutrients per portion; an empty field is unknown.
    @State private var nutrients: NutrientValues
    @State private var showsFurtherNutrients: Bool
    /// The nutrients the user has switched on (fiber and sugar are always there).
    let visibleNutrients: [Nutrient]

    /// The fields start with the values of the item. A `DecimalField` reads its value once when it is created, so they are set
    /// before the first render and not in `onAppear` (the order of the `onAppear` calls of a parent and its fields is not defined).
    init(item: MealItem, onSave: @escaping (MealItem) -> Void, visibleNutrients: [Nutrient]) {
        self.item = item
        self.onSave = onSave
        self.visibleNutrients = visibleNutrients
        _name = State(initialValue: item.name)
        _amount = State(initialValue: item.amount)
        _kcal = State(initialValue: item.kcal > 0 ? item.kcal : nil)
        _protein = State(initialValue: item.protein)
        _carbs = State(initialValue: item.carbs)
        _fat = State(initialValue: item.fat)
        _nutrients = State(initialValue: item.nutrients)
        _showsFurtherNutrients = State(initialValue: visibleNutrients.contains { item.nutrients[$0] != nil })
    }

    /// The item after "Übernehmen": typed energy or macros make it exact (no "~", no range); a change of the name, the amount or
    /// the further nutrients alone keeps an estimate an estimate. A field the user did not touch holds the exact value of the item.
    static func updated(_ item: MealItem, name: String, amount: String, kcal: Double?, protein: Double?, carbs: Double?, fat: Double?,
                        nutrients: NutrientValues) -> MealItem {
        var updated = item
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.amount = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        let changedValues = kcal != item.kcal || protein != item.protein || carbs != item.carbs || fat != item.fat
        if changedValues || !item.isEstimated {
            updated = updated.overridden(kcal: kcal ?? 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0)
        }
        // The nutrients come from the fields; changing only them does not turn an estimate into typed values.
        updated.nutrients = nutrients
        return updated
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    WrappingFieldPrompt("Name", isEmpty: name.isEmpty) {
                        TextField("", text: $name)
                    }
                    WrappingFieldPrompt("Menge, z. B. „2 Stück“", isEmpty: amount.isEmpty) {
                        TextField("", text: $amount)
                    }
                }
                Section {
                    row("Kalorien", "kcal", $kcal)
                    row("Eiweiß", "g", $protein)
                    row("Kohlenhydrate", "g", $carbs)
                    row("Fett", "g", $fat)
                    DisclosureGroup(isExpanded: $showsFurtherNutrients) {
                        ForEach(visibleNutrients, id: \.self) { nutrient in
                            NutritionValueRow(
                                title: Text(verbatim: nutrient.displayName), unit: "g",
                                value: Binding(get: { nutrients[nutrient] }, set: { nutrients[nutrient] = $0.map { max(0, $0) } })
                            )
                        }
                    } label: {
                        HStack {
                            Text("Weitere Nährwerte")
                            Spacer()
                            Text("\(visibleNutrients.filter { nutrients[$0] != nil }.count) von \(visibleNutrients.count)")
                                .foregroundStyle(.secondaryText).monospacedDigit()
                        }
                    }
                } footer: {
                    Text("Werte je Menge ×1. Eigene Werte gelten als genau und stehen ohne „~“. Ein leeres Feld ist unbekannt, nicht 0.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(item.name.isEmpty ? "Posten" : item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.apply) {
                        onSave(Self.updated(item, name: name, amount: amount, kcal: kcal, protein: protein, carbs: carbs, fat: fat,
                                            nutrients: nutrients))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !(kcal.map { $0.isFinite && $0 > 0 } ?? false))
                }
            }
        }
        .formSheetPresentation()
    }

    private func row(_ title: LocalizedStringResource, _ unit: String, _ value: Binding<Double?>) -> some View {
        NutritionValueRow(title: Text(title), unit: unit, value: value)
    }
}

/// A number field that updates its value on every keystroke (a `value:` text field only commits on return,
/// and the decimal pad has none). Accepts comma or point.
///
/// The text is derived from the value once, when the field is created, and the value is only written back when the user
/// types. Showing a value therefore never changes it: a value with more decimal places than the field shows (239.04 kcal
/// is shown as "239,0") keeps its full precision until the user edits the field.
struct DecimalField: View {
    @ScaledMetric(relativeTo: .body) private var fieldWidth: CGFloat = 100
    @Binding var value: Double?
    @State private var text: String

    init(value: Binding<Double?>) {
        _value = value
        _text = State(initialValue: value.wrappedValue.map { Self.format($0) } ?? "")
    }

    var body: some View {
        // Publish the edit in the same event, before a label response can rebuild the field.
        TextField(form: "–", text: Binding(get: { text }, set: { newText in
            guard newText != text else { return }
            text = newText
            value = Self.parse(newText)
        }))
            .keyboardType(.decimalPad)
            .keyboardDoneButton()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: fieldWidth)
    }

    /// The value of typed text: comma or point, empty or unreadable text is unknown.
    static func parse(_ text: String) -> Double? {
        let parsed = Double(text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        return parsed.flatMap { $0.isFinite ? $0 : nil }
    }

    /// "5" or "1,5" in German, "1.5" in English: the decimal separator follows the locale; typing accepts both.
    static func format(_ value: Double, locale: Locale = .current) -> String {
        value.rounded() == value ? String(Int(value))
            : value.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(locale))
    }
}
