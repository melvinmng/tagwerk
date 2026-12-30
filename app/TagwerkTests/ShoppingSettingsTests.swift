import RemindersKit
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct ShoppingSettingsTests {
    private let shopping = ListInfo(id: "shopping", title: "Shopping", colorHex: nil, kind: .calDAV)
    private let replacement = ListInfo(id: "replacement", title: "Groceries", colorHex: nil, kind: .calDAV)

    @Test func deletedSelectionStaysSavedUntilTheUserChoosesAnotherList() async throws {
        let store = InMemoryReminderStore(lists: [shopping, replacement])
        let environment = try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                                             notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                             reminderStore: store)
        await environment.setShoppingList(shopping.id)
        store.listInfos = [replacement]

        let selection = ShoppingSettingsView.ListSelection(store: store)
        #expect(selection.warning(for: environment.settings.shoppingListID) == .unavailable)
        #expect(selection.writableLists == [replacement])
        #expect(environment.settings.shoppingListID == shopping.id)

        await environment.setShoppingList(replacement.id)
        #expect(environment.settings.shoppingListID == replacement.id)
        #expect(selection.warning(for: environment.settings.shoppingListID) == nil)
    }

    @Test func existingReadOnlySelectionGetsItsOwnWarningAndCannotBeChosen() {
        let readOnly = ListInfo(id: shopping.id, title: shopping.title, colorHex: nil, kind: .calDAV, isWritable: false)
        let store = InMemoryReminderStore(lists: [readOnly, replacement])
        let selection = ShoppingSettingsView.ListSelection(store: store)

        #expect(selection.warning(for: shopping.id) == .readOnly)
        #expect(selection.writableLists == [replacement])
        #expect(selection.warning(for: replacement.id) == nil)
        #expect(selection.warning(for: nil) == nil)
    }

    @Test(arguments: [AccessState.denied, .restricted, .notDetermined, .writeOnly])
    func missingFullAccessTakesPrecedenceOverListAvailability(accessState: AccessState) {
        let store = InMemoryReminderStore(lists: [replacement])
        store.accessState = accessState
        let selection = ShoppingSettingsView.ListSelection(store: store)

        #expect(selection.warning(for: shopping.id) == .noAppAccess)
        #expect(selection.warning(for: replacement.id) == .noAppAccess)
        #expect(selection.warning(for: nil) == .noAppAccess)
        #expect(selection.writableLists.isEmpty)
    }
}
