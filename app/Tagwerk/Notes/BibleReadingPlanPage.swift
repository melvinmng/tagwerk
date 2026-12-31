import SwiftUI
import TagwerkCore

/// The overview of the reading plan (#239, mockup LP-C): progress, the button that starts the next section, every section with its
/// state, and the menu to change the pace, end or delete the plan. A page of the navigation stack of "Aufgaben".
struct BibleReadingPlanPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isStartingSession = false
    @State private var isChangingPace = false
    @State private var isCreating = false
    @State private var tappedSection: Int?
    @State private var isConfirmingEnd = false
    @State private var isConfirmingDelete = false

    private var store: NoteStore { environment.notes }
    private var calendar: Calendar { environment.planning.calendar }
    private var today: PlanDay { environment.routines.eveningDay }

    /// The running plan, else the plan closed last.
    private var record: BibleReadingPlanRecord? { store.activeReadingPlan ?? store.latestClosedReadingPlan }

    var body: some View {
        Group {
            if let record, let plan = record.plan {
                content(record, plan)
            } else {
                ContentUnavailableView {
                    Label("Kein Leseplan", systemImage: "list.bullet.rectangle")
                } actions: {
                    if let resumable = store.resumableReadingPlan {
                        resumeButton(resumable, displayedPlanID: nil)
                    }
                    Button("Leseplan anlegen") { isCreating = true }
                        .accessibilityIdentifier("readingPlan.create")
                }
            }
        }
        .navigationTitle("Leseplan")
        .opaqueNavigationBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let record { ToolbarItem(placement: .topBarTrailing) { menu(record) } }
        }
        .confirmationDialog("Leseplan beenden? Sitzungen und Notizen bleiben erhalten.", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
            Button("Plan beenden", role: .destructive) { if let record { store.closeReadingPlan(record) } }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog("Leseplan löschen? Sitzungen und Notizen bleiben erhalten.", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Plan löschen", role: .destructive) {
                if let record { store.deleteReadingPlan(record, undo: environment.undo) }
                dismiss()
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .sheet(isPresented: $isStartingSession) {
            BibleStudyStartSheet(store: store) { noteID in environment.pluginPath.append(.note(noteID)) }
        }
        .sheet(isPresented: $isChangingPace) {
            if let record = store.activeReadingPlan { BibleReadingPlanSheet(store: store, editing: record) { _ in } }
        }
        .sheet(isPresented: $isCreating) {
            BibleReadingPlanSheet(store: store) { _ in }
        }
    }

    // MARK: Content

    private func content(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan) -> some View {
        ScrollViewReader { proxy in
            List {
                headSection(record, plan)
                sectionsList(record, plan)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sessionSection(record, plan)
            }
            .onAppear {
                // Without animation, so a UI test and "Bewegung reduzieren" see the list at rest.
                if record.isActive, plan.doneCount < plan.sections.count { proxy.scrollTo(plan.doneCount, anchor: .center) }
            }
            .onChange(of: record.isActive) { _, isActive in
                if isActive, let next = plan.next { proxy.scrollTo(next.index, anchor: .center) }
            }
        }
        .confirmationDialog(sectionDialogTitle(plan), isPresented: sectionDialogBinding, titleVisibility: .visible, presenting: tappedSection) { index in
            sectionActions(record, plan, index)
        } message: { index in
            Text(sectionDialogMessage(record, plan, index))
        }
    }

    private func headSection(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan) -> some View {
        let book = BibleBooks.book(key: record.book)
        let done = plan.doneCount
        let total = plan.sections.count
        let progress = BibleReadingPlanText.progressValue(done: done, total: total)
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                if let book { Text(BibleReadingPlanText.scopeTitle(book: book, plan: plan, locale: locale)).font(.headline) }
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .accessibilityLabel("Leseplan")
                    .accessibilityValue(progress)
                    .accessibilityIdentifier("readingPlan.progress")
                Text(progress).font(.subheadline).foregroundStyle(.secondaryText)
                if record.isActive {
                    activeStatus(plan)
                } else if let closedAt = record.closedAt {
                    Text(BibleReadingPlanText.closedHeadline(isFinished: plan.isFinished, closedAt: closedAt, done: done, total: total,
                                                             calendar: calendar, locale: locale))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// The expected end and, while days were missed, the neutral note about the backlog with the way out (LP5).
    @ViewBuilder private func activeStatus(_ plan: BibleReadingPlan) -> some View {
        if let end = plan.projectedEnd(today: today, calendar: calendar) {
            Text(BibleReadingPlanText.expectedEnd(end, calendar: calendar, locale: locale)).font(.subheadline).foregroundStyle(.secondaryText)
        }
        if case .behind(let days) = plan.status(today: today, calendar: calendar) {
            Text(BibleReadingPlanText.backlog(readingDays: days)).font(.subheadline).foregroundStyle(.secondaryText)
            if let record = store.activeReadingPlan {
                Button { store.redistributeReadingPlan(record, today: today, undo: environment.undo) } label: {
                    WrappingTextLabel(text: String(localized: "Ab heute neu verteilen"), alignment: .center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .secondaryFormAction()
                .tint(.primary)
                .accessibilityIdentifier("readingPlan.redistribute")
            }
        }
    }

    @ViewBuilder private func sessionSection(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan) -> some View {
        if record.isActive, let next = plan.next, let book = BibleBooks.book(key: record.book) {
            VStack {
                if let running = store.latestOpenSession {
                    Button { environment.openBibleSessionNote(running) } label: {
                        Text("Sitzung fortsetzen").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryFormAction()
                    .tint(Color.primary)
                    .foregroundStyle(Color(.systemBackground))
                    .accessibilityIdentifier("readingPlan.startSession")
                } else {
                    Button { isStartingSession = true } label: {
                        let place = "\(book.name(locale: locale)) \(next.passage.text())"
                        BibleSessionStartLabel(place: place)
                    }
                    .primaryFormAction()
                    .tint(Color.primary)
                    .foregroundStyle(Color(.systemBackground))
                    .accessibilityIdentifier("readingPlan.startSession")
                }
            }
            .padding(.horizontal).padding(.vertical, 8).background(Color(.systemGroupedBackground))
        } else if !record.isActive {
            VStack {
                let create = Button { isCreating = true } label: {
                    Text("Neuen Leseplan anlegen")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("readingPlan.create")
                if let resumable = store.resumableReadingPlan {
                    resumeButton(resumable, displayedPlanID: record.id)
                    create.secondaryFormAction().tint(.primary)
                } else {
                    create.primaryFormAction().tint(.primary)
                }
            }
            .padding(.horizontal).padding(.vertical, 8).background(Color(.systemGroupedBackground))
        }
    }

    private func resumeButton(_ record: BibleReadingPlanRecord, displayedPlanID: UUID?) -> some View {
        let id = record.id
        let title: String
        if id != displayedPlanID, let plan = record.plan, let book = BibleBooks.book(key: record.book) {
            let scope = BibleReadingPlanText.scopeTitle(book: book, plan: plan, locale: locale)
            title = String(localized: "Leseplan fortsetzen · \(scope)")
        } else {
            title = String(localized: "Leseplan fortsetzen")
        }
        return Button { store.resumeReadingPlan(id: id, today: today) } label: {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .primaryFormAction()
        .tint(.primary)
        .accessibilityIdentifier("readingPlan.resume")
    }

    private func sectionsList(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan) -> some View {
        Section {
            ForEach(Array(plan.sections.enumerated()), id: \.offset) { index, section in
                let isNext = record.isActive && index == plan.doneCount
                let state = BibleReadingPlanText.sectionState(index: index, plan: plan, isActive: record.isActive, today: today, calendar: calendar, locale: locale)
                Button { tappedSection = index } label: {
                    row(index: index, passage: section.passage.text(), state: state, isRead: index < plan.doneCount)
                }
                .tint(.primary)
                .disabled(!record.isActive && index >= plan.doneCount)
                .id(index)
                .listRowBackground(isNext ? Color.accentColor.opacity(0.14) : nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(BibleReadingPlanText.sectionName(number: index + 1)), \(section.passage.text())")
                .accessibilityValue(state)
                .accessibilityAddTraits(isNext ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("readingPlan.section.\(index + 1)")
            }
        }
    }

    private func row(index: Int, passage: String, state: String, isRead: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isRead ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isRead ? Color.green : Color.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(passage).font(.body)
                Text(state).font(.subheadline).foregroundStyle(.secondaryText)
            }
            Spacer(minLength: 8)
            if !dynamicTypeSize.isAccessibilitySize {
                Text("\(index + 1)").font(.subheadline).foregroundStyle(.secondaryText).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: Section dialog

    private var sectionDialogBinding: Binding<Bool> {
        Binding(get: { tappedSection != nil }, set: { if !$0 { tappedSection = nil } })
    }

    private func sectionDialogTitle(_ plan: BibleReadingPlan) -> String {
        guard let index = tappedSection, plan.sections.indices.contains(index) else { return "" }
        return "\(BibleReadingPlanText.sectionName(number: index + 1)) · \(plan.sections[index].passage.text())"
    }

    /// Exactly one action: an unread section can be marked read (together with the ones before it), a read one can be opened again.
    @ViewBuilder private func sectionActions(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan, _ index: Int) -> some View {
        if index >= plan.doneCount {
            if record.isActive {
                Button("Bis hier als gelesen markieren") { store.markReadingPlanRead(record, throughSection: index) }
            }
        } else {
            Button("Ab hier wieder öffnen") { store.reopenReadingPlan(record, fromSection: index) }
        }
        Button("Abbrechen", role: .cancel) {}
    }

    private func sectionDialogMessage(_ record: BibleReadingPlanRecord, _ plan: BibleReadingPlan, _ index: Int) -> String {
        if index >= plan.doneCount {
            return record.isActive ? BibleReadingPlanText.markMessage(first: plan.doneCount + 1, last: index + 1) : ""
        }
        return BibleReadingPlanText.reopenMessage(first: index + 1, last: plan.doneCount)
    }

    // MARK: Menu

    private func menu(_ record: BibleReadingPlanRecord) -> some View {
        Menu {
            if record.isActive, record.plan != nil {
                Button("Pensum ändern") { isChangingPace = true }
                Button("Plan beenden") { isConfirmingEnd = true }
            }
            Button("Plan löschen", role: .destructive) { isConfirmingDelete = true }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Mehr")
        .accessibilityIdentifier("readingPlan.menu")
    }
}
