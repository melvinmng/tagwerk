import SwiftUI
import TagwerkCore

/// The sheet "Artikel": name, quantity, category and delete.
struct ShoppingItemSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var editor: ShoppingItemEditor
    @State private var showingDiscardAlert = false

    init(model: ShoppingModel, item: ShoppingItem) {
        _editor = State(initialValue: ShoppingItemEditor(model: model, item: item))
    }

    var body: some View {
        @Bindable var editor = editor
        let item = editor.item
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $editor.name)
                    if item.hasLongNotes {
                        LabeledContent("Menge") {
                            Text(verbatim: item.quantity ?? "").foregroundStyle(.secondaryText)
                        }
                    } else {
                        TextField(form: "Menge", text: $editor.quantity)
                    }
                } footer: {
                    if item.hasLongNotes { Text("Längere Notiz, in Erinnerungen bearbeiten").foregroundStyle(.secondaryText) }
                }
                Section {
                    Picker("Kategorie", selection: $editor.categoryID) {
                        ForEach(environment.shoppingCategories.categories()) { category in
                            Text(category.name).tag(UUID?.some(category.id))
                        }
                        Text(environment.shoppingCategories.otherName()).tag(UUID?.none)
                    }
                } footer: {
                    WrappingTextLabel(
                        text: editor.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? String(localized: "Die Kategorie gilt für jeden Artikel mit diesem Namen.")
                            : String(localized: "Die Kategorie gilt für alle Artikel mit dem Namen „\(editor.name)“."),
                        style: .footnote, color: UIColor(Color.secondaryText)
                    )
                }
                Section {
                    Button("Löschen", role: .destructive) {
                        Task {
                            if await editor.delete(undo: environment.undo) { dismiss() }
                        }
                    }
                }
            }
            .disabled(!editor.canEdit)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message = editor.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.redText)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.bar)
                }
            }
            .onChange(of: editor.errorMessage) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Artikel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if editor.hasChanges {
                            showingDiscardAlert = true
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(!editor.canEdit)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        Task {
                            if await editor.save() { dismiss() }
                        }
                    }
                    .disabled(!editor.canSave)
                }
            }
        }
        .interactiveDismissDisabled(!editor.canEdit || editor.hasChanges)
        .alert("Artikeländerungen verwerfen?", isPresented: $showingDiscardAlert) {
            Button("Verwerfen", role: .destructive) { dismiss() }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
        .formSheetPresentation()
    }
}
