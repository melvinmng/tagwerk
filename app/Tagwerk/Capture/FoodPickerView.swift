import SwiftUI
import TagwerkCore

/// What the food list of a sheet can open: the amount sheet of a food, the edit sheet. It lives above the lists, so the sheets hang
/// off the navigation stack and not off a row (a sheet on a row of a `Form` is dropped by SwiftUI).
@MainActor
@Observable
final class FoodPickerCoordinator {
    /// A food whose amount is being entered.
    var amountFood: FoodValue?
    /// The edit sheet: a new food, an existing one or a prefilled draft.
    var edit: FoodEditSheet.Seed?
    var showsDeleteConflict = false
    var showsDeleteError = false
    /// The online search sheet (decision LM1d); opened by a tap on "Online suchen", never by typing.
    var onlineSearch: OnlineSearchRequest?
    /// The barcode scan sheet.
    var barcodeScan: BarcodeScanRequest?
    /// What the scan sheet ended with; acted on in `scanSheetDismissed()`, because two sheets of one list never change at the same moment.
    private var pendingScanOutcome: BarcodeScanOutcome?
    /// Counts changes of the list, so the list redraws after a save or a delete.
    private(set) var revision = 0
    /// Called with the item of a chosen food and amount.
    let onItem: (MealItem) -> Void

    init(onItem: @escaping (MealItem) -> Void) {
        self.onItem = onItem
    }

    func listChanged() { revision += 1 }

    func startNewFood(suggestedName: String = "", withLabelPhoto: Bool = false) {
        edit = FoodEditSheet.Seed(suggestedName: suggestedName.trimmingCharacters(in: .whitespacesAndNewlines),
                                  startsWithLabelPhoto: withLabelPhoto)
    }

    func startEditing(_ food: FoodValue) { edit = FoodEditSheet.Seed(food: food, isExisting: true) }

    func startScanning() { barcodeScan = BarcodeScanRequest() }

    /// The scan sheet reports how it ended and closes; the follow-up sheet opens after it is gone.
    func finishScan(_ outcome: BarcodeScanOutcome) { pendingScanOutcome = outcome }

    func scanSheetDismissed() {
        guard let outcome = pendingScanOutcome else { return }
        pendingScanOutcome = nil
        switch outcome {
        case .ownFood(let food): amountFood = food
        case .newFood(let seed): edit = seed
        case .foodSaved: listChanged()
        }
    }
}

extension View {
    /// The sheets of the food list: amount and edit.
    func foodSheets(_ coordinator: FoodPickerCoordinator) -> some View {
        modifier(FoodSheetsModifier(coordinator: coordinator))
    }
}

private struct FoodSheetsModifier: ViewModifier {
    @Bindable var coordinator: FoodPickerCoordinator

    func body(content: Content) -> some View {
        content
            .sheet(item: $coordinator.amountFood) { food in
                FoodAmountSheet(food: food) { item in
                    coordinator.amountFood = nil
                    coordinator.onItem(item)
                }
            }
            .alert("Lebensmittel wurde inzwischen geändert oder gelöscht.", isPresented: $coordinator.showsDeleteConflict) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Prüfe die aktualisierte Liste, bevor du erneut löschst.")
            }
            .alert("Lebensmittel konnte nicht gelöscht werden.", isPresented: $coordinator.showsDeleteError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Versuche erneut, das Lebensmittel zu löschen.")
            }
            .sheet(item: $coordinator.edit, onDismiss: { coordinator.listChanged() }) { seed in
                FoodEditSheet(seed: seed) { _ in coordinator.listChanged() }
            }
            .sheet(item: $coordinator.onlineSearch) { request in
                ProductSearchSheet(request: request) { coordinator.listChanged() }
            }
            .sheet(item: $coordinator.barcodeScan, onDismiss: { coordinator.scanSheetDismissed() }) { _ in
                BarcodeScannerSheet { coordinator.finishScan($0) }
            }
    }
}

/// A button or navigation link can otherwise constrain the whole label, including the nutritional details.
struct FoodResultLabel<Details: View>: View {
    let name: String
    @ViewBuilder let details: () -> Details
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            details().font(.caption)
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
    }
}

