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
    private let snapshot: ShoppingModel.EditorSnapshot
    private let initialCategoryID: UUID?
    private var state: State = .editing

    init(model: ShoppingModel, item: ShoppingItem) {
        self.model = model
        self.item = item
        self.snapshot = model.editorSnapshot(for: item)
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
        snapshot.hasReminderChanges(name: name, quantity: quantity) || categoryID != initialCategoryID
    }

    var errorMessage: String? {
        if case .failed(let message) = state { return message }
        return nil
    }

    func save() async -> Bool {
        guard canSave else { return false }
        return await perform(fallback: String(localized: "Speichern fehlgeschlagen. Bitte erneut versuchen.")) {
            try await model.saveEdit(snapshot, name: name, quantity: quantity,
                                     category: categoryID == initialCategoryID ? .unchanged : .set(categoryID))
        }
    }

    func delete(undo: UndoCenter) async -> Bool {
        await perform(fallback: String(localized: "Löschen fehlgeschlagen. Bitte erneut versuchen.")) {
            try await model.delete(snapshot, undo: undo)
        }
    }

    private func perform(fallback: String, operation: @MainActor () async throws -> Void) async -> Bool {
        guard canEdit else { return false }
        state = .writing
        do {
            try await operation()
            state = .finished
            return true
        } catch ShoppingModel.EditorError.conflict {
            state = .failed(String(localized: "Der Artikel wurde geändert. Kopiere deine Änderungen und öffne den Artikel erneut."))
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
