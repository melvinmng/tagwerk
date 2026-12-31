import Foundation
import Observation
import RemindersKit
import TagwerkCore

/// The shopping list: the reminders of the list chosen in the settings. The only place that reads and writes
/// its items; the page, the entry row, the assistant and the shortcut all use it. Items are never stored
/// locally, Apple Reminders stays the source of truth.
@MainActor
@Observable
final class ShoppingModel {
    enum State: Equatable {
        /// No list chosen.
        case noList
        /// The chosen list no longer exists in Reminders.
        case listMissing
        /// No full access to Reminders.
        case accessDenied
        case ready
    }

    /// The last saved quantity per open item in one submission.
    struct QuantityChange: Equatable {
        let name: String
        let quantity: String

        var feedback: String {
            String(localized: "Menge für \(name) auf \(quantity) geändert")
        }
    }

    /// Result of adding items.
    struct AddReport: Equatable {
        var added: [String] = []
        var reopened: [String] = []
        /// Includes quantity changes for callers that need all duplicate names in input order.
        var alreadyOnList: [String] = []
        var quantityChanges: [QuantityChange] = []
        var unchanged: [String] {
            let changed = Set(quantityChanges.map(\.name))
            return alreadyOnList.filter { !changed.contains($0) }
        }
        /// Names of open items whose quantity a recipe raised (EK4b); a second entry counts as added.
        var raised: [String] = []
        /// Names that could not be written.
        var failed: [String] = []
        var failedIndices: [Int] = []
        /// Text of the first failure.
        var errorMessage: String?
    }

    /// "Erledigt" shows items completed within this time before now.
    static let completedWindow: TimeInterval = 7 * 24 * 3600
    /// Names of items completed within this time before now are offered to Siri as article names.
    static let historyWindow: TimeInterval = 180 * 24 * 3600

    @ObservationIgnored private let store: any ReminderStore
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let categories: ShoppingCategoryStore
    @ObservationIgnored private let dictionary: ShoppingDictionary
    @ObservationIgnored private let now: () -> Date

    private(set) var state: State = .noList
    private(set) var listTitle: String?
    /// Open items in the order of the sections.
    private(set) var openItems: [ShoppingItem] = []
    /// Items completed within `completedWindow`, newest first.
    private(set) var completedItems: [ShoppingItem] = []
    private(set) var sections: [ShoppingSection] = []

    /// Called when the set of item names seen by `reload()` changed (first load included), so Siri can learn
    /// the new names. Not called when only quantities or the order changed.
    @ObservationIgnored var onNamesChanged: (() -> Void)?
    @ObservationIgnored private var nameSignature: Set<String>?

    @ObservationIgnored private var reloadID = 0
    @ObservationIgnored private var loadedListID: String?
    @ObservationIgnored private var openRecords: [ReminderRecord] = []
    @ObservationIgnored private var completedRecords: [ReminderRecord] = []

    init(store: any ReminderStore, settings: AppSettings, categories: ShoppingCategoryStore,
         dictionary: ShoppingDictionary = .bundled, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.settings = settings
        self.categories = categories
        self.dictionary = dictionary
        self.now = now
    }

    // MARK: Loading

    func reload() async {
        reloadID &+= 1
        let currentReloadID = reloadID
        func isCurrent(_ listID: String) -> Bool {
            currentReloadID == reloadID && store.accessState == .fullAccess && settings.shoppingListID == listID
        }

        // Settings can change before their reload starts. Follow the selection only until a newer reload takes over.
        while currentReloadID == reloadID {
            guard store.accessState == .fullAccess else { return clear(.accessDenied) }
            guard let listID = settings.shoppingListID else { return clear(.noList) }
            guard store.lists().contains(where: { $0.id == listID }) else { return clear(.listMissing) }
            let current = now()
            // The end lies slightly ahead, so an item completed this very moment is not cut off by clock rounding.
            let window = DateInterval(start: current.addingTimeInterval(-Self.completedWindow), end: current.addingTimeInterval(60))
            let open = await store.openReminders(in: [listID])
            guard isCurrent(listID) else { continue }
            let completed = await store.completedReminders(in: window, listIDs: [listID])
            guard isCurrent(listID) else { continue }
            guard let list = store.lists().first(where: { $0.id == listID }) else { return clear(.listMissing) }

            loadedListID = listID
            openRecords = open
            completedRecords = completed.sorted { ($0.completedAt ?? .distantPast, $0.id) > ($1.completedAt ?? .distantPast, $1.id) }
            state = .ready
            listTitle = list.title
            completedItems = completedRecords.map(Self.item)
            refreshSections()
            notifyIfNamesChanged()
            return
        }
    }