/// The rows of "Meine Lebensmittel" in a form: the foods that match `query`, a button for a new food.
struct FoodPickerSection: View {
    let query: String
    let coordinator: FoodPickerCoordinator
    var suggestedName = ""

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        // Reading the revision makes the list follow a save or a delete.
        let _ = coordinator.revision
        let allFoods = environment.foods.foods()
        let results = FoodSearch.matching(allFoods, query: query)
        Section {
            Button("Neues Lebensmittel", systemImage: "plus") { coordinator.startNewFood(suggestedName: suggestedName) }
                .accessibilityIdentifier(AccessibilityID.Food.newButton)
            // Always there: a food that is already stored is found without a connection and without the consent.
            Button("Strichcode scannen", systemImage: "barcode.viewfinder") { coordinator.startScanning() }
                .accessibilityIdentifier(AccessibilityID.FoodLookup.scanRow)
            if environment.ai.isSignedIn {
                Button("Etikett fotografieren", systemImage: "camera") { coordinator.startNewFood(withLabelPhoto: true) }
            }
        }
        Section {
            if results.isEmpty {
                Text(allFoods.isEmpty ? "Hier erscheinen Lebensmittel, die du anlegst: mit Werten je 100 g, je 100 ml oder je Stück."
                                      : "Kein Lebensmittel passt zu deiner Suche.")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            ForEach(results) { food in
                Button { coordinator.amountFood = food } label: {
                    HStack {
                        FoodResultLabel(name: food.name) {
                            Text(food.summary()).foregroundStyle(.secondaryText)
                        }
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
                .listRowInsets(typeSize.isAccessibilitySize ? EdgeInsets(top: 12, leading: 8, bottom: 12, trailing: 8) : nil)
                .tint(.primary)
                .accessibilityIdentifier(AccessibilityID.Food.row)
                .swipeActions {
                    Button(role: .destructive) {
                        let result = environment.foods.delete(food, undo: environment.undo) { coordinator.listChanged() }
                        switch result {
                        case .success: break
                        case .conflict: coordinator.showsDeleteConflict = true
                        case .failed: coordinator.showsDeleteError = true
                        }
                        coordinator.listChanged()
                    } label: { Label("Löschen", systemImage: "trash") }
                    Button { coordinator.startEditing(food) } label: { Label("Bearbeiten", systemImage: "pencil") }
                        .tint(.accentColor)
                }
            }
            onlineSearchRow
        } footer: {
            Text("Tippe auf ein Lebensmittel und gib die Menge ein. Wische nach links, um es zu bearbeiten oder zu löschen.")
                .foregroundStyle(.secondaryText)
        }
    }
}

extension FoodPickerSection {
    /// "Online suchen: ‚…‘" below the own hits: a tap opens the search (and, without consent, the consent first). Nothing is sent while
    /// the words are typed. Without a connection or with fewer than three characters the row is greyed out and says why.
    @ViewBuilder
    var onlineSearchRow: some View {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            let offline = !environment.connectivity.isOnline
            let tooShort = words.count < ProductSearchRules.minimumQueryLength
            VStack(alignment: .leading, spacing: 2) {
                Button { coordinator.onlineSearch = OnlineSearchRequest(query: words) } label: {
                    if typeSize.isAccessibilitySize {
                        FormActionLabel("Online suchen: „\(words)“", systemImage: "globe")
                    } else {
                        Label("Online suchen: „\(words)“", systemImage: "globe")
                    }
                }
                .disabled(offline || tooShort)
                .accessibilityIdentifier(AccessibilityID.FoodLookup.searchRow)
                if offline {
                    Text("Keine Verbindung").font(.caption).foregroundStyle(.secondaryText)
                } else if tooShort {
                    Text("Gib mindestens \(ProductSearchRules.minimumQueryLength) Zeichen ein.").font(.caption).foregroundStyle(.secondaryText)
                }
            }
            .onAppear { environment.connectivity.start() }
        }
    }
}

/// Keep the source's missing values visible even though MealItem stores them as zero.
struct FoodAmountPreview {
    let item: MealItem
    let protein: Double?
    let carbs: Double?
    let fat: Double?

