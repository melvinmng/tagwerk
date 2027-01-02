import SwiftUI
import TagwerkCore

/// The evening wrap-up (mockup GS·B, design §7.5): the day in numbers, the checklist, "Morgen planen". Everything is
/// optional; "Abschließen" marks the day as closed, swiping the sheet away keeps what was checked.
struct EveningSheet: View {
    let model: RoutinesModel
    let day: PlanDay
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reading: ReadingBook?
    @State private var excerpt: BookExcerpt?
    @State private var review: RoutinesModel.DayReview?
    @State private var note: NoteFieldModel
    /// The sheets and clean-up of the field hang on the stack below, not on its rows.
    @State private var noteSession = NoteFieldSession()
    @State private var journalSheet: JournalSheetTarget?
    @State private var isStartingBibleStudy = false
    @State private var bibleSheet: JournalSheetTarget?
    @State private var isMovingLeftovers = false
    /// The task of the result list whose date is being chosen.
    @State private var pickingDateFor: DateRequest?
    /// What the last bulk action did, with what is needed to take it back; the capsule of "Planen" is behind this sheet.
    @State private var leftovers = EveningLeftovers()

    init(model: RoutinesModel, day: PlanDay, notes: NoteStore, isSignedIn: @escaping () -> Bool,
         isConcealed: @escaping @MainActor (NoteRecord) -> Bool = { _ in false }) {
        self.model = model
        self.day = day
        // The wrap-up note belongs to the day the sheet was opened for (rule 10).
        _note = State(initialValue: NoteFieldModel(store: notes, kind: .evening, day: day, isSignedIn: isSignedIn,
                                                   isConcealed: isConcealed))
    }