    /// Open and completed items of the shopping list with the date they were last touched; the source of the
    /// names Siri can speak. Reads further back than `completedItems`. Empty without access or list.
    func history() async -> [ShoppingHistoryEntry] {
        guard store.accessState == .fullAccess, let listID = settings.shoppingListID,
              store.lists().contains(where: { $0.id == listID }) else { return [] }
        let current = now()
        let window = DateInterval(start: current.addingTimeInterval(-Self.historyWindow), end: current.addingTimeInterval(60))
        let open = await store.openReminders(in: [listID])
        let completed = await store.completedReminders(in: window, listIDs: [listID])
        return (open + completed).map { record in
            ShoppingHistoryEntry(name: record.title, date: [record.completedAt, record.createdAt].compactMap { $0 }.max())
        }
    }

    private func notifyIfNamesChanged() {
        let signature = Set((openRecords + completedRecords).map { ShoppingName.key($0.title) })
        guard signature != nameSignature else { return }
        nameSignature = signature
        onNamesChanged?()
    }

    /// Sorts the open items into sections again, e.g. after categories or assignments changed.
    func refreshSections() {
        let currentCategories = categories.categories()
        sections = ShoppingSections.make(open: openRecords.map(Self.item), assignments: categories.assignments(),
                                         categories: currentCategories, dictionary: dictionary)
        openItems = sections.flatMap(\.items)
    }

    /// The category the item is shown under; `nil` is "Sonstiges".
    func categoryID(of item: ShoppingItem) -> UUID? {
        ShoppingClassifier.categoryID(forKey: ShoppingName.key(item.name), assignments: categories.assignments(),
                                      categories: categories.categories(), dictionary: dictionary)
    }

    /// Name of the category the item is shown under; `nil` is "Sonstiges".
    func categoryName(of item: ShoppingItem) -> String? {
        guard let id = categoryID(of: item) else { return nil }
        return categories.categories().first { $0.id == id }?.name
    }

    /// Name of the fixed section for items without a category, in the shopping list language.
    func otherCategoryName() -> String { categories.otherName() }

    func sectionTitle(for categoryID: UUID?) -> String {
        guard let categoryID else { return otherCategoryName() }
        return categories.categories().first { $0.id == categoryID }?.name ?? otherCategoryName()
    }

    /// Permissions and the selected list can change before the next reload clears the visible rows.
    var canShareOpenItems: Bool {
        guard state == .ready, !sections.isEmpty, let listID = settings.shoppingListID else { return false }
        return store.accessState == .fullAccess && openRecords.first?.listID == listID
    }

    var shareText: ShoppingShareText? {
        guard canShareOpenItems else { return nil }
        return ShoppingShareText(sections: sections) { sectionTitle(for: $0) }
    }

