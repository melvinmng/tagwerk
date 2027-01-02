import Combine
import SwiftUI
import UIKit
import TagwerkCore

extension AppEnvironment {
    var recallDay: PlanDay {
        PlanDay(date: UITestMode.now(), calendar: .tagwerk)
    }
}

/// Keep navigation values free of card text. Each destination observes its own access checks.
struct RecallContent<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var retry = 0
    @Environment(\.scenePhase) private var scenePhase
    var fromWidget = false
    @ViewBuilder let content: (RecallLibrary) -> Content

    var body: some View {
        if !environment.modules.isEnabled(.recall) || (fromWidget && !environment.recallWidget.isAllowed) {
            Text("Dieses Modul ist deaktiviert.")
        } else {
            let _ = retry
            switch Result(catching: { try environment.recall.library(forWidget: fromWidget) }) {
            case .success(let library):
                content(library)
                    .privacySensitive()
                    .autocorrectionDisabled()
                    .opacity(scenePhase == .active ? 1 : 0)
                    .accessibilityHidden(scenePhase != .active)
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                        retry += 1
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                        environment.noteLock.lockNow()
                    }
            case .failure:
                ContentUnavailableView {
                    Label("Lernkarten nicht lesbar", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Erneut versuchen") { retry += 1 }
                }
            }
        }
    }
}

struct RecallPage: View {
    @Environment(\.dismiss) private var dismiss
    var deckID: UUID?