    var body: some View {
        let items = model.checklist()
        let value = model.value(day)
        let reminding = model.settings.eveningRemindersEnabled ? Set(RoutineSchedule.reminderItems(items).map(\.id)) : []
        NavigationStack {
            Form {
                DaylightHeader(evening: true, title: String(localized: "Abendroutine"),
                               detail: String(localized: "Schlafzeit \(DateText.time(minutes: model.settings.bedtimeMinutes, calendar: model.calendar))"))
                Section {
                    if let review {
                        reviewRow("Aufgaben erledigt", done: review.tasksDone, total: review.tasksTotal)
                        if let habits = review.habits {
                            reviewRow("Gewohnheiten", done: habits.done, total: habits.total)
                        }
                        if let focus = review.focus {
                            reviewRow("★ Fokus", done: focus.done, total: focus.total)
                        }
                    } else {
                        ProgressView()
                    }
                } header: {
                    Text("Heute")
                        .foregroundStyle(.secondaryText)
                } footer: {
                    let local = RoutinesModel.reviewFooter(review?.gitHub ?? .notConnected, isToday: day == model.today)
                    WrappingTextLabel(text: (review?.jira ?? .notConnected).addingJira(to: local),
                                      style: .footnote, color: UIColor(Color.secondaryText))
                }

                if environment.modules.isEnabled(.experiments),
                   let match = environment.planning.experiments.recordable(on: day) {
                    ExperimentEntrySection(planning: environment.planning, experiment: match.experiment, entry: match.entry)
                }

                Section {
                    if items.isEmpty {
                        NavigationLink {
                            RoutineSettingsView()
                                .opaqueNavigationBar()
                                .undoCapsuleHost(.sheet)
                        } label: {
                            FormActionLabel("Checkliste einrichten", systemImage: "checklist")
                        }
                        .accessibilityIdentifier("evening.setupChecklist")
                    } else {
                        let done = items.filter { value.checkedItemIDs.contains($0.id) }.count
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(done) von \(items.count) erledigt").font(.subheadline.weight(.medium))
                            ProgressView(value: Double(done), total: Double(items.count)).tint(.indigo)
                                .accessibilityHidden(true)
                        }
                    }
                    ForEach(items) { item in
                        let isChecked = value.checkedItemIDs.contains(item.id)
                        let reminds = reminding.contains(item.id)
                        Button { model.toggleItem(item.id, on: day) } label: {
                            ChecklistRow(title: item.title, isChecked: isChecked, reminds: reminds,
                                         clock: ChecklistText.clock(item, bedtime: model.settings.bedtimeMinutes, calendar: model.calendar),
                                         detail: ChecklistText.sheetDetail(item, isChecked: isChecked, reminds: reminds))
                        }
                        .tint(.primary)
                        .accessibilityValue(isChecked ? String(localized: "erledigt") : String(localized: "offen"))
                    }
                } header: {
                    Text("Abend-Checkliste")
                        .foregroundStyle(.secondaryText)
                } footer: {
                    if !items.isEmpty {
                        Text("\(Image(systemName: "bell")) erinnert zur Uhrzeit. Die Zeiten folgen der Schlafzeit. Höchstens vier Punkte erinnern.").foregroundStyle(.secondaryText)
                    }
                }

                leftoverSection
                if environment.modules.isEnabled(.friends) {
                    FriendEveningSection(model: environment.friendEvening, day: day, isRoutineDay: day == model.eveningDay,
                                         calendar: model.calendar, onOther: { openFriends() })
                }

                if environment.modules.isEnabled(.notes) {
                    NoteField(model: note, session: noteSession)
                }

                let showsJournal = environment.modules.isEnabled(.journal)
                let showsBible = environment.modules.isEnabled(.bibleStudy) && model.settings.bibleStudyOffer.isOffered(in: .routineEvening)
                if showsJournal || showsBible {
                    TimeWithGodSection(day: day, showsJournal: showsJournal, showsBibleStudy: showsBible,
                                       onJournal: { openJournal() }, onBibleStudy: { openBibleStudy(environment: environment) })
                }

                if environment.modules.isEnabled(.books), environment.settings.booksInEvening,
                   day == model.eveningDay {
                    ForEach(environment.books.sessions(on: day)) { book in
                        BookSession(book: book, day: day, reading: $reading, excerpt: $excerpt)
                    }
                }

                // Sundays: the weekly planning is one tap away (it contains the reflection).
                if UITestMode.weekday(of: day, calendar: model.calendar) == 1 {
                    Section {
                        Button {
                            model.closeSheet()
                            // A sheet that opens in the same update in which another one closes is dropped.
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(350))
                                model.openWeek()
                            }
                        } label: {
                            HStack {
                                Label("Wochenplanung starten", systemImage: "calendar.badge.checkmark")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                    }
                }

                TomorrowSection(day: day.adding(days: 1, calendar: model.calendar))

                if let next = model.planning.nextPlanDay {
                    Section {
                        Button {
                            environment.planning.scope = .day
                            environment.planning.jump(to: next)
                            environment.requestedTab = 0
                            model.closeSheet()
                        } label: {
                            HStack {
                                Label(DayPanelText.eveningTitle(day: next, today: model.planning.today, calendar: model.calendar),
                                      systemImage: "moon.stars")
                                Spacer()
                                Text(DateText.numericDay(next, calendar: model.calendar)).foregroundStyle(.secondaryText)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .opaqueNavigationBar()
            .navigationTitle("Tagesabschluss")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    RoutineFinishButton {
                        note.flush()
                        model.finishEvening(day)
                    }
                }
            }
            .task {
                // The local numbers show at once; the closed GitHub issues follow when GitHub answered.
                let local = await model.dayReview(day)
                review = local
                review = await model.addingClosedIssues(to: local, day: day) { review = $0 }
            }
            .noteFieldSheets(model: note, session: noteSession)
            .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
            .sheet(item: $reading) { BookReader(book: $0, day: day) }
            .sheet(item: $journalSheet) { target in NoteEditorSheet(noteID: target.id) }
            .sheet(isPresented: $isStartingBibleStudy) {
                BibleStudyStartSheet(store: environment.notes) { noteID in bibleSheet = JournalSheetTarget(id: noteID) }
            }
            .sheet(item: $bibleSheet) { target in NoteEditorSheet(noteID: target.id) }
            .sheet(item: $pickingDateFor) { request in
                BulkDateSheet(title: "Datum wählen", calendar: model.calendar) { date in
                    guard request.reportID == leftovers.reportID else { return }
                    leftovers.resolve(request.id, action: .move(PlanDay(date: date, calendar: model.calendar)), planning: model.planning)
                }
            }
            .sheet(isPresented: $isMovingLeftovers) {
                LeftoverSheet(planning: model.planning, taskList: model.taskList) { leftovers.show($0) }
            }
        }
    }

    private func reviewRow(_ title: LocalizedStringResource, done: Int, total: Int) -> some View {
        let count = String(localized: "\(done) von \(total)")
        return AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: title))
        } value: {
            WrappingTextLabel(text: count, color: UIColor(Color.secondaryText), compact: true, digitWeight: .medium)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(count)
    }

