import SwiftUI
import TagwerkCore

/// The list behind the row "Geteilt (n)": items that were offered several times without a decision. Each can be taken over
/// (it is offered again) or discarded with its files.
struct ParkedShareSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    enum SearchResults: Equatable {
        case emptyInbox
        case noMatches
        case matches([ShareInboxItem])

        init(parked: [ShareInboxItem], query: String, targetName: (ShareTarget) -> String) {
            guard !parked.isEmpty else {
                self = .emptyInbox
                return
            }
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matches = parked.filter { item in
                term.isEmpty
                    || item.title.localizedStandardContains(term)
                    || item.url?.host()?.localizedStandardContains(term) == true
                    || targetName(item.target).localizedStandardContains(term)
            }
            self = matches.isEmpty ? .noMatches : .matches(matches)
        }

        var items: [ShareInboxItem] {
            guard case .matches(let items) = self else { return [] }
            return items
        }
    }

    private func targetName(_ target: ShareTarget) -> String {
        switch target {
        case .task: String(localized: "Aufgabe")
        case .note: String(localized: "Notiz")
        case .shopping: String(localized: "Einkauf")
        case .recipe: String(localized: "Rezept")
        case .mailTask: String(localized: "Mail zu Aufgabe")
        }
    }

    var body: some View {
        let model = environment.shareInbox
        let results = SearchResults(parked: model.parked, query: query, targetName: targetName)
        NavigationStack {
            List {
                ForEach(results.items) { item in
                    HStack {
                        Button {
                            model.accept(item.id)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(targetName(item.target)).font(.caption.bold()).foregroundStyle(Color.accentColor)
                                Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                                if let host = item.url?.host() { Text(host).font(.footnote) }
                                if !item.files.isEmpty { Text("Anhänge: \(item.files.count)").font(.footnote) }
                                Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote).foregroundStyle(.secondaryText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .multilineTextAlignment(.leading)
                        Button(role: .destructive) { model.discard(item.id, undo: environment.undo) } label: {
                            Label("Verwerfen", systemImage: "trash").labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }.buttonStyle(.borderless)
                    }
                }
            }
            .overlay {
                switch results {
                case .emptyInbox:
                    emptyMessage(String(localized: "Nichts geteilt"), systemImage: "tray")
                case .noMatches:
                    emptyMessage(String(localized: "Keine passenden geteilten Inhalte"), systemImage: "magnifyingglass")
                case .matches:
                    EmptyView()
                }
            }
            .undoCapsuleHost(.sheet)
            .adaptiveListSearch(text: $query, prompt: Text("Geteilte Inhalte durchsuchen"))
            .navigationTitle("Geteilt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) { dismiss() }
                }
            }
        }
        .formSheetPresentation()
    }

    private func emptyMessage(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage).font(.largeTitle).foregroundStyle(.secondaryText).accessibilityHidden(true)
            WrappingTextLabel(text: text, style: .title3, bold: true, alignment: .center)
        }
        .padding()
    }
}
