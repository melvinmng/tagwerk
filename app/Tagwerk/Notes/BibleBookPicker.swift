import SwiftUI
import TagwerkCore

/// "Anderes …" of the start sheet: all 66 books in "Altes Testament" and "Neues Testament" with a search field that also
/// finds abbreviations ("Offb", "1 Kor"). The caller closes the list after `onSelect`.
struct BibleBookPicker: View {
    let selected: BibleBook
    let onSelect: (BibleBook) -> Void
    @Environment(\.locale) private var locale
    @State private var searchText = ""

    var body: some View {
        let books = BibleBooks.search(searchText)
        List {
            section("Altes Testament", books.filter(\.isOldTestament))
            section("Neues Testament", books.filter { !$0.isOldTestament })
            if books.isEmpty {
                WrappingTextLabel(text: String(localized: "Kein Buch gefunden."), color: UIColor(Color.secondaryText))
            }
        }
        .adaptiveListSearch(text: $searchText, prompt: Text("Suchen"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Buch")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ books: [BibleBook]) -> some View {
        if !books.isEmpty {
            Section {
                ForEach(books) { book in
                    Button {
                        onSelect(book)
                    } label: {
                        HStack {
                            WrappingTextLabel(text: book.name(locale: locale))
                            if book == selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text(book.name(locale: locale)))
                    .accessibilityAddTraits(book == selected ? .isSelected : [])
                }
            } header: {
                Text(title).foregroundStyle(.secondaryText)
            }
        }
    }
}