    /// "Unerledigt von heute": the way to move what is left, and after a bulk action its result with "Rückgängig". Only for
    /// the wrap-up of today (rule 10: after midnight it belongs to yesterday and offers nothing).
    @ViewBuilder
    private var leftoverSection: some View {
        if model.offersLeftover(for: day) {
            Section {
                LeftoverLine(count: model.planning.leftFromToday.count) { isMovingLeftovers = true }
            } header: {
                Text("Unerledigt von heute")
                    .foregroundStyle(.secondaryText)
            }
        }
        if let report = leftovers.report {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout())
            Section {
                layout {
                    // The tasks without a place are listed below with their reason, so the count is not repeated here (RO11b).
                    Label(LeftoverSheetText.outcome(moved: report.moved, late: report.late,
                                                    unplaced: report.unplacedTasks.isEmpty ? report.unplaced : 0), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !report.moves.isEmpty {
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Button("Rückgängig") { undoLeftover(report) }.buttonStyle(.borderless)
                    }
                }
                ForEach(report.unplacedTasks) { task in unplacedRow(task).groupedListRow() }
            }
        }
    }

    /// A task that found no free place: its reason and the ways out (RO11b). "Erledigt" only for sources that can be checked off
    /// without a network (a GitHub issue needs one).
    private func unplacedRow(_ task: LeftoverSheet.Report.Unplaced) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).fixedSize(horizontal: false, vertical: true)
                if let failure = leftovers.failures[task.id] {
                    Text(failure)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .onAppear { AccessibilityNotification.Announcement(task.title + ". " + failure).post() }
                } else {
                    Text(LeftoverSheetText.unplacedReason(due: task.due, calendar: model.calendar)).font(.caption).foregroundStyle(.secondaryText)
                }
            }
            Spacer()
            Menu {
                Button("Datum …", systemImage: "calendar") { pickingDateFor = DateRequest(id: task.id, reportID: leftovers.reportID) }
                if let next = model.planning.nextPlanDay {
                    let title = LeftoverSheetText.forceMoveTitle(day: next, today: model.planning.today, calendar: model.calendar)
                    Button(title, systemImage: "arrow.right.circle") {
                        leftovers.resolve(task.id, action: .move(next), planning: model.planning)
                    }
                }
                Button("Erledigt", systemImage: "checkmark.circle") {
                    leftovers.resolve(task.id, action: .complete, planning: model.planning)
                }
                .disabled(task.id.source.isRemote)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).minimumTapTarget().frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(leftovers.pending.contains(task.id))
            .accessibilityLabel("Verschieben")
            .accessibilityHint(Text(verbatim: leftovers.failures[task.id] ?? ""))
        }
    }

    private func undoLeftover(_ report: LeftoverSheet.Report) {
        leftovers.show(nil)
        Task {
            for move in report.moves.reversed() { await model.planning.undo(move) }
            // The same group may still be offered by the capsule of "Planen".
            if model.planning.lastMoveGroup == report.moves { model.planning.clearMoveGroupUndo() }
        }
    }

    /// "Andere …" of the question about the friends: closes the wrap-up and shows the page "Freunde".
    private func openFriends() {
        model.closeSheet()
        // A sheet that opens in the same update in which another one closes is dropped (as with "Wochenplanung starten").
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            environment.openFriends()
        }
    }

    /// "Bible Study starten", or the open session of the latest study when there is one.
    private func openBibleStudy(environment: AppEnvironment) {
        if let last = environment.notes.lastSession, last.completedAt == nil {
            bibleSheet = JournalSheetTarget(id: last.noteID)
        } else {
            isStartingBibleStudy = true
        }
    }

    /// The journal entry of the day this wrap-up belongs to, created from the template when there is none.
    private func openJournal() {
        let entry = environment.notes.openJournalEntry(dayKey: NoteDayKey.string(day))
        journalSheet = JournalSheetTarget(id: entry.id)
    }
}

