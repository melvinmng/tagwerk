import RemindersKit
import SwiftUI
import TagwerkCore

/// The settings page "Einkaufsliste": which reminder list serves as the shopping list, the categories and
/// the consent for sorting with ChatGPT. It has no navigation stack of its own.
struct ShoppingSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var settings = environment.settings
        // EventKit is not observable. Read again after store changes and when returning from Settings.
        let _ = (environment.storeChangesHandled, scenePhase)
        let selection = ListSelection(store: environment.reminderStore)
        List {
            Section {
                ForEach(selection.writableLists) { list in
                    FormSelectionRow(title: Text(list.title), color: Color(hex: list.colorHex) ?? .accentColor,
                                     isSelected: settings.shoppingListID == list.id) {
                        Task {
                            let current = ListSelection(store: environment.reminderStore)
                            guard current.warning(for: list.id) == nil else { return }
                            await environment.setShoppingList(list.id)
                        }
                    }
                }
                FormSelectionRow(title: Text("Keine"), isSelected: settings.shoppingListID == nil) {
                    Task { await environment.setShoppingList(nil) }
                }
            } header: {
                Text("Liste")
                    .foregroundStyle(.secondaryText)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let warning = selection.warning(for: settings.shoppingListID) {
                        Text(warning.message).foregroundStyle(.secondaryText)
                    }
                    Text("Die gewählte Liste erscheint als Einkaufsliste. Ihre Einträge stehen nicht mehr unter „Aufgaben“, werden nicht eingeplant, zählen nicht im Wochenrückblick und lösen keine Tagwerk-Mitteilungen aus. In der App „Erinnerungen“ ändert sich nichts.").foregroundStyle(.secondaryText)
                }
            }
            Section {
                NavigationLink {
                    ShoppingCategoriesView(store: environment.shoppingCategories, model: environment.shopping)
                } label: {
                    LabeledContent("Kategorien verwalten") {
                        Text(verbatim: "\(environment.shoppingCategories.categories().count)")
                            .foregroundStyle(.secondaryText)
                    }
                }
            } header: {
                Text("Kategorien")
                    .foregroundStyle(.secondaryText)
            }
            Section {
                Toggle("Mit ChatGPT sortieren und übersetzen", isOn: $settings.hasShoppingSortConsent)
                Toggle("Rezepte mit ChatGPT lesen und übersetzen", isOn: $settings.shoppingRecipeConsent)
            } header: {
                Text("ChatGPT")
                    .foregroundStyle(.secondaryText)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sendet auf dein Tippen die Namen der offenen Artikel an ChatGPT, beim Sortieren auch die Namen deiner Kategorien. Fragst du den Assistenten nach der Einkaufsliste, gehen die Artikelnamen ebenfalls an ChatGPT.").foregroundStyle(.secondaryText)
                    Text("„Rezept hinzufügen“ sendet auf dein Tippen den Rezepttext oder die Fotos und die Namen deiner Kategorien, „Rezept mit ChatGPT anlegen“ nur den Rezepttext oder die Fotos. Bei einem Link geht nur der gelesene Text der Seite weg, nicht die Adresse. Eine Rezept-Notiz mit Zutaten und Zubereitung liest Tagwerk auf dem iPhone. „Übersetzen …“ in einer Rezept-Notiz sendet auf dein Tippen den Text dieser Notiz, ohne Anhänge. Schaltest du das aus, fragt Tagwerk beim nächsten Rezept erneut.").foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Einkaufsliste")
        .navigationBarTitleDisplayMode(.inline)
        .task { environment.shoppingCategories.seedIfNeeded() }
    }

    struct ListSelection {
        enum Warning: Equatable {
            case noAppAccess
            case unavailable
            case readOnly

            var message: LocalizedStringKey {
                switch self {
                case .noAppAccess: "Tagwerk hat keinen Zugriff auf Erinnerungen."
                case .unavailable: "Die gewählte Einkaufsliste ist nicht mehr verfügbar."
                case .readOnly: "Du hast keine Schreibrechte für die gewählte Einkaufsliste."
                }
            }
        }

        private let hasAccess: Bool
        private let lists: [ListInfo]

        @MainActor
        init(store: any ReminderStore) {
            hasAccess = store.accessState == .fullAccess
            lists = hasAccess ? store.lists() : []
        }

        var writableLists: [ListInfo] { lists.filter(\.isWritable) }

        func warning(for selectedID: String?) -> Warning? {
            guard hasAccess else { return .noAppAccess }
            guard let selectedID else { return nil }
            guard let list = lists.first(where: { $0.id == selectedID }) else { return .unavailable }
            return list.isWritable ? nil : .readOnly
        }
    }
}
