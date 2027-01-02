import SwiftUI
import TagwerkCore

/// The morning start (design §7.4): a gentle start, from the most fleeting to the most elaborate thing: the dream log, up to
/// three things to be grateful for, the brain dump (RO1b). The last row points to the daily focus, which is chosen in "Planen"
/// (RO3b). Everything is optional. Gratitude saves after 500 ms of typing inactivity. Leaving the sheet or backgrounding
/// the app flushes pending edits. "Abschließen" also marks the start as done.
struct MorningSheet: View {
    let model: RoutinesModel
    let day: PlanDay
    @State private var decisionDestination: DecisionDestination?
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    init(model: RoutinesModel, day: PlanDay, notes: NoteStore, isSignedIn: @escaping () -> Bool,
         isConcealed: @escaping @MainActor (NoteRecord) -> Bool = { _ in false }) {
        self.model = model
        self.day = day
        _gratitude = State(initialValue: MorningGratitudeDraft(model: model, day: day))
        _note = State(initialValue: NoteFieldModel(store: notes, kind: .morning, day: day, isSignedIn: isSignedIn,
                                                   isConcealed: isConcealed))
        // The dream log is never sent anywhere, so it gets no sign-in check to begin with.
        _dream = State(initialValue: NoteFieldModel(store: notes, kind: .dream, day: day, isConcealed: isConcealed))
    }
    @State private var gratitude: MorningGratitudeDraft
    @State private var note: NoteFieldModel
    @State private var dream: NoteFieldModel
    /// The sheets and clean-up of the two fields hang on the stack below, not on their rows.
    @State private var noteSession = NoteFieldSession()
    @State private var dreamSession = NoteFieldSession()
    @State private var isStartingBibleStudy = false
    @State private var bibleSheet: JournalSheetTarget?
    @State private var isEnteringWeight = false
    @State private var weight = WeightOverview()
    @State private var isAdviceFlipped = false
    @State private var isStudying = false

    /// The first field, then one more each time the previous one is filled (at most three).
    private var visibleFields: Int {
        let filled = gratitude.entries.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return min(RoutineDayValue.maximumGratitude, (filled ?? -1) + 2)
    }

    /// "In „Planen“ setzen · 1 von 3 gewählt": the row below the fields sends the user to the place where the focus is chosen.
    static func focusHint(chosen: Int, maximum: Int) -> String {
        String(localized: "In „Planen“ setzen · \(chosen) von \(maximum) gewählt")
    }

