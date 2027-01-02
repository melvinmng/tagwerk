import SwiftUI
import TagwerkCore

struct LearningPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Group {
            // Only mount the query, calendar planner and editors when goals are enabled.
            if environment.modules.isEnabled(.studyGoals) {
                StudyGoalsPage()
            } else if environment.modules.isEnabled(.recall) {
                LearningList { EmptyView() }
            }
        }
        .navigationTitle("Lernen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }
}

/// Keep a single list and a stable presenter even when a review removes the last due card.
struct LearningList<Exams: View>: View {
    private enum Sheet: String, Identifiable {
        case deck, study, transfer
        var id: String { rawValue }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @State private var retry = 0
    @State private var scope: StudyGoalScope?
    @State private var includeEarly = false
    @State private var order: [UUID]?
    @State private var minutes = 0
    @State private var filter = RecallSession.Filter.all
    @ViewBuilder let exams: Exams

    var body: some View {
        let _ = retry
        let enabled = environment.modules.isEnabled(.recall)
        let library = enabled ? (try? environment.recall.library()) : nil
        let tree = library.flatMap { try? environment.recall.tree(in: $0, day: environment.recallDay) }
        List {
            if let library {
                if !library.cards.isEmpty {
                    RecallQueue(due: library.dueCards(on: environment.recallDay), minutes: $minutes,
                                filter: $filter, summary: tree?.summary) {
                        scope = nil
                        order = nil
                        includeEarly = false
                        sheet = .study
                    }
                } else if library.decks.isEmpty {
                    Section("Stapel") { addDeck(first: true) }
                }
            } else if enabled {
                Section {
                    Label("Lernkarten nicht lesbar", systemImage: "exclamationmark.triangle")
                    Button("Erneut versuchen") { retry += 1 }
                }
            }
            if let tree, environment.modules.isEnabled(.notes) {
                LearningOverview(tree: tree) { selected, mode in
                    guard let library else { return }
                    scope = selected
                    order = mode == .ordered ? tree.orderedIDs(in: selected, library: library) : nil
                    includeEarly = mode != .due
                    sheet = .study
                }
            } else if !enabled {
                LearningFolderSection()
            }
            exams
            if let library, !library.decks.isEmpty {
                decks(library.decks.filter { tree?.groupedDecks.contains($0.id) != true })
            }
            if library != nil {
                Section {
                    Button { sheet = .transfer } label: {
                        FormActionLabel("Import und Export", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityIdentifier("recall.transfer")
                }
            }
        }
        .learningPrivacy(retry: $retry)
        .sheet(item: $sheet) { item in
            switch item {
            case .deck: RecallDeckEditor(deck: nil)
            case .study:
                RecallStudyView(minutes: minutes, filter: includeEarly ? .everything : (scope == nil ? filter : .all),
                                scope: scope, order: order)
            case .transfer: RecallTransferView()
            }
        }
        .onChange(of: enabled) { _, allowed in
            if !allowed { sheet = nil }
        }
    }

    private func addDeck(first: Bool) -> some View {
        Button { sheet = .deck } label: {
            let title: LocalizedStringResource = first ? "Lege deinen ersten Stapel an" : "Stapel anlegen"
            FormActionLabel(title, systemImage: "plus")
        }
        .accessibilityIdentifier("recall.newDeck")
        .groupedListRow()
    }

    private func decks(_ decks: [RecallDeck]) -> some View {
        Section("Stapel") {
            addDeck(first: false)
            ForEach(decks) { item in
                NavigationLink { RecallPage(deckID: item.id) } label: {
                    Text(verbatim: item.name)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("recall.deck")
                .groupedListRow()
            }
        }
    }
}
