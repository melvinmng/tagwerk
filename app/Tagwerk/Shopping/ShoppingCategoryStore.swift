import Foundation
import Observation
import SwiftData
import TagwerkCore

/// Categories of the shopping list and the learned assignments of item names to them.
/// The only place that writes `ShoppingCategory` and `ShoppingAssignment`.
@MainActor
@Observable
final class ShoppingCategoryStore {
    static let manualSource = "manual"
    static let aiSource = "ai"

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let saveCategoryChange: (ModelContext) throws -> Void
    @ObservationIgnored private var recordsCache: [ShoppingCategory]?
    @ObservationIgnored nonisolated(unsafe) private var didSaveObserver: (any NSObjectProtocol)?
    /// Bumped by every write, so views that read the categories follow.
    private(set) var revision = 0

    init(context: ModelContext, settings: AppSettings, now: @escaping () -> Date = Date.init,
         saveCategoryChange: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.saveCategoryChange = saveCategoryChange
        self.context = context
        self.settings = settings
        self.now = now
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
        recordsCache = nil
    }

    /// All categories by `sortIndex`, ties by creation date. Untouched built-in categories carry their name in the shopping
    /// list language (`ShoppingBuiltinCategory.displayName`), so everything that reads names here shows and sends that one.
    func categories() -> [ShoppingCategoryInfo] {
        _ = revision
        let language = shoppingLanguage
        return records().map { ShoppingCategoryInfo(id: $0.id, name: displayName(of: $0, in: language), sortIndex: $0.sortIndex,
                                                    builtinKey: $0.builtinKey) }
    }

    /// Name of the fixed section for items without a category, in the shopping list language.
    func otherName() -> String {
        ShoppingBuiltinCategory.otherName(in: shoppingLanguage)
    }