    var body: some View {
        NavigationStack {
            Form {
                DaylightHeader(title: String(localized: "Guten Morgen"),
                               detail: String(localized: "Alle Angaben sind freiwillig."))
                if day == model.today {
                    focusSection
                    DecisionReviewSection(scope: .morning(day), destination: $decisionDestination)
                }
                NoteField(model: dream, session: dreamSession)
                Section {
                    ForEach(0..<visibleFields, id: \.self) { index in
                        HStack(spacing: 10) {
                            Text(verbatim: "\(index + 1)").font(.body.monospacedDigit()).foregroundStyle(.secondaryText)
                                .accessibilityHidden(true)
                            TextField(form: "Dankbar für", text: Binding(
                                get: { gratitude.entries[index] },
                                set: { gratitude.edit($0, at: index) }
                            ))
                            .disabled(!gratitude.isLoaded)
                        }
                    }
                } header: {
                    FolderSectionHeader(title: "Dankbar für", symbol: NotesFoldersView.symbol(for: .morningRoutine), role: .morningRoutine)
                }
                if day == model.today {
                    RecallMorningSection(day: day) {
                        note.flush()
                        dream.flush()
                        gratitude.flush()
                        isStudying = true
                    }
                }
                // One person to get in touch with, today only (the days before and after have no suggestion).
                if day == model.today, environment.modules.isEnabled(.friends) { FriendMorningSection() }
                if environment.modules.isEnabled(.notes) { NoteField(model: note, session: noteSession) }
                if environment.modules.isEnabled(.bibleStudy), model.settings.bibleStudyOffer.isOffered(in: .routineStart) {
                    TimeWithGodSection(day: day, showsJournal: false, showsBibleStudy: true, onJournal: {}, onBibleStudy: { openBibleStudy() })
                }
                if environment.modules.isEnabled(.capture), Self.showsWeightRow(enabled: model.settings.morningWeightEnabled, day: day, today: model.today) { weightSection }
                if day == model.today, environment.advice.showsMorningSection, let card = environment.advice.todayCard { adviceSection(card) }
            }
            .scrollDismissesKeyboard(.interactively)
            .opaqueNavigationBar()
            .navigationTitle("Tagesstart")
            .navigationDestination(item: $decisionDestination) { target in
                DecisionsPage(initialCardID: target.cardID)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    RoutineFinishButton {
                        note.flush()
                        dream.flush()
                        gratitude.flush()
                        model.finishStart(day)
                    }
                }
            }
            .task { gratitude.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { gratitude.flush() }
            }
            .onDisappear { gratitude.flush() }
            .sheet(isPresented: $isStudying) { RecallStudyView().modifier(UITestAppearance()) }
            .sheet(isPresented: $isStartingBibleStudy) {
                BibleStudyStartSheet(store: environment.notes) { noteID in bibleSheet = JournalSheetTarget(id: noteID) }
            }
            .sheet(item: $bibleSheet) { target in NoteEditorSheet(noteID: target.id) }
            // At the level of the stack, like the other sheets: a sheet on a row inside a Form does not present reliably.
            .sheet(isPresented: $isEnteringWeight) {
                WeightSheet(model: environment.capture, existing: nil) { Task { await loadWeight() } }
            }
            .noteFieldSheets(model: note, session: noteSession)
            .noteFieldSheets(model: dream, session: dreamSession)
            .task { await loadWeight() }
            // A link to a task that was deleted must not keep the person from being suggested.
            .task { environment.friends.pruneStaleTaskKeys() }
        }
    }

    /// The weight row appears on today's start when it is switched on (settings › Routinen); it is a reminder without a notification
    /// (decision KG5a).
    static func showsWeightRow(enabled: Bool, day: PlanDay, today: PlanDay) -> Bool { enabled && day == today }

    private func loadWeight() async {
        let calendar = model.calendar
        let today = model.today
        let start = today.adding(days: -44, calendar: calendar).startDate(in: calendar)
        let end = today.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let days = await environment.capture.weights.dayValues(in: DateInterval(start: start, end: end))
        weight = WeightOverview.make(days, today: today, calendar: calendar)
    }

    /// "Körper · Gewicht": today's value (a dash before the first weighing), with yesterday's value and the 7-day mean below.
    private var weightSection: some View {
        Section {
            Button { isEnteringWeight = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gewicht")
                        if let caption = WeightFormat.morningCaption(yesterday: weight.yesterday, mean: weight.mean) {
                            Text(caption).font(.subheadline).foregroundStyle(.secondaryText)
                        }
                    }
                    Spacer()
                    Text(weight.today.map { WeightFormat.kilograms($0) } ?? "–").monospacedDigit().foregroundStyle(.secondaryText)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
            .accessibilityIdentifier(AccessibilityID.Capture.morningWeight)
        } header: {
            Text("Körper").foregroundStyle(.secondaryText)
        }
    }

    /// "Bible Study starten", or the open session of the latest study when there is one.
    private func openBibleStudy() {
        note.flush()
        if let last = environment.notes.lastSession, last.completedAt == nil {
            bibleSheet = JournalSheetTarget(id: last.noteID)
        } else {
            isStartingBibleStudy = true
        }
    }

    /// "Rat des Tages" (WR1c): today's card turns in place; no sheet opens over this one. Showing the answer marks the card as seen.
    private func adviceSection(_ card: AdviceCard) -> some View {
        Section {
            AdviceCardView(card: card, model: environment.advice, isFlipped: $isAdviceFlipped, onShowAnswer: { environment.advice.markSeen() })
                .padding(.vertical, 4)
        } header: {
            Text("Rat des Tages").foregroundStyle(.secondaryText)
        }
    }

    /// "★ Fokus für heute": closes the sheet and shows "Planen" on today. Neither marks the start as done; what was typed is saved.
    private var focusSection: some View {
        Section {
            Button { openPlan() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "star")
                        .foregroundStyle(Color.accentColor)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        WrappingTextLabel(text: String(localized: "Fokus für heute"), style: .headline)
                        WrappingTextLabel(text: Self.focusHint(chosen: model.focusMarks(day).count, maximum: FocusRules.maximumMarks),
                                          style: .subheadline, color: UIColor(Color.secondaryText))
                        WrappingTextLabel.footnote("Der Tagesstart bleibt offen.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Fokus für heute")
            .accessibilityValue(Self.focusHint(chosen: model.focusMarks(day).count, maximum: FocusRules.maximumMarks))
            .accessibilityHint("Der Tagesstart bleibt offen.")
            .tint(.primary)
        }
    }

    private func openPlan() {
        note.flush()
        dream.flush()
        gratitude.flush()
        environment.planning.scope = .day
        environment.planning.jump(to: model.today)
        environment.requestedTab = 0
        model.closeSheet()
    }
}

/// Keep the completion action distinct from dismissing a routine without finishing it.
struct RoutineFinishButton: View {
    let finish: () -> Void

    var body: some View {
        Button("Abschließen", action: finish)
            .buttonStyle(.borderedProminent)
            .tint(Color(.label))
            .foregroundStyle(Color(.systemBackground))
            .accessibilityShowsLargeContentViewer()
    }
}
