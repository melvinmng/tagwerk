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
                    .learningPrivacy(retry: $retry)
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

extension View {
    func learningPrivacy(retry: Binding<Int>) -> some View {
        modifier(LearningPrivacy(retry: retry))
    }
}

private struct LearningPrivacy: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Binding var retry: Int

    func body(content: Content) -> some View {
        content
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
    }
}

struct RecallPage: View {
    @Environment(\.dismiss) private var dismiss
    let deckID: UUID

    var body: some View {
        RecallContent { library in
            if let deck = library.decks.first(where: { $0.id == deckID }) {
                RecallList(library: library, deck: deck)
            } else {
                Text("Stapel nicht mehr verfügbar").onAppear { dismiss() }
            }
        }
        .navigationTitle("Lernkarten")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RecallList: View {
    private enum Sheet: Identifiable {
        case deck, card(UUID?), study
        var id: String {
            switch self {
            case .deck: "deck"
            case .card(let id): id?.uuidString ?? "new"
            case .study: "study"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @State private var minutes = 0
    @State private var filter = RecallSession.Filter.all
    let library: RecallLibrary
    let deck: RecallDeck

    var body: some View {
        let visibleCards = library.cards.filter { $0.deckID == deck.id }
        List {
            Text(verbatim: deck.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if !visibleCards.isEmpty {
                RecallQueue(due: library.dueCards(on: environment.recallDay, deckID: deck.id),
                            minutes: $minutes, filter: $filter) {
                    sheet = .study
                }
            }
            cards(visibleCards)
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .deck: RecallDeckEditor(deck: deck)
            case .card(let id):
                if let id, let card = library.card(id: id), card.learning?.prompt != nil,
                   let source = card.source, source.kind == .note {
                    LearningOutlineEditor(noteID: source.id)
                } else {
                    RecallCardEditor(deckID: deck.id, cardID: id)
                }
            case .study: RecallStudyView(deckID: deck.id, minutes: minutes, filter: filter)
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
    var summary: LearningTree.Count? = nil
    var activity: LearningTree.Activity? = nil
    let start: () -> Void

    var body: some View {
        Section("Lernkarten") {
            if due.isEmpty {
                Text("Keine Karten fällig")
                if let summary, summary.studied > 0 {
                    ProgressView(value: 1) { Text("Heute geübt: \(summary.studied)") }
                }
            } else {
                if let summary {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Heute fällig oder neu: \(due.count)")
                            .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                        ProgressView(value: Double(summary.studied), total: Double(max(1, summary.studied + due.count)))
                            .accessibilityLabel("Heutiger Fortschritt")
                        Text("Heute geübt: \(summary.studied) · Noch etwa \(summary.minutes) Min.")
                            .foregroundStyle(.secondaryText)
                    }
                    .padding(.vertical, 8)
                } else {
                    Text("Heute fällig oder neu: \(due.count)").font(.headline)
                }
                Button(action: start) {
                    FormActionLabel("Übung starten", systemImage: minutes > 0 ? "timer" : "play.fill")
                }
                .disabled(!due.contains { card in
                    filter == .all || (filter == .unseen) == card.reviews.isEmpty
                })
                .accessibilityIdentifier("recall.study")
                DisclosureGroup("Übungsdauer und Karten") {
                    Toggle("Zeitlimit", isOn: Binding(get: { minutes > 0 }, set: { minutes = $0 ? 2 : 0 }))
                    if minutes > 0 { Stepper("Dauer: \(minutes) Min.", value: $minutes, in: 1...1_440) }
                    Picker("Karten", selection: $filter) {
                        Text("Alle fälligen Karten").tag(RecallSession.Filter.all)
                        Text("Nur neue Karten").tag(RecallSession.Filter.unseen)
                        Text("Nur Wiederholungen").tag(RecallSession.Filter.reviews)
                    }
                }
            }
            if let activity { LearningWeek(activity: activity) }
        }
    }
}

private struct LearningWeek: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let activity: LearningTree.Activity

    var body: some View {
        let calendar = environment.planning.calendar
        let peak = max(1, activity.week.map(\.count).max() ?? 0)
        VStack(alignment: .leading, spacing: 8) {
            Text("Lernserie in Tagen: \(activity.streak)").font(.subheadline.bold())
                .accessibilityIdentifier("learning.streak")
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                ForEach(activity.week) { day in
                    let date = day.id.startDate(in: calendar)
                    let label = date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
                        .weekday(.wide).day().month(.abbreviated))
                    if typeSize.isAccessibilitySize {
                        Text("\(label) · Geübte Karten: \(day.count)")
                    } else {
                        VStack(spacing: 4) {
                            Text(day.count, format: .number).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.65)
                            Capsule().fill(.tint).frame(width: 14, height: max(2, 32 * CGFloat(day.count) / CGFloat(peak)))
                                .opacity(day.count == 0 ? 0.25 : 1)
                                .frame(height: 32, alignment: .bottom)
                            Text(date, format: Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.narrow))
                                .foregroundStyle(.secondaryText)
                        }
                        .frame(maxWidth: .infinity)
                        .font(.caption)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(label) · Geübte Karten: \(day.count)")
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct RecallDeckEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var deck: RecallDeck?
    @State private var folderID: UUID?
    let created: (UUID) -> Void
    @State private var name: String
    @State private var saved = false
    @State private var failure: String?

    init(deck: RecallDeck?, folderID: UUID? = nil, created: @escaping (UUID) -> Void = { _ in }) {
        _deck = State(initialValue: deck)
        _folderID = State(initialValue: deck?.folderID ?? folderID)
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
                    if environment.modules.isEnabled(.notes) {
                        let choices = LearningFolders.choices(environment.notes.folders())
                        if !choices.isEmpty || folderID != nil {
                            Picker("Lernordner", selection: $folderID) {
                                Text("Ohne Ordner").tag(nil as UUID?)
                                if let folderID, !choices.contains(where: { $0.id == folderID }) {
                                    Text("Ordner nicht verfügbar").tag(Optional(folderID))
                                }
                                ForEach(choices) { folder in
                                    Text(verbatim: folder.path).tag(Optional(folder.id))
                                }
                            }
                            .accessibilityIdentifier("learning.deckFolder")
                        }
                    }
                    Button("Speichern") {
                        guard !saved else { return }
                        do {
                            if let deck {
                                try environment.recall.updateDeck(deck, name: name, folderID: folderID)
                            } else {
                                created(try environment.recall.createDeck(name: name, folderID: folderID))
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