    /// Name key → assignment.
    func assignments() -> [String: ShoppingAssignmentInfo] {
        _ = revision
        let all = (try? context.fetch(FetchDescriptor<ShoppingAssignment>())) ?? []
        return Dictionary(all.map { ($0.nameKey, ShoppingAssignmentInfo(categoryID: $0.categoryID,
                                                                         isManual: $0.sourceRaw == Self.manualSource)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Creates the built-in categories once, named in the app language of this moment. Categories deleted
    /// later do not come back through this.
    func seedIfNeeded() {
        guard !settings.shoppingCategoriesSeeded else { return }
        settings.shoppingCategoriesSeeded = true
        if records().isEmpty {
            for (index, builtin) in ShoppingBuiltinCategory.allCases.enumerated() {
                context.insert(ShoppingCategory(name: builtin.localizedName, sortIndex: index, builtinKey: builtin.rawValue,
                                                createdAt: now()))
            }
        }
        save()
    }

    /// Adds a category at the end. Throws `ShoppingCategoryRules.NameError`.
    @discardableResult
    func add(name: String) throws -> ShoppingCategoryInfo {
        let existing = records()
        let validated = try ShoppingCategoryRules.validatedName(name, existing: existing.map(\.name),
                                                                alsoTaken: shownNames(of: existing), isNew: true)
        let record = ShoppingCategory(name: validated, sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1, createdAt: now())
        context.insert(record)
        save()
        return ShoppingCategoryInfo(id: record.id, name: record.name, sortIndex: record.sortIndex, builtinKey: nil)
    }

    /// Renames a category; a built-in one keeps its key, so the dictionary still sorts into it.
    func rename(_ id: UUID, to name: String) throws {
        let all = records()
        guard let record = all.first(where: { $0.id == id }) else { return }
        let others = all.filter { $0.id != id }
        record.name = try ShoppingCategoryRules.validatedName(name, existing: others.map(\.name),
                                                              alsoTaken: shownNames(of: others), isNew: false)
        save()
    }

    /// Moves categories like `Array.move(fromOffsets:toOffset:)` and renumbers all of them.
    func move(fromOffsets: IndexSet, toOffset: Int) {
        var ordered = records()
        let moving = fromOffsets.filter { ordered.indices.contains($0) }.map { ordered[$0] }
        guard !moving.isEmpty else { return }
        let target = toOffset - fromOffsets.filter { $0 < toOffset }.count
        for offset in fromOffsets.reversed() where ordered.indices.contains(offset) { ordered.remove(at: offset) }
        ordered.insert(contentsOf: moving, at: min(max(target, 0), ordered.count))
        for (index, record) in ordered.enumerated() { record.sortIndex = index }
        save()
    }

    /// Reminders stay untouched. Publish the deletion only once both record types have been saved.
    @discardableResult
    func delete(_ id: UUID, undo: UndoCenter? = nil, onRestore: @escaping @MainActor () -> Void = {}) -> Bool {
        do {
            let categories = try context.fetch(FetchDescriptor<ShoppingCategory>())
            guard let category = categories.first(where: { $0.id == id }) else { return false }
            let pointing = try context.fetch(FetchDescriptor<ShoppingAssignment>()).filter { $0.categoryID == id }
            let copy = ShoppingCategory(name: category.name, sortIndex: category.sortIndex,
                                        builtinKey: category.builtinKey, createdAt: category.createdAt)
            copy.id = id
            let title = displayName(of: category, in: shoppingLanguage)
            let removed = pointing.map {
                ShoppingAssignment(nameKey: $0.nameKey, categoryID: id, sourceRaw: $0.sourceRaw, updatedAt: $0.updatedAt)
            }
            try commitCategoryChange {
                for assignment in pointing { context.delete(assignment) }
                context.delete(category)
            }
            undo?.showDeletion(title) { [self, weak undo] in
                guard let undo else { return }
                undoDeletion(copy, assignments: removed, undo: undo, onRestore: onRestore)
            }
            return true
        } catch {
            return false
        }
    }

    private func undoDeletion(_ category: ShoppingCategory, assignments: [ShoppingAssignment],
                              undo: UndoCenter, onRestore: () -> Void) {
        do {
            let skipped = try restore(category, assignments: assignments)
            onRestore()
            let message = skipped == 0 ? displayName(of: category, in: shoppingLanguage)
                : String(localized: "Übersprungene Zuordnungen: \(skipped)")
            var notice = UndoCenter.Notice(title: message, action: {})
            notice.caption = "Kategorie wiederhergestellt"
            notice.showsAction = false
            undo.show(notice)
        } catch {
            let reason = (error as? ShoppingCategoryRules.NameError).map(ShoppingCategoriesView.message(for:))
                ?? String(localized: "Die Änderung konnte nicht gespeichert werden. Die bisherigen Werte bleiben erhalten.")
            var notice = UndoCenter.Notice(title: reason, action: {})
            notice.caption = "Kategorie nicht wiederhergestellt"
            notice.symbol = "exclamationmark.triangle.fill"
            notice.showsAction = false
            notice.titleLineLimit = nil
            undo.show(notice)
        }
    }

    private func restore(_ category: ShoppingCategory, assignments: [ShoppingAssignment]) throws -> Int {
        let current = try context.fetch(FetchDescriptor<ShoppingCategory>())
        guard !current.contains(where: {
            $0.id == category.id || (category.builtinKey != nil && $0.builtinKey == category.builtinKey)
        }) else { throw ShoppingCategoryRules.NameError.duplicate }
        let stored = current.map(\.name)
        let shown = shownNames(of: current)
        for name in Set([category.name, displayName(of: category, in: shoppingLanguage)]) {
            _ = try ShoppingCategoryRules.validatedName(name, existing: stored, alsoTaken: shown, isNew: true)
        }

        // An explicit choice of Other has a nil category ID but still occupies its name key.
        var taken = Set(try context.fetch(FetchDescriptor<ShoppingAssignment>()).map(\.nameKey))
        let available = assignments.filter { taken.insert($0.nameKey).inserted }
        try commitCategoryChange {
            context.insert(category)
            for assignment in available { context.insert(assignment) }
        }
        return assignments.count - available.count
    }

    private func commitCategoryChange(_ change: () -> Void) throws {
        // Keep earlier edits in the shared context outside the rollback boundary.
        if context.hasChanges { try context.save() }
        change()
        invalidateCache()
        do {
            try saveCategoryChange(context)
            revision += 1
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Appends the built-in categories that are missing; existing and own categories stay as they are.
    /// A built-in whose name is taken by another category, or that would exceed the limit, is left out.
    func restoreBuiltins() {
        var existing = records()
        for builtin in ShoppingBuiltinCategory.allCases where !existing.contains(where: { $0.builtinKey == builtin.rawValue }) {
            guard let name = try? ShoppingCategoryRules.validatedName(builtin.localizedName, existing: existing.map(\.name),
                                                                      alsoTaken: shownNames(of: existing), isNew: true) else { continue }
            let record = ShoppingCategory(name: name, sortIndex: (existing.map(\.sortIndex).max() ?? -1) + 1,
                                          builtinKey: builtin.rawValue, createdAt: now())
            context.insert(record)
            existing.append(record)
        }
        save()
    }

    /// Remembers the category of an item name. A suggestion (`manual == false`) never replaces a choice of the user.
    func assign(nameKey: String, to categoryID: UUID?, manual: Bool) {
        assign([(nameKey: nameKey, categoryID: categoryID, manual: manual)])
    }

    /// Batch version of `assign`: loads existing assignments once and saves once at the end.
    func assign(_ entries: [(nameKey: String, categoryID: UUID?, manual: Bool)]) {
        let valid = entries.filter { !$0.nameKey.isEmpty }
        guard !valid.isEmpty else { return }
        let existingAll = (try? context.fetch(FetchDescriptor<ShoppingAssignment>())) ?? []
        var byKey = Dictionary(grouping: existingAll, by: \.nameKey)
        let currentDate = now()
        var changed = false
        for entry in valid {
            let matching = byKey[entry.nameKey] ?? []
            if !entry.manual, matching.contains(where: { $0.sourceRaw == Self.manualSource }) { continue }
            let source = entry.manual ? Self.manualSource : Self.aiSource
            if let existing = matching.first {
                existing.categoryID = entry.categoryID
                existing.sourceRaw = source
                existing.updatedAt = currentDate
                for duplicate in matching.dropFirst() { context.delete(duplicate) }
                byKey[entry.nameKey] = [existing]
            } else {
                let inserted = ShoppingAssignment(nameKey: entry.nameKey, categoryID: entry.categoryID, sourceRaw: source, updatedAt: currentDate)
                context.insert(inserted)
                byKey[entry.nameKey] = [inserted]
            }
            changed = true
        }
        if changed { save() }
    }

    private var shoppingLanguage: VoiceLanguage { settings.contentLanguages.shoppingLanguage() }

    private func displayName(of record: ShoppingCategory, in language: VoiceLanguage) -> String {
        ShoppingBuiltinCategory.displayName(stored: record.name, builtinKey: record.builtinKey, language: language)
    }

    /// Shown names of `records`: a translated built-in occupies its stored and its shown name, so no other category can
    /// appear under the same name.
    private func shownNames(of records: [ShoppingCategory]) -> [String] {
        let language = shoppingLanguage
        return records.map { displayName(of: $0, in: language) }
    }

    private func records() -> [ShoppingCategory] {
        if let recordsCache { return recordsCache }
        let all = (try? context.fetch(FetchDescriptor<ShoppingCategory>())) ?? []
        let sorted = all.sorted { $0.sortIndex != $1.sortIndex ? $0.sortIndex < $1.sortIndex : $0.createdAt < $1.createdAt }
        recordsCache = sorted
        return sorted
    }

    private func save() {
        try? context.save()
        recordsCache = nil
        revision += 1
    }
}
