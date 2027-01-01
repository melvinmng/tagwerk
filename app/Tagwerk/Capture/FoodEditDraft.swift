import Foundation
import TagwerkCore

/// The editable values and the one label scan that may still change them.
struct FoodEditDraft {
    enum ReferenceKind: String, CaseIterable, Identifiable {
        case per100g, per100ml, perPiece
        var id: String { rawValue }
    }

    struct Fields: Equatable {
        var name: String
        var referenceKind: ReferenceKind
        var pieceGrams: Double?
        var kcal: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        var nutrients: NutrientValues

        init(food: FoodValue?, suggestedName: String = "", energyUnknown: Bool = false) {
            name = food?.name ?? suggestedName
            switch food?.reference ?? .per100g {
            case .per100g: referenceKind = .per100g
            case .per100ml: referenceKind = .per100ml
            case .perPiece(let grams):
                referenceKind = .perPiece
                pieceGrams = grams
            }
            kcal = energyUnknown ? nil : food?.kcal
            protein = food?.protein
            carbs = food?.carbs
            fat = food?.fat
            nutrients = food?.nutrients ?? NutrientValues()
        }

        var reference: FoodReference {
            switch referenceKind {
            case .per100g: .per100g
            case .per100ml: .per100ml
            case .perPiece: .perPiece(grams: pieceGrams.flatMap { $0 > 0 ? $0 : nil })
            }
        }
    }

    private let initialFields: Fields
    var fields: Fields {
        // Count writes, even when a partial decimal still parses as nil. UI-only changes do not touch the fields.
        didSet {
            if scanID != nil { editedDuringScan = true }
        }
    }
    var showsFurtherNutrients: Bool
    /// Rebuild the decimal fields only when a reading is actually applied.
    private(set) var fieldRevision = 0
    var readFromLabel: Bool { fieldRevision > 0 }

    /// Applying a label also changes the source on save, even when every value matches the seed.
    var hasChanges: Bool { readFromLabel || fields != initialFields }

    private(set) var scanID: UUID?
    private var editedDuringScan = false
    private(set) var pendingReading: NutritionLabelReading?

    init(fields: Fields) {
        initialFields = fields
        self.fields = fields
        showsFurtherNutrients = fields.nutrients.hasAny
    }

    mutating func beginScan() -> UUID {
        let id = UUID()
        scanID = id
        editedDuringScan = false
        pendingReading = nil
        return id
    }

    mutating func cancelScan() {
        scanID = nil
        pendingReading = nil
    }

    mutating func receive(_ reading: NutritionLabelReading, for id: UUID) {
        guard scanID == id else { return }
        scanID = nil
        if editedDuringScan {
            pendingReading = reading
        } else {
            apply(reading)
        }
    }

    mutating func confirmReplacement() {
        guard let reading = pendingReading else { return }
        pendingReading = nil
        apply(reading)
    }

    private mutating func apply(_ reading: NutritionLabelReading) {
        var replacement = Fields(food: reading.food, energyUnknown: reading.energyUnknown)
        if !fields.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            replacement.name = fields.name
        }
        fields = replacement
        showsFurtherNutrients = fields.nutrients.hasAny
        fieldRevision += 1
    }
}