/// The task a date is picked for in the result list.
private struct DateRequest: Identifiable {
    let id: TaskID
    let reportID: UUID
}

/// The journal entry shown in a sheet over the wrap-up.
struct JournalSheetTarget: Identifiable {
    let id: UUID
}

/// The section "Routinen" of "Erfassen": one row per routine for the shown day; past days stay readable and fillable.
struct RoutinesSection: View {
    let model: RoutinesModel
    let day: PlanDay
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 22

    var body: some View {
        ActionGridLayout {
            routine("Tagesstart", symbol: "sun.max", detail: model.captureStartDetail(day)) { model.openStart(day) }
            routine("Tagesabschluss", symbol: "bed.double", detail: model.captureEveningDetail(day)) { model.openEvening(day) }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func routine(_ title: LocalizedStringResource, symbol: String, detail: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: symbol)
                            .frame(width: iconWidth)
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                    Text(title).fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One point of the evening checklist: check mark, name, and at the end the time it reminds with a bell (RO7b). A checked point
/// that would remind says that it does not remind any more tonight. With the largest text sizes the time moves below the name.
private struct ChecklistRow: View {
    let title: String
    let isChecked: Bool
    let reminds: Bool
    let clock: String?
    let detail: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isChecked ? Color.green : Color.secondaryText)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondaryText) }
                }
                if dynamicTypeSize.isAccessibilitySize { EmptyView() } else { Spacer() }
                if let clock { ChecklistClock(clock: clock, reminds: reminds) }
            }
        }
    }

    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
    }
}

/// "🔔 22:00": the time of a point, with the bell when it reminds. The bell is named for VoiceOver.
struct ChecklistClock: View {
    let clock: String
    let reminds: Bool

    var body: some View {
        HStack(spacing: 4) {
            if reminds { Image(systemName: "bell").accessibilityLabel("erinnert") }
            Text(clock).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(Color.secondaryText)
    }
}

/// Texts of the checklist rows as static functions, so they can be tested.
enum ChecklistText {
    /// "abgehakt, erinnert heute nicht mehr" for a checked point that would remind; otherwise `nil`.
    static func sheetDetail(_ item: ChecklistItem, isChecked: Bool, reminds: Bool) -> String? {
        item.offsetMinutes != nil && isChecked && reminds ? String(localized: "abgehakt, erinnert heute nicht mehr") : nil
    }

    /// "22:00": the time the point is anchored to; `nil` without an offset.
    static func clock(_ item: ChecklistItem, bedtime: Int, calendar: Calendar) -> String? {
        item.offsetMinutes.map {
            DateText.time(minutes: RoutineSchedule.anchorMinutes(bedtimeMinutes: bedtime, offsetMinutes: $0), calendar: calendar)
        }
    }

    /// "60 min vorher · 22:00"; `nil` without an offset.
    static func settingsDetail(_ item: ChecklistItem, bedtime: Int, calendar: Calendar) -> String? {
        guard let offset = item.offsetMinutes, let clock = clock(item, bedtime: bedtime, calendar: calendar) else { return nil }
        return String(localized: "\(offset) min vorher · \(clock)")
    }
}