    /// Category name of every open item that has one, read from the sections already sorted and one fetch of the
    /// categories; items in "Sonstiges" are missing.
    func categoryNamesByItemID() -> [String: String] {
        let names = Dictionary(categories.categories().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var result: [String: String] = [:]
        for section in sections {
            guard let id = section.categoryID, let name = names[id] else { continue }
            for item in section.items { result[item.id] = name }
        }
        return result
    }

    private func clear(_ newState: State) {
        loadedListID = nil
        state = newState
        listTitle = nil
        openRecords = []
        completedRecords = []
        openItems = []
        completedItems = []
        sections = []
        notifyIfNamesChanged()
    }

    private static func item(_ record: ReminderRecord) -> ShoppingItem {
        let notes = ShoppingItem.quantity(fromNotes: record.notes)
        return ShoppingItem(id: record.id, name: record.title, quantity: notes.quantity, isCompleted: record.isCompleted,
                            completedAt: record.completedAt, createdAt: record.createdAt, hasLongNotes: notes.hasLongNotes)
    }

    // MARK: Adding

    /// What `add` does with an open item of the same name.
    enum ExistingItemPolicy {
        /// The item stays and a given quantity replaces its quantity (the input bar, Siri, the assistant).
        case replaceQuantity
        /// A recipe (EK4b): the quantity is raised by the given one when the two can be added; otherwise a second entry of the
        /// same name is made. An item whose notes hold more than the quantity line is never overwritten, it gets the second
        /// entry as well. The decimal separator of a raised quantity follows `locale`.
        case raiseOrAppend(locale: Locale)
    }

    // A yield between writes must not let another add start with a stale list snapshot.
    @ObservationIgnored private var adding = false
    @ObservationIgnored private var waitingAdds: [CheckedContinuation<Void, Never>] = []

    /// Adds items without creating duplicates: an open item of the same name stays (with `existing` deciding what happens to
    /// its quantity), a recently completed one is reopened, anything else becomes a new plain reminder.
    /// A caller that loaded the list just before passes `reloadFirst: false` to save the second read.
    func add(_ items: [ParsedItem], reloadFirst: Bool = true, existing policy: ExistingItemPolicy = .replaceQuantity,
             progress: ((Int) -> Void)? = nil) async -> AddReport {
        let requestedListID = settings.shoppingListID
        let queued = adding
        if queued {
            await withCheckedContinuation { waitingAdds.append($0) }
        }
        adding = true
        defer {
            if waitingAdds.isEmpty { adding = false }
            else { waitingAdds.removeFirst().resume() }
        }
        if reloadFirst || queued { await reload() }
        var report = AddReport()
        guard state == .ready, let listID = settings.shoppingListID else {
            report.failed = items.map(\.name)
            report.failedIndices = Array(items.indices)
            report.errorMessage = state == .accessDenied
                ? TaskListModel.message(for: TaskWriteError.accessDenied)
                : String(localized: "Es ist keine Einkaufsliste eingerichtet.")
            return report
        }
        // A refresh may have followed a new selection while this submission was waiting.
        guard requestedListID == listID, loadedListID == listID, store.accessState == .fullAccess else {
            report.failed = items.map(\.name)
            report.failedIndices = Array(items.indices)
            report.errorMessage = String(localized: "Die ursprüngliche Einkaufsliste ist nicht mehr ausgewählt oder verfügbar.")
            return report
        }
        // The loaded state is carried along item by item, so a name given twice in one input is created once.
        var open = Dictionary(openRecords.map { (ShoppingName.key($0.title), $0) }, uniquingKeysWith: { first, _ in first })
        var completed = Dictionary(completedRecords.map { (ShoppingName.key($0.title), $0) }, uniquingKeysWith: { first, _ in first })
        for (index, item) in items.enumerated() {
            if index > 0, index.isMultiple(of: 12) {
                progress?(index)
                await Task.yield()
            }
            guard !Task.isCancelled, settings.shoppingListID == listID, loadedListID == listID, store.accessState == .fullAccess else {
                report.failed += items[index...].map(\.name)
                report.failedIndices += index..<items.count
                report.errorMessage = Task.isCancelled ? String(localized: "Abgebrochen.")
                    : store.accessState != .fullAccess ? TaskListModel.message(for: TaskWriteError.accessDenied)
                    : String(localized: "Die Einkaufsliste wurde geändert.")
                break
            }
            let key = ShoppingName.key(item.name)
            guard !key.isEmpty else {
                report.failed.append(item.name)
                report.failedIndices.append(index)
                continue
            }
            do {
                if let existing = open[key] {
                    switch policy {
                    case .replaceQuantity:
                        let saved = try settingQuantity(item.quantity, on: existing, reopening: false)
                        open[key] = saved
                        if let quantity = ShoppingItem.quantity(fromNotes: saved.notes).quantity,
                           quantity != ShoppingItem.quantity(fromNotes: existing.notes).quantity {
                            report.quantityChanges.removeAll { $0.name == existing.title }
                            report.quantityChanges.append(QuantityChange(name: existing.title, quantity: quantity))
                        }
                        report.alreadyOnList.append(existing.title)
                    case .raiseOrAppend(let locale):
                        let listed = ShoppingItem.quantity(fromNotes: existing.notes)
                        switch ShoppingQuantity.merge(existing: listed.quantity, added: item.quantity, hasLongNotes: listed.hasLongNotes,
                                                      locale: locale) {
                        case .keep:
                            report.alreadyOnList.append(existing.title)
                        case .raise(let total):
                            var raised = existing
                            raised.notes = total
                            open[key] = try store.save(raised, recurrence: .unchanged)
                            report.raised.append(existing.title)
                        case .secondEntry:
                            // The first entry stays the one the name stands for; the new one only carries the recipe's quantity.
                            _ = try store.create(title: item.name, notes: item.quantity, due: nil, ekPriority: 0, listID: listID,
                                                 recurrence: nil)
                            report.added.append(item.name)
                        }
                    }
                } else if let existing = completed[key] {
                    open[key] = try settingQuantity(item.quantity, on: existing, reopening: true)
                    completed[key] = nil
                    report.reopened.append(existing.title)
                } else {
                    open[key] = try store.create(title: item.name, notes: item.quantity, due: nil, ekPriority: 0, listID: listID,
                                                 recurrence: nil)
                    report.added.append(item.name)
                }
            } catch {
                report.failed.append(item.name)
                report.failedIndices.append(index)
                if report.errorMessage == nil { report.errorMessage = TaskListModel.message(for: error) }
            }
        }
        await reload()
        return report
    }

    /// Saves only when something changes. Notes with more than the quantity line are never overwritten.
    private func settingQuantity(_ quantity: String?, on record: ReminderRecord, reopening: Bool) throws -> ReminderRecord {
        var changed = record
        if reopening { changed.isCompleted = false }
        if let quantity, !ShoppingItem.quantity(fromNotes: record.notes).hasLongNotes { changed.notes = quantity }
        guard changed != record else { return record }
        return try store.save(changed, recurrence: .unchanged)
    }

    // MARK: Changing

    /// Marks the item completed; it is never deleted by this. An item that was open is offered for "Rückgängig" (`onUndoOffered`).
    func checkOff(id: String) async throws {
        var record = try shoppingRecord(id)
        // The search or list can still show an open row after a write from another surface.
        guard !record.isCompleted else {
            await reload()
            return
        }
        record.isCompleted = true
        let saved = try store.save(record, recurrence: .unchanged)
        // The write has succeeded, so the offer is made before the list is read again: the capsule does not wait for the reload.
        offerUndo(of: saved)
        await reload()
    }

    // MARK: Undoing a check-off

    /// What the capsule of a check-off shows: the item name and the token of the offer (the notice carries the same one).
    struct UndoOffer: Equatable {
        let token: UUID
        let title: String
    }

    /// The item the capsule "Rückgängig" reopens, with the token of its offer.
    private struct CheckedOff {
        let token: UUID
        let id: String
    }

    /// Called when an item was checked off; the app hands the offer to the central capsule (`UndoCenter`), which owns the timer.
    @ObservationIgnored var onUndoOffered: ((UndoOffer) -> Void)?
    @ObservationIgnored private var lastCheckedOff: CheckedOff?
    /// The undo action is synchronous. Callers that own a short-lived store can await its final refresh before releasing it.
    @ObservationIgnored private(set) var reloadAfterDeletionUndo: Task<Void, Never>?
    /// The reason "Rückgängig" could not reopen the item; the page shows it and clears it, like the notices of the translation.
    var undoFailure: String?

    private func offerUndo(of record: ReminderRecord) {
        let token = UUID()
        lastCheckedOff = CheckedOff(token: token, id: record.id)
        onUndoOffered?(UndoOffer(token: token, title: record.title))
    }

    /// "Rückgängig": reopens the item the offer with `token` was made for. Only that offer counts; a newer one or a lapsed one
    /// does nothing. The reminder is the same one, so the item returns to its place: the section follows its name and the order inside
    /// the section its creation date, neither of which the check-off changed. An item that is open again meanwhile stays as it is.
    /// An item that was removed meanwhile cannot come back; the reason is in `undoFailure`.
    func undoCheckOff(token: UUID) async {
        guard let pending = lastCheckedOff, pending.token == token else { return }
        lastCheckedOff = nil
        do {
            var record = try shoppingRecord(pending.id)
            if record.isCompleted {
                record.isCompleted = false
                _ = try store.save(record, recurrence: .unchanged)
            }
        } catch TaskWriteError.notFound {
            undoFailure = String(localized: "Der Artikel ist nicht mehr auf der Liste.")
        } catch {
            undoFailure = TaskListModel.message(for: error)
        }
        await reload()
    }

    /// The capsule of the offer with `token` ran out or was replaced: "Rückgängig" is no longer available for it.
    func expireUndo(token: UUID) {
        guard lastCheckedOff?.token == token else { return }
        lastCheckedOff = nil
    }

    /// Result of checking off several items; names for the items that were checked off, ids for the others.
    struct CheckOffReport: Equatable {
        var checkedOff: [String] = []
        var notFound: [String] = []
    }

    /// Checks off several items: every item is saved, then the list is read once. An id outside the shopping list
    /// or a failed write lands in `notFound` and does not stop the rest.
    func checkOff(ids: [String]) async -> CheckOffReport {
        var report = CheckOffReport()
        for id in ids {
            do {
                var record = try shoppingRecord(id)
                record.isCompleted = true
                _ = try store.save(record, recurrence: .unchanged)
                report.checkedOff.append(record.title)
            } catch {
                report.notFound.append(id)
            }
        }
        if !ids.isEmpty { await reload() }
        return report
    }

    func reopen(id: String) async throws {
        var record = try shoppingRecord(id)
        record.isCompleted = false
        _ = try store.save(record, recurrence: .unchanged)
        await reload()
    }

    enum EditorError: Error {
        case conflict
    }

    struct EditorSnapshot {
        fileprivate let item: ShoppingItem
        fileprivate let record: ReminderRecord?

        func hasReminderChanges(name: String, quantity: String) -> Bool {
            name != item.name || (!item.hasLongNotes && quantity != (item.quantity ?? ""))
        }
    }

    /// Keep the full notes and original list even if a reload replaces the displayed records.
    func editorSnapshot(for item: ShoppingItem) -> EditorSnapshot {
        let records = item.isCompleted ? completedRecords : openRecords
        return EditorSnapshot(item: item, record: records.first { $0.id == item.id })
    }

    private func currentRecord(for snapshot: EditorSnapshot) throws -> ReminderRecord {
        let current = try shoppingRecord(snapshot.item.id)
        guard let original = snapshot.record, original.listID == current.listID,
              Self.item(current) == snapshot.item, original.notes == current.notes else {
            throw EditorError.conflict
        }
        return current
    }

    func saveEdit(_ snapshot: EditorSnapshot, name: String, quantity: String, category: FieldChange<UUID?>) async throws {
        var record = try currentRecord(for: snapshot)
        let needsWrite = snapshot.hasReminderChanges(name: name, quantity: quantity)
        if needsWrite {
            record = try saveChanges(to: record, name: name, quantity: quantity)
        }
        // Use the returned title before reload can suspend or replace the list.
        if case .set(let categoryID) = category {
            categories.assign(nameKey: ShoppingName.key(record.title), to: categoryID, manual: true)
            if !needsWrite { refreshSections() }
        }
        if needsWrite { await reload() }
    }

    /// Renames the item and sets its quantity. The quantity is ignored when the notes hold more than one line.
    func update(id: String, name: String, quantity: String?) async throws {
        _ = try saveChanges(to: shoppingRecord(id), name: name, quantity: quantity)
        await reload()
    }

    private func saveChanges(to original: ReminderRecord, name: String, quantity: String?) throws -> ReminderRecord {
        var record = original
        // A quantity-only edit must preserve the full title of a manually named recipe ingredient.
        if name != record.title {
            let trimmedName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ShoppingInputParser.maxNameLength))
            if !trimmedName.isEmpty { record.title = trimmedName }
        }
        if !ShoppingItem.quantity(fromNotes: record.notes).hasLongNotes {
            let trimmedQuantity = quantity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            record.notes = trimmedQuantity.isEmpty ? nil : trimmedQuantity
        }
        return try store.save(record, recurrence: .unchanged)
    }

    // MARK: Renaming

    /// One item that was renamed.
    struct Renamed: Equatable {
        var id: String
        var listID: String
        var oldName: String
        var newName: String
    }

    /// What `rename` did.
    struct RenameReport: Equatable {
        var renamed: [Renamed] = []
        /// Items changed, checked off or deleted since the preview, or whose new name is on the list by now.
        var skipped = 0
        var failed = 0
        /// Text of the first write error.
        var errorMessage: String?
    }

    /// Writes the new titles of open items, as a translation proposed them. Blocked changes are ignored. The list is read first,
    /// so duplicates are checked against its current state; then every reminder is read fresh and written on its own, and a
    /// failure does not stop the rest. Only the title is written: notes, due date, completion and recurrence stay. An item
    /// keeps its section: when the dictionary would file the new name elsewhere, the category of the old name is remembered for
    /// the new one. Nothing is ever deleted or merged.
    func rename(_ changes: [ShoppingTranslationPlan.Change]) async -> RenameReport {
        var report = RenameReport()
        let applicable = changes.filter { $0.blocked == nil }
        guard !applicable.isEmpty else { return report }
        await reload()
        guard state == .ready else {
            report.failed = applicable.count
            report.errorMessage = state == .accessDenied
                ? TaskListModel.message(for: TaskWriteError.accessDenied)
                : String(localized: "Es ist keine Einkaufsliste eingerichtet.")
            return report
        }
        // Name key of every open item, carried along from rename to rename. Items that rename to the same name go together.
        var keyByID = Dictionary(openRecords.map { ($0.id, ShoppingName.key($0.title)) }, uniquingKeysWith: { first, _ in first })
        let targetByID = Dictionary(applicable.map { ($0.itemID, ShoppingName.key($0.newName)) }, uniquingKeysWith: { first, _ in first })
        var assignments = categories.assignments()
        let allCategories = categories.categories()
        var pendingAssignments: [(nameKey: String, categoryID: UUID?, manual: Bool)] = []
        for change in applicable {
            let oldKey = ShoppingName.key(change.oldName)
            let newKey = ShoppingName.key(change.newName)
            do {
                var record = try shoppingRecord(change.itemID)
                guard !record.isCompleted, ShoppingName.key(record.title) == oldKey,
                      !keyByID.contains(where: { $0.key != change.itemID && $0.value == newKey && targetByID[$0.key] != newKey })
                else {
                    report.skipped += 1
                    continue
                }
                let section = categoryToKeep(oldKey: oldKey, newKey: newKey, assignments: assignments, categories: allCategories)
                let originalTitle = record.title
                record.title = String(change.newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(ShoppingInputParser.maxNameLength))
                let saved = try store.save(record, recurrence: .unchanged)
                keyByID[change.itemID] = newKey
                if let section {
                    pendingAssignments.append((nameKey: newKey, categoryID: section.id, manual: section.isManual))
                    assignments[newKey] = ShoppingAssignmentInfo(categoryID: section.id, isManual: section.isManual)
                }
                report.renamed.append(Renamed(id: saved.id, listID: saved.listID, oldName: originalTitle, newName: saved.title))
            } catch TaskWriteError.notFound {
                report.skipped += 1
            } catch {
                report.failed += 1
                if report.errorMessage == nil { report.errorMessage = TaskListModel.message(for: error) }
            }
        }
        categories.assign(pendingAssignments)
        await reload()
        return report
    }

    /// The category of `oldKey` to give `newKey`, when the new name would be filed under another one and has no assignment of
    /// its own: a translated item stays in its section.
    private func categoryToKeep(oldKey: String, newKey: String, assignments: [String: ShoppingAssignmentInfo],
                                categories all: [ShoppingCategoryInfo]) -> (id: UUID?, isManual: Bool)? {
        guard assignments[newKey] == nil else { return nil }
        let oldCategory = ShoppingClassifier.categoryID(forKey: oldKey, assignments: assignments, categories: all, dictionary: dictionary)
        let newCategory = ShoppingClassifier.categoryID(forKey: newKey, assignments: assignments, categories: all, dictionary: dictionary)
        guard oldCategory != newCategory else { return nil }
        return (oldCategory, assignments[oldKey]?.isManual == true)
    }

    struct UndoRenameReport: Equatable {
        var restored = 0
        var skipped = 0
        var failed = 0
    }

    /// Compare the saved title directly. The duplicate key would hide changes to case, accents and spacing.
    func undoRename(_ renamed: [Renamed]) async -> UndoRenameReport {
        var report = UndoRenameReport()
        for entry in renamed {
            do {
                var record = try shoppingRecord(entry.id)
                guard record.listID == entry.listID, !record.isCompleted, record.title == entry.newName else {
                    report.skipped += 1
                    continue
                }
                record.title = entry.oldName
                _ = try store.save(record, recurrence: .unchanged)
                report.restored += 1
            } catch TaskWriteError.notFound {
                report.skipped += 1
            } catch {
                report.failed += 1
            }
        }
        if !renamed.isEmpty { await reload() }
        return report
    }

    func delete(_ snapshot: EditorSnapshot, undo: UndoCenter) async throws {
        let current = try currentRecord(for: snapshot)
        // Deletion also removes fields that are not editable in the sheet.
        guard current == snapshot.record else { throw EditorError.conflict }
        try deleteRecord(current, undo: undo)
        await reload()
    }

    func delete(id: String, undo: UndoCenter? = nil) async throws {
        try deleteRecord(shoppingRecord(id), undo: undo)
        await reload()
    }

    private func deleteRecord(_ item: ReminderRecord, undo: UndoCenter?) throws {
        try store.delete(id: item.id)
        offerDeletionUndo([item], undo: undo)
    }

    /// Keep a single offer for a whole action. Only records actually removed by this action belong to it.
    private func offerDeletionUndo(_ deleted: [ReminderRecord], undo: UndoCenter?, didRestore: @escaping @MainActor () -> Void = {}) {
        guard let first = deleted.first, let undo else { return }
        let title = deleted.count == 1 ? first.title : String(localized: "\(deleted.count) Artikel")
        undo.showDeletion(title) { [self] in
            do {
                guard store.accessState == .fullAccess else { throw TaskWriteError.accessDenied }
                guard first.listID == settings.shoppingListID, store.lists().contains(where: { $0.id == first.listID }) else {
                    throw TaskWriteError.failed(String(localized: "Die ursprüngliche Einkaufsliste ist nicht mehr ausgewählt oder verfügbar."))
                }
                for item in deleted where store.reminder(id: item.id) == nil {
                    do { try store.restoreDeleted(item) }
                    catch { undoFailure = TaskListModel.message(for: error) }
                }
            } catch {
                undoFailure = TaskListModel.message(for: error)
            }
            reloadAfterDeletionUndo = Task { [weak self] in
                guard let self else { return }
                await self.reload()
                didRestore()
            }
        }
    }

    /// The start of "all time" for completed items. Not `Date.distantPast`: EventKit may refuse a range that wide.
    private static let beginningOfTime = Date(timeIntervalSince1970: 0)

    private func allCompletedRecords(in listID: String) async -> [ReminderRecord] {
        let interval = DateInterval(start: Self.beginningOfTime, end: now().addingTimeInterval(60))
        return await store.completedReminders(in: interval, listIDs: [listID])
    }

    /// How many completed items the shopping list holds, also those older than the "Erledigt" section shows.
    func allCompletedCount() async -> Int {
        guard store.accessState == .fullAccess, let listID = settings.shoppingListID,
              store.lists().contains(where: { $0.id == listID }) else { return 0 }
        return await allCompletedRecords(in: listID).count
    }

    enum DeletionScope {
        case completed
        case entireList
    }

    /// The question and the destructive button must refer to the same set, even across a reload.
    struct DeletionPlan {
        let scope: DeletionScope
        let listID: String
        let itemIDs: Set<String>
        let completedCount: Int

        var count: Int { itemIDs.count }
    }

    private func canDelete(in listID: String) -> Bool {
        loadedListID == listID && settings.shoppingListID == listID && store.accessState == .fullAccess
            && store.lists().contains { $0.id == listID && $0.isWritable }
    }

    /// Read both sets from the original list. An item checked off between reads can occur in both.
    func prepareDeletion(_ scope: DeletionScope, in listID: String) async -> DeletionPlan? {
        guard canDelete(in: listID) else { return nil }
        var ids = Set<String>()
        if scope == .entireList {
            let open = await store.openReminders(in: [listID])
            guard canDelete(in: listID) else { return nil }
            ids.formUnion(open.map(\.id))
        }
        let completed = await allCompletedRecords(in: listID)
        guard canDelete(in: listID) else { return nil }
        ids.formUnion(completed.map(\.id))
        return DeletionPlan(scope: scope, listID: listID, itemIDs: ids, completedCount: completed.count)
    }

    /// Each confirmed ID contributes to exactly one outcome. Later additions are outside the plan.
    struct DeletionReport: Equatable {
        var deleted = 0
        var skipped = 0
        var failed = 0
    }

    /// Immediate actions for callers without a confirmation dialog.
    @discardableResult
    func removeAllCompleted(undo: UndoCenter? = nil, didRestore: @escaping @MainActor () -> Void = {}) async -> DeletionReport {
        guard let listID = settings.shoppingListID else { return DeletionReport() }
        if state != .ready { await reload() }
        guard let plan = await prepareDeletion(.completed, in: listID) else { return DeletionReport() }
        return await remove(plan, undo: undo, didRestore: didRestore)
    }

    @discardableResult
    func clearList(undo: UndoCenter? = nil, didRestore: @escaping @MainActor () -> Void = {}) async -> DeletionReport {
        guard state == .ready, let listID = settings.shoppingListID,
              let plan = await prepareDeletion(.entireList, in: listID) else { return DeletionReport() }
        return await remove(plan, undo: undo, didRestore: didRestore)
    }

    @discardableResult
    func remove(_ plan: DeletionPlan, undo: UndoCenter? = nil, didRestore: @escaping @MainActor () -> Void = {}) async -> DeletionReport {
        guard canDelete(in: plan.listID) else { return DeletionReport(skipped: plan.count) }
        var deleted: [ReminderRecord] = []
        var skipped = 0
        var failed = 0
        for id in plan.itemIDs {
            do {
                let fresh = try shoppingRecord(id)
                guard fresh.id == id, fresh.listID == plan.listID, plan.scope == .entireList || fresh.isCompleted else {
                    skipped += 1
                    continue
                }
                try store.delete(id: id)
                deleted.append(fresh)
            } catch TaskWriteError.notFound {
                // A reminder may disappear between the fresh lookup and the delete.
                skipped += 1
            } catch {
                failed += 1
            }
        }
        offerDeletionUndo(deleted, undo: undo, didRestore: didRestore)
        await reload()
        return DeletionReport(deleted: deleted.count, skipped: skipped, failed: failed)
    }

    /// Remembers the category for the item's name; it then applies to every item of that name.
    func setCategory(_ categoryID: UUID?, forItemID id: String) {
        guard let item = (openItems + completedItems).first(where: { $0.id == id }) else { return }
        categories.assign(nameKey: ShoppingName.key(item.name), to: categoryID, manual: true)
        refreshSections()
    }

    /// The fresh reminder, but only if it lies in the shopping list: no write of this model may reach another list.
    private func shoppingRecord(_ id: String) throws -> ReminderRecord {
        guard store.accessState == .fullAccess else { throw TaskWriteError.accessDenied }
        guard let listID = settings.shoppingListID, let record = store.reminder(id: id), record.listID == listID else {
            throw TaskWriteError.notFound
        }
        return record
    }
}
