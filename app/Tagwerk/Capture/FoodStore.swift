import Foundation
import OSLog
import SwiftData
import TagwerkCore

/// Stores "Meine Lebensmittel" in SwiftData. The list stays on the device and is part of the backup.
@MainActor
final class FoodStore {
    private let container: ModelContainer
    private let logger = Logger(subsystem: "local.tagwerk", category: "food")
    private let now: () -> Date
    private let saveContext: (ModelContext) throws -> Void
    private var foodsCache: [FoodValue]?
    nonisolated(unsafe) private var didSaveObserver: (any NSObjectProtocol)?

    init(container: ModelContainer, now: @escaping () -> Date = { Date() },
         saveContext: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.container = container
        self.now = now
        self.saveContext = saveContext
        self.didSaveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.invalidateCache() }
            } else {
                Task { @MainActor in self?.invalidateCache() }
            }
        }
    }

    deinit {
        if let didSaveObserver { NotificationCenter.default.removeObserver(didSaveObserver) }
    }

    private func invalidateCache() {
        foodsCache = nil
    }

    /// All foods, sorted by name.
    func foods() -> [FoodValue] {
        if let foodsCache { return foodsCache }
        let context = makeContext()
        let records = (try? context.fetch(FetchDescriptor<FoodRecord>())) ?? []
        let sorted = records.map(\.value).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        foodsCache = sorted
        return sorted
    }

    /// The foods whose name contains every word of `query`; all foods for an empty query.
    func search(_ query: String) -> [FoodValue] { FoodSearch.matching(foods(), query: query) }

    func food(_ id: UUID) -> FoodValue? {
        let context = makeContext()
        return (try? context.fetch(descriptor(for: id)))?.first?.value
    }

    /// The food with this barcode, compared in its normalized form (a UPC-A code matches the EAN-13 code with a leading zero). When
    /// several foods carry the same code, the one created last wins. `nil` for an unknown or invalid code.
    func food(barcode: String) -> FoodValue? {
        guard let key = Barcode.comparisonKey(barcode) else { return nil }
        let context = makeContext()
        let descriptor = FetchDescriptor<FoodRecord>(predicate: #Predicate { $0.barcode != nil })
        let records = (try? context.fetch(descriptor)) ?? []
        return records
            .filter { $0.barcode.flatMap(Barcode.comparisonKey) == key }
            .max { $0.createdAt < $1.createdAt }?
            .value
    }

    var isEmpty: Bool {
        var descriptor = FetchDescriptor<FoodRecord>()
        descriptor.fetchLimit = 1
        return ((try? makeContext().fetchCount(descriptor)) ?? 0) == 0
    }

    enum WriteResult: Equatable {
        case success, conflict, failed
    }

    /// Insert only. An update requires the snapshot the user opened.
    @discardableResult
    func save(_ value: FoodValue) -> Bool {
        save(value, replacing: nil) == .success
    }

    func save(_ value: FoodValue, replacing original: FoodValue?) -> WriteResult {
        guard value.isValid else { return .failed }
        var food = value
        food.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = makeContext()
        do {
            let existing = try context.fetch(descriptor(for: food.id)).first
            // A missing record matches only a new draft. Equality includes the ID and source metadata.
            guard existing?.value == original else {
                invalidateCache()
                return .conflict
            }
            if let existing {
                existing.apply(food)
            } else {
                context.insert(FoodRecord(food, createdAt: now()))
            }
        } catch {
            logger.error("Looking up food before saving failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
        return persist(context) ? .success : .failed
    }

    func delete(_ original: FoodValue, undo: UndoCenter? = nil,
                onRestore: @escaping @MainActor () -> Void = {}) -> WriteResult {
        let context = makeContext()
        do {
            guard let existing = try context.fetch(descriptor(for: original.id)).first,
                  existing.value == original else {
                invalidateCache()
                return .conflict
            }
            let date = existing.createdAt
            context.delete(existing)
            guard persist(context) else { return .failed }
            undo?.showDeletion(original.name) { [self] in
                let context = makeContext()
                guard (try? context.fetchCount(descriptor(for: original.id))) == 0 else { return }
                context.insert(FoodRecord(original, createdAt: date))
                if persist(context) { onRestore() }
            }
            return .success
        } catch {
            logger.error("Looking up food before deletion failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    private func persist(_ context: ModelContext) -> Bool {
        do {
            try saveContext(context)
            invalidateCache()
            return true
        } catch {
            context.rollback()
            logger.error("Saving foods failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // Each operation sees committed data and can roll back without affecting edits in the app's main context.
    private func makeContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private func descriptor(for id: UUID) -> FetchDescriptor<FoodRecord> {
        FetchDescriptor(predicate: #Predicate { $0.id == id })
    }
}