    init?(food: FoodValue, amount: Double?) {
        guard let amount, amount > 0, amount <= 10_000 else { return nil }
        let item = food.item(amount: amount)
        self.item = item
        protein = food.protein == nil ? nil : item.protein
        carbs = food.carbs == nil ? nil : item.carbs
        fat = food.fat == nil ? nil : item.fat
    }

    /// Keep a trace amount distinct from a measured zero.
    static func gramNumber(_ grams: Double, locale: Locale = .current) -> String {
        let minimum = 0.01
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)).locale(locale)
        if grams > 0, grams < minimum { return "< " + minimum.formatted(format) }
        return grams.formatted(format)
    }
}

/// The amount of a chosen food and the nutrients in that portion.
struct FoodAmountSheet: View {
    let food: FoodValue
    let onAdd: (MealItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double?

    init(food: FoodValue, onAdd: @escaping (MealItem) -> Void) {
        self.food = food
        self.onAdd = onAdd
        // The field reads its value once when it appears, so the amount is set before the first render.
        _amount = State(initialValue: food.reference.defaultAmount)
    }

    private func macroRow(_ title: LocalizedStringKey, grams: Double?) -> some View {
        LabeledContent {
            if let grams {
                Text("\(FoodAmountPreview.gramNumber(grams)) g")
            } else {
                Text("unbekannt").foregroundStyle(.secondaryText)
            }
        } label: {
            Text(title)
        }
    }

    var body: some View {
        let preview = FoodAmountPreview(food: food, amount: amount)
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(food.name)
                        Text(food.reference.text()).font(.caption).foregroundStyle(.secondaryText)
                    }
                    NutritionValueRow(title: Text("Menge"), unit: food.reference.amountUnit, value: $amount,
                                      identifier: AccessibilityID.Food.amountField)
                } footer: {
                    if preview == nil {
                        Text("Gib eine Menge über 0 und höchstens 10.000 ein.").foregroundStyle(.secondaryText)
                    }
                }
                if let preview {
                    Section("Für diese Menge") {
                        LabeledContent("Kalorien", value: IntakeFormat.kcal(preview.item.kcal, estimated: false))
                        macroRow("Eiweiß", grams: preview.protein)
                        macroRow("Kohlenhydrate", grams: preview.carbs)
                        macroRow("Fett", grams: preview.fat)
                    }
                }
                if food.hasGaps {
                    Section {
                        Text("Nicht alle Werte sind bekannt. Unbekannte Werte zählen nicht als 0.")
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Menge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.add) {
                        if let preview { onAdd(preview.item) }
                    }
                    .disabled(preview == nil)
                    .accessibilityIdentifier(AccessibilityID.Food.addButton)
                }
            }
        }
        .formSheetPresentation()
    }
}

/// "Lebensmittel hinzufügen" in the editing view of a meal: a search field and the list, as a sheet of its own.
struct FoodPickerSheet: View {
    let onItem: (MealItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var coordinator: FoodPickerCoordinator

    init(onItem: @escaping (MealItem) -> Void) {
        self.onItem = onItem
        _coordinator = State(initialValue: FoodPickerCoordinator(onItem: onItem))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(form: "Suchen: Lebensmittel", text: $query)
                            .accessibilityIdentifier(AccessibilityID.Food.searchField)
                        // A shortcut to the row "Strichcode scannen" below; the row is the one VoiceOver reads, so the icon is hidden from it.
                        Button { coordinator.startScanning() } label: {
                            Image(systemName: "barcode.viewfinder").frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHidden(true)
                        .accessibilityIdentifier(AccessibilityID.FoodLookup.scanIcon)
                    }
                }
                FoodPickerSection(query: query, coordinator: coordinator, suggestedName: query)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Meine Lebensmittel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } }
            }
            .foodSheets(coordinator)
        }
        .presentationDetents([.large])
        .undoCapsuleHost(.sheet)
    }
}
