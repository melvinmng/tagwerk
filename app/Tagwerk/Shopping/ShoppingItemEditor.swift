import Foundation
import Observation
import TagwerkCore

/// Draft and write state for editing one existing reminder.
@MainActor
@Observable
final class ShoppingItemEditor {
    private enum State {
        case editing, writing, finished
        case failed(String)
    }

    let item: ShoppingItem
    var name: String
    var quantity: String
    var categoryID: UUID?

    private let model: ShoppingModel
    private let initialCategoryID: UUID?
    private var state: State = .editing

    init(model: ShoppingModel, item: ShoppingItem) {
        self.model = model
        self.item = item
        self.name = item.name
        self.quantity = item.quantity ?? ""
        let categoryID = model.categoryID(of: item)
        self.categoryID = categoryID
        self.initialCategoryID = categoryID
    }

    var canEdit: Bool {
        switch state {
        case .editing, .failed: true
        case .writing, .finished: false
        }
    }

    var canSave: Bool {
        canEdit && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasChanges: Bool {
        hasReminderChanges || categoryID != initialCategoryID
    }

    private var hasReminderChanges: Bool {
        name != item.name || (!item.hasLongNotes && quantity != (item.quantity ?? ""))
    }

    var errorMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    func save() async -> Bool {
        guard canSave else { return false }
        let submittedCategory = categoryID
        return await perform(fallback: String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen.")) {
            if hasReminderChanges {
                try await model.update(id: item.id, name: name, quantity: quantity)
            }
            // Remember the category under the saved name, only after the reminder write has succeeded.
            if submittedCategory != initialCategoryID {
                model.setCategory(submittedCategory, forItemID: item.id)
            }
        }
    }

    func delete(undo: UndoCenter) async -> Bool {
        await perform(fallback: String(localized: "Löschen fehlgeschlagen. Bitte erneut versuchen.")) {
            try await model.delete(id: item.id, undo: undo)
        }
    }

    private func perform(fallback: String, operation: @MainActor () async throws -> Void) async -> Bool {
        guard canEdit else { return false }
        state = .writing
        do {
            try await operation()
            state = .finished
            return true
        } catch TaskWriteError.accessDenied {
            state = .failed(String(localized: "Kein Zugriff auf Erinnerungen"))
        } catch TaskWriteError.notFound {
            state = .failed(String(localized: "Der Artikel ist nicht mehr auf der Liste."))
        } catch {
            state = .failed(fallback)
        }
        return false
    }
}