    var body: some View {
        RecallContent { library in
            if let deckID {
                if let deck = library.decks.first(where: { $0.id == deckID }) {
                    RecallList(library: library, deck: deck)
                } else {
                    Text("Stapel nicht mehr verfügbar").onAppear { dismiss() }
                }
            } else {
                RecallList(library: library, deck: nil)
            }
        }
        .navigationTitle("Lernkarten")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RecallList: View {
    private enum Sheet: Identifiable {
        case deck, card(UUID?), study, transfer
        var id: String {
            switch self {
            case .deck: "deck"
            case .card(let id): id?.uuidString ?? "new"
            case .study: "study"
            case .transfer: "transfer"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @State private var minutes = 2
    @State private var filter = RecallSession.Filter.all
    let library: RecallLibrary
    let deck: RecallDeck?

    var body: some View {
        let visibleCards = deck.map { selected in library.cards.filter { $0.deckID == selected.id } } ?? library.cards
        List {
            if let deck {
                Text(verbatim: deck.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            if !visibleCards.isEmpty {
                RecallQueue(due: library.dueCards(on: environment.recallDay, deckID: deck?.id), minutes: $minutes, filter: $filter) {
                    sheet = .study
                }
            }
            if deck != nil {
                cards(visibleCards)
            } else {
                decks
                Section {
                    Button { sheet = .transfer } label: {
                        FormActionLabel("Import und Export", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityIdentifier("recall.transfer")
                }
                Section { RecallWidgetSetting() }
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .deck: RecallDeckEditor(deck: deck)
            case .card(let id): RecallCardEditor(deckID: deck?.id, cardID: id)
            case .study: RecallStudyView(deckID: deck?.id, minutes: minutes, filter: filter)
            case .transfer: RecallTransferView()
            }
        }
    }

    private var decks: some View {
        Section("Stapel") {
            Button { sheet = .deck } label: {
                let title: LocalizedStringResource = library.decks.isEmpty ? "Lege deinen ersten Stapel an" : "Stapel anlegen"
                FormActionLabel(title, systemImage: "plus")
            }
            .accessibilityIdentifier("recall.newDeck")
            .groupedListRow()
            ForEach(library.decks) { item in
                NavigationLink { RecallPage(deckID: item.id) } label: {
                    Text(verbatim: item.name).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("recall.deck")
                .groupedListRow()
            }
        }
    }

    private func cards(_ visibleCards: [RecallCard]) -> some View {
        Section("Karten") {
            Button { sheet = .card(nil) } label: {
                let title: LocalizedStringResource = visibleCards.isEmpty ? "Erste Lernkarte anlegen" : "Lernkarte anlegen"
                FormActionLabel(title, systemImage: "plus")
            }
            .accessibilityIdentifier("recall.newCard")
            .groupedListRow()
            ForEach(visibleCards) { card in
                Button { sheet = .card(card.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: card.front).font(.headline)
                        if card.suspended {
                            Text("Pausiert · Verlauf gesichert")
                        } else if let schedule = card.schedule {
                            let date = schedule.dueDay.startDate(in: Calendar(identifier: .gregorian))
                            Text("Fällig am \(date.formatted(date: .abbreviated, time: .omitted))")
                        } else {
                            Text("Neu")
                        }
                    }
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityHint("Lernkarte bearbeiten")
                .accessibilityIdentifier("recall.card")
                .groupedListRow()
            }
            Button { sheet = .deck } label: {
                FormActionLabel("Stapel bearbeiten", systemImage: "pencil")
            }
            .accessibilityIdentifier("recall.editDeck")
            .groupedListRow()
        }
    }
}

struct RecallQueue: View {
    let due: [RecallCard]
    @Binding var minutes: Int
    @Binding var filter: RecallSession.Filter
    let start: () -> Void

    var body: some View {
        Section("Lernkarten") {
            if due.isEmpty {
                Text("Keine Karten fällig")
            } else {
                Text("Heute fällig oder neu: \(due.count)")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: start) {
                    FormActionLabel("Übung starten", systemImage: "timer")
                }
                .disabled(!due.contains { card in
                    filter == .all || (filter == .unseen) == card.reviews.isEmpty
                })
                .accessibilityIdentifier("recall.study")
                DisclosureGroup("Übungsdauer und Karten") {
                    Stepper("Dauer: \(minutes) Min.", value: $minutes, in: 1...1_440)
                    Picker("Karten", selection: $filter) {
                        Text("Alle fälligen Karten").tag(RecallSession.Filter.all)
                        Text("Nur neue Karten").tag(RecallSession.Filter.unseen)
                        Text("Nur Wiederholungen").tag(RecallSession.Filter.reviews)
                    }
                }
            }
        }
    }
}

struct RecallDeckEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var deck: RecallDeck?
    let created: (UUID) -> Void
    @State private var name: String
    @State private var saved = false
    @State private var failure: String?

    init(deck: RecallDeck?, created: @escaping (UUID) -> Void = { _ in }) {
        _deck = State(initialValue: deck)
        self.created = created
        _name = State(initialValue: deck?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            RecallContent { library in
                let cards = library.cards.filter { $0.deckID == deck?.id }
                Form {
                    Section("Stapelname") {
                        TextField("Stapelname", text: $name, axis: .vertical)
                            .accessibilityIdentifier("recall.name")
                    }
                    Button("Speichern") {
                        guard !saved else { return }
                        do {
                            if let deck {
                                try environment.recall.renameDeck(deck, name: name)
                            } else {
                                created(try environment.recall.createDeck(name: name))
                            }
                            saved = true
                            dismiss()
                        } catch { failure = recallMessage(error) }
                    }
                    .accessibilityIdentifier("recall.saveDeck")
                    if let deck {
                        RecallDeleteDeck(deck: deck, cards: cards, failure: $failure)
                    }
                }
            }
            .navigationTitle("Stapel")
            .recallSheet(failure: $failure)
        }
    }
}

private struct RecallDeleteDeck: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let deck: RecallDeck
    let cards: [RecallCard]
    @Binding var failure: String?
    @State private var removal: [RecallCard]?

    var body: some View {
        Button("Stapel löschen", role: .destructive) { removal = cards }
            .alert("Stapel mit allen Karten und Bewertungen löschen?",
                   isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                   presenting: removal) { expected in
                Button("Löschen", role: .destructive) {
                    do {
                        try environment.recall.deleteDeck(deck, cards: expected)
                        dismiss()
                    } catch { failure = recallMessage(error) }
                }
                Button("Abbrechen", role: .cancel) {}
            }
            .onChange(of: cards) { removal = nil }
    }
}

extension View {
    func recallSheet(failure: Binding<String?>) -> some View {
        modifier(RecallSheet(failure: failure))
    }
}

private struct RecallSheet: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Binding var failure: String?

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.close) { dismiss() }.accessibilityIdentifier("recall.close")
                }
            }
            .alert("Lernkarten", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
                   presenting: failure) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: $0) }
    }
}
