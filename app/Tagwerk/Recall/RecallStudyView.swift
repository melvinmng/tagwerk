import SwiftUI
import TagwerkCore

/// Can also be presented directly from the daily routine.
struct RecallStudyView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    var deckID: UUID?
    var fromWidget = false
    let scope: StudyGoalScope?
    let exam: StudyGoalArchive?
    @State private var session: RecallSession

    init(deckID: UUID? = nil, fromWidget: Bool = false, minutes: Int = 2,
         filter: RecallSession.Filter = .all, cardIDs: Set<UUID>? = nil, scope: StudyGoalScope? = nil, order: [UUID]? = nil,
         exam: StudyGoalArchive? = nil) {
        self.exam = exam
        self.deckID = deckID
        self.scope = scope
        self.fromWidget = fromWidget
        _session = State(initialValue: RecallSession(minutes: minutes, filter: filter, cardIDs: cardIDs, order: order,
                                                      spaceSiblings: LearningPreferences().spaceSiblings))
    }

    @State private var finished = false
    @State private var failure: String?

    private func eligibleIDs(in library: RecallLibrary) -> Set<UUID>? {
        if let exam {
            let sources = StudySources(environment: environment)
            guard environment.modules.isEnabled(.studyGoals),
                  (try? sources.store.load().contains(exam)) == true,
                  let cards = try? environment.planning.studyCandidates.visibleCards(
                    for: Set(exam.goal.scopes ?? []), settings: environment.settings)
            else { return [] }
            return Set(cards.values.joined().map(\.id))
        }
        return scope.map { scope in
            (try? environment.recall.tree(in: library, day: environment.recallDay).ids(in: scope)) ?? []
        }
    }

    var body: some View {
        NavigationStack {
            RecallContent(fromWidget: fromWidget) { library in
                let eligible = eligibleIDs(in: library)
                if !finished, let card = session.next(in: library, on: environment.recallDay, deckID: deckID, eligible: eligible) {
                    RecallStudyCard(card: card, session: session) { rating, elapsed in
                        guard !fromWidget || environment.recallWidget.isAllowed,
                              (!session.timed || session.remaining() > 0),
                              session.next(in: library, on: environment.recallDay, deckID: deckID,
                                           eligible: eligibleIDs(in: library)) == card else { return }
                        do {
                            let event = RecallReview(day: environment.recallDay, rating: rating,
                                                     reviewedAtMilliseconds: Int(Date.now.timeIntervalSince1970 * 1000),
                                                     durationMilliseconds: elapsed)
                            try environment.recall.review(card, event: event)
                            session.record(card, event: event)
                        } catch { failure = recallMessage(error) }
                    }
                    .id(card.reviews.last?.id ?? card.id)
                } else {
                    List {
                        Text("Übung beendet").font(.title2).accessibilityAddTraits(.isHeader)
                        Text("Bewertete Karten: \(session.reviewed.count)")
                            .accessibilityIdentifier("recall.result")
                        Button("Fertig") { dismiss() }
                    }
                }
            }
            .navigationTitle("Lernkarten")
            .recallSheet(failure: $failure)
            .onChange(of: fromWidget && !environment.recallWidget.isAllowed) { _, revoked in
                if revoked { dismiss() }
            }
            .task {
                guard session.timed else { return }
                do {
                    try await ContinuousClock().sleep(until: session.deadline)
                    finished = true
                } catch { return }
            }
        }
    }
}

private struct RecallStudyCard: View {
    @Environment(AppEnvironment.self) private var environment
    let card: RecallCard
    let session: RecallSession
    let rate: (RecallRating, Int) -> Void
    @State private var started = ContinuousClock.Instant.now
    @State private var flipped = false
    @State private var opening = false
    @State private var openingPDF = false
    @State private var invertMasks = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        if let value = card.learning?.occlusion {
            if let source = card.source,
               let image = RecallSources.Lookup(environment.recall.sources).image(
                   LearningImage(source: source, attachmentID: value.attachmentID, digest: value.digest)) {
                study {
                    LearningMaskedImage(image: image, masks: value.masks, target: value.targetID,
                                        hideAll: value.hideAll != invertMasks, revealed: flipped)
                    if value.masks.count > 1 {
                        Toggle("Andere Bereiche abdecken", isOn: Binding(
                            get: { value.hideAll != invertMasks }, set: { invertMasks = value.hideAll != $0 }
                        )).keyboardShortcut("x", modifiers: [])
                    }
                }
            } else {
                ContentUnavailableView("No accessible image", systemImage: "photo.badge.exclamationmark")
            }
        } else {
            study { EmptyView() }
        }
    }

    private func study<Media: View>(@ViewBuilder media: () -> Media) -> some View {
        List {
            if session.timed {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("Verbleibende Sekunden: \(session.remaining())")
                        .monospacedDigit().foregroundStyle(.secondaryText)
                }
            }
            if let path = card.learning?.prompt?.breadcrumb, !path.isEmpty {
                Text(verbatim: path.joined(separator: " › ")).font(.subheadline).foregroundStyle(.secondaryText)
            }
            Section {
                media()
                LearningText(flipped ? card.back : card.front)
                    .font(.title2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(flipped ? Text("Rückseite") : Text("Vorderseite"))
                    .accessibilityValue(Text(verbatim: flipped ? card.back : card.front))
                    .accessibilityFocused($focused)
                    .accessibilityIdentifier("recall.side")
            } header: {
                if flipped { Text("Rückseite") } else { Text("Vorderseite") }
            }
            Button {
                flipped.toggle()
                focused = true
            } label: {
                FormActionLabel("Karte umdrehen", systemImage: "arrow.triangle.2.circlepath")
            }
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("recall.flip")
            if flipped {
                Section("Wie gut wusstest du die Antwort?") {
                    rating(.again, "Nochmal", symbol: "arrow.counterclockwise")
                    rating(.hard, "Schwer", symbol: "brain")
                    rating(.good, "Gut", symbol: "checkmark.circle")
                    rating(.easy, "Leicht gewusst", symbol: "checkmark")
                }
                if let source = card.source {
                    if source.kind == .note, let pdf = environment.recall.pdfSource(for: source.id) {
                        Button("PDF-Seite öffnen") { openingPDF = true }
                            .sheet(isPresented: $openingPDF) { RecallSourcePage(reference: pdf) }
                    }
                    Button("Quelle öffnen") { opening = true }
                        .sheet(isPresented: $opening) { RecallSourcePage(reference: source) }
                }
            }
        }
        .onAppear { focused = true }
        .onChange(of: card) {
            flipped = false
            opening = false
            focused = true
        }
    }

    private func rating(_ rating: RecallRating, _ title: LocalizedStringResource, symbol: String) -> some View {
        let key: KeyEquivalent = switch rating {
        case .again: "1"
        case .hard: "2"
        case .good: "3"
        case .easy: "4"
        }
        return Button {
            let time = started.duration(to: .now).components
            rate(rating, Int(time.seconds * 1000 + time.attoseconds / 1_000_000_000_000_000))
        } label: { FormActionLabel(title, systemImage: symbol) }
            .keyboardShortcut(key, modifiers: [])
            .accessibilityIdentifier("recall.rate.\(rating.rawValue)")
    }
}
