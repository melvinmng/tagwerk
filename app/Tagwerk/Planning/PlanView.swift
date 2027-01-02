import SwiftUI
import TagwerkCore

/// The "Planen" tab: Tag / Woche / Monat with navigation (design §7).
struct PlanView: View {
    @Bindable var model: PlanningModel
    var isActive: Bool = true
    let onOpenTask: (TaskID) -> Void
    let onOpenEvent: (CalendarEvent) -> Void
    let onShowTask: (TaskID) -> Void
    let onEditRecurring: (RecurringItem, PlanDay) -> Void
    @State private var gitHubEdit: InboxEdit?
    @State private var deleting: TaskItem?
    @State private var planningDateFor: TaskItem?
    @State private var dueDateFor: TaskItem?
    @State private var creatingEvent = false
    /// The event probe opened from the "＋" menu (or by the UI test argument).
    @State private var probe: EventProbeLaunch?
    /// The scenario of `-TagwerkUITestProbe` opens once per launch, not at every return to the tab.
    @State private var openedProbeScenario = false
    @State private var preparingDeadline: ImportantDeadline?
    /// Width of the window; the date title takes the longest form that fits next to the bar buttons (PL16b).
    @State private var windowWidth: CGFloat = 0

    @Environment(AppEnvironment.self) private var environment
    /// The notice of the `UndoCenter` each confirmation of the plan handed over, to withdraw it when its state is cleared.
    @State private var localNoticeIDs: [LocalUndo: UUID] = [:]

    /// The confirmations of the plan ("Verworfen", "Dupliziert", "Verschoben", "Übernommen") are notices of the central
    /// `UndoCenter`, so there is one capsule on the topmost surface and a younger one replaces an older one. The models keep the state
    /// the undo needs; this view hands it over when it appears and withdraws the notice when the state is cleared.
    fileprivate enum LocalUndo: Hashable { case dismissed, duplicate, move, moveGroup, acceptAll }

    private func sync(_ kind: LocalUndo, _ notice: UndoCenter.Notice?) {
        if let notice {
            localNoticeIDs[kind] = notice.id
            environment.undo.show(notice)
        } else if let id = localNoticeIDs.removeValue(forKey: kind) {
            environment.undo.dismiss(id)
        }
    }

    /// "Vorschläge verworfen" with "Rückgängig" after "Verwerfen".
    private var dismissNotice: UndoCenter.Notice? {
        let planner = environment.planner
        guard !planner.lastDismissed.isEmpty else { return nil }
        var notice = UndoCenter.Notice(title: String(localized: "\(planner.dismissedCount) Vorschläge"),
                                       action: { Task { await planner.undoDismissAll() } })
        notice.caption = "Verworfen"
        notice.symbol = "sparkles"
        notice.actionHint = "Stellt verworfene Vorschläge wieder her"
        notice.onExpire = { planner.clearDismissUndo() }
        return notice
    }

    /// "Dupliziert" with "Rückgängig" after duplicating a block (mockup DU1).
    private var duplicateNotice: UndoCenter.Notice? {
        guard let copy = model.lastDuplicate else { return nil }
        let model = model
        var notice = UndoCenter.Notice(title: copy.title, action: { Task { await model.undoDuplicate() } })
        notice.caption = "Dupliziert"
        notice.symbol = "plus.square.on.square"
        notice.actionHint = "Entfernt die Kopie aus dem Kalender"
        notice.onExpire = { if model.lastDuplicate?.id == copy.id { model.clearDuplicateUndo() } }
        return notice
    }

    /// After dragging a task to another day (mockup WT1): which blocks came along, with "Rückgängig".
    private var moveNotice: UndoCenter.Notice? {
        guard let move = model.lastMove, let task = model.taskList.items.first(where: { $0.id == move.taskID }) else { return nil }
        let model = model
        var notice = UndoCenter.Notice(title: task.title, action: { Task { await model.undoMove() } })
        notice.caption = switch move.movedBlocks {
        case 0: "Verschoben"
        default: "Verschoben · \(move.movedBlocks) Zeitblöcke mitgenommen"
        }
        notice.symbol = "arrow.left.arrow.right.circle.fill"
        notice.actionHint = "Verschiebt die Aufgabe und ihre Zeitblöcke zurück"
        notice.onExpire = { if model.lastMove == move { model.clearMoveUndo() } }
        return notice
    }

    /// After "Alle auf morgen" (plan-tomorrow, MP2): one "Rückgängig" for every moved task.
    private var moveGroupNotice: UndoCenter.Notice? {
        guard let moves = model.lastMoveGroup else { return nil }
        let model = model
        var notice = UndoCenter.Notice(title: String(localized: "\(moves.count) Aufgaben"), action: { Task { await model.undoMoveGroup() } })
        notice.caption = "Verschoben"
        notice.symbol = "arrow.left.arrow.right.circle.fill"
        notice.actionHint = "Verschiebt die Aufgaben und ihre Zeitblöcke zurück"
        notice.onExpire = { if model.lastMoveGroup == moves { model.clearMoveGroupUndo() } }
        return notice
    }

    /// After "Alle übernehmen": one "Rückgängig" for blocks, days, hours and moves (mockup AW1).
    private var acceptAllNotice: UndoCenter.Notice? {
        let planner = environment.planner
        guard let undo = planner.lastAcceptAll else { return nil }
        var notice = UndoCenter.Notice(title: String(localized: "\(undo.count) Vorschläge"), action: { Task { await planner.undoAcceptAll() } })
        notice.caption = "Übernommen"
        notice.symbol = "sparkles"
        notice.duration = 6
        notice.actionHint = "Stellt den Plan vor der Übernahme wieder her"
        notice.onExpire = { planner.clearAcceptUndo() }
        return notice
    }

    /// Hands the confirmations of the plan over to the `UndoCenter` when their state changes (a modifier of its own keeps the body
    /// light enough for the type checker).
    private var notices: PlanNoticeSync {
        PlanNoticeSync(model: model, planner: environment.planner, sync: { sync($0, $1) },
                       dismissed: { dismissNotice }, duplicate: { duplicateNotice }, move: { moveNotice },
                       moveGroup: { moveGroupNotice }, acceptAll: { acceptAllNotice })
    }

    @ViewBuilder private var scopeContent: some View {
        switch model.scope {
        case .day: DayView(model: model, onOpenTask: onOpenTask, onShowTask: onShowTask, onOpenEvent: onOpenEvent,
                           onEditRecurring: onEditRecurring, menuActions: menuActions, deadlineActions: deadlineActions)
        case .week: WeekView(model: model, onOpenTask: onOpenTask, onShowTask: onShowTask, menuActions: menuActions,
                             deadlineActions: deadlineActions)
        case .month:
            MonthView(model: model, onSelectDay: { day in
                model.scope = .day
                model.jump(to: day)
            }, onOpenEvent: onOpenEvent, onOpenTask: onOpenTask, deadlineActions: deadlineActions)
        }
    }

    @ToolbarContentBuilder private var planningToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            PlanTitleButton(model: model, windowWidth: windowWidth)
        }
            .sharedBackgroundVisibility(.hidden)
        // Search and ＋ share one glass area; the assistant stays apart on the outside.
        ToolbarItem(placement: .topBarTrailing) { SearchButton() }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { creatingEvent = true } label: { Label("Neuer Termin", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier(AccessibilityID.EventProbe.menuNewEvent)
                Button { probe = EventProbeLaunch(draft: model.newEventDraft(on: model.anchor)) } label: {
                    Label("Termin testen", systemImage: "scope")
                }
                .accessibilityIdentifier(AccessibilityID.EventProbe.menuProbe)
            } label: { Label("Hinzufügen", systemImage: "plus") }
                .accessibilityIdentifier(AccessibilityID.EventProbe.plusMenu)
        }
        AssistantToolbarItems { .planning(scope: model.scope, anchor: model.anchor) }
    }

    private var page: some View {
        scopeContent
            .clipped()
            .background(Color(.systemGroupedBackground))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if environment.routines.weekToResume != nil {
                        Button { environment.routines.resumeWeek() } label: {
                            Label("Zurück zur Wochenplanung", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .accessibilityIdentifier(AccessibilityID.WeekPlanning.resume)
                    }
                    PlanControlRow(model: model, width: windowWidth)
                }
                .background(Color(.systemBackground))
                .overlay(alignment: .bottom) { Divider() }
            }
            .opaqueNavigationBar(Color(.systemBackground))
            .modifier(notices)
            .navigationTitle("Planen")
            .toolbarTitleDisplayMode(.inline)
            // The date title replaces the bar title; the tab bar already says "Planen" (mockup PK2).
            .toolbar(removing: .title)
            .toolbar { planningToolbar }
    }

    private var livePage: some View {
        page
            // The seeded calendar and its task blocks are installed after the first appearance of the tab.
            .task(id: environment.isDemoDataReady) {
                guard environment.isDemoDataReady, let name = UITestMode.probeScenario, !openedProbeScenario else { return }
                openedProbeScenario = true
                probe = EventProbeScenario.launch(named: name, planning: model)
            }
            .refreshable { await model.taskList.reload(); await model.reload(remindersChanged: true) }
            .onChange(of: model.taskList.items) { _, _ in Task { await model.reload() } }
            // A new, changed or ended waiting mark changes what rests and what is due, without a change of the listed tasks.
            .onChange(of: model.taskList.waitingMarks) { _, _ in Task { await model.reload() } }
    }

    var body: some View {
        NavigationStack {
            livePage
                .confirmationDialog("Zeitblöcke mitverschieben?", isPresented: hasPendingDecision, titleVisibility: .visible) {
                    // Consume the decision before SwiftUI resets the presentation binding on dismissal.
                    Button("Mitverschieben") { Task.immediate { await model.resolveBlocks(move: true) } }
                    Button("Blöcke löschen", role: .destructive) { Task.immediate { await model.resolveBlocks(move: false) } }
                    Button("Abbrechen", role: .cancel) { model.cancelBlockDecision() }
                } message: {
                    Text("Für diese Aufgabe gibt es geplante Zeitblöcke im Kalender.")
                }
                .confirmationDialog(deleting.map(TaskListView.deleteQuestion) ?? "", isPresented: isDeleting,
                                    titleVisibility: .visible, presenting: deleting) { item in
                    Button(TaskListView.deleteTitle(for: item), role: .destructive) {
                        AppTelemetry.client.record(.tasksDelete); Task { await model.taskList.delete(item.id); await model.reload() }
                    }
                }
                .sheet(item: $gitHubEdit) { request in
                    AppTaskEditorSheet(item: request.item, allowsComments: true, respectsOffline: true, inboxIntent: request.intent)
                }
                .sheet(item: $planningDateFor) { item in
                    RescheduleDateSheet(item: item, planning: true, plannedDay: model.plannedDay(of: item.id),
                                        calendar: model.calendar, now: model.now()) { day in
                        AppTelemetry.client.record(.planningAssign); Task { await model.assign(item.id, to: PlanDay(day)) }
                    }
                }
                .sheet(item: $dueDateFor) { item in
                    RescheduleDateSheet(item: item, calendar: model.calendar, now: model.now()) { day in
                        AppTelemetry.client.record(.tasksPostpone); Task { await model.taskList.reschedule(item.id, option: .date(day)) }
                    }
                }
                .sheet(isPresented: $creatingEvent) { NewEventSheet(model: model, day: model.anchor) }
                .eventProbeSheet(planning: model, launch: $probe)
                .sheet(item: $preparingDeadline) { deadline in
                    PreparationSheet(deadline: deadline, model: model)
                }
                .alert("Hinweis", isPresented: hasError) {
                    Button("OK") { model.clearError(); environment.taskList.clearError() }
                } message: { Text(model.lastError ?? environment.taskList.lastError ?? "") }
        }
    }

    /// Deadline rows in day, week and month (DL2): open, jump to the day, preparation.
    private var deadlineActions: DeadlineActions {
        DeadlineActions(openEvent: onOpenEvent, openTask: onOpenTask,
                        showDay: { day in
                            model.scope = .day
                            model.jump(to: day)
                        },
                        prepare: { preparingDeadline = $0 })
    }

    private func menuActions(for item: TaskItem) -> TaskMenuActions {
        let writable = model.taskList.sourceStates[item.id.source]?.isOffline != true
        return TaskMenuActions(
            plan: { option in AppTelemetry.client.record(.planningAssign); Task { await model.plan(item.id, option: option) } },
            planOnDate: { planningDateFor = item },
            moveDue: { option in AppTelemetry.client.record(.tasksPostpone); Task { await model.taskList.reschedule(item.id, option: option) } },
            moveDueOnDate: { dueDateFor = item },
            complete: { AppTelemetry.client.record(.tasksComplete); Task { await model.taskList.complete(item.id); await model.reload() } },
            delete: { deleting = item },
            editEffort: model.recurringItem(for: item, on: model.anchor).map { recurring in
                { onEditRecurring(recurring, model.anchor) }
            },
            isWritable: writable,
            editGitHub: { gitHubEdit = $0 },
            plannedText: model.plannedText(for: item.id),
            setStatus: { projectID, status in
                Task {
                    await model.taskList.setStatus(item.id, subContainerID: projectID, to: status)
                    await model.reload()
                }
            }
        )
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var hasPendingDecision: Binding<Bool> {
        Binding(get: { isActive && !environment.isSearchPresented && model.pendingBlockDecision != nil },
                set: { if !$0 { model.cancelBlockDecision() } })
    }

    /// The errors of the plan and those of the task list: a failed "Rückgängig", "Erledigt" or reschedule from the plan reports in the
    /// task list, which `PlanView` did not show (the search and the task list do).
    private var hasError: Binding<Bool> {
        Binding(get: { isActive && !environment.isSearchPresented && (model.lastError != nil || environment.taskList.lastError != nil) },
                set: { if !$0 { model.clearError(); environment.taskList.clearError() } })
    }
}

/// Watches the states of the plan's confirmations and shows or withdraws the matching notice of the `UndoCenter`.
private struct PlanNoticeSync: ViewModifier {
    let model: PlanningModel
    let planner: AIPlanner
    let sync: (PlanView.LocalUndo, UndoCenter.Notice?) -> Void
    let dismissed: () -> UndoCenter.Notice?
    let duplicate: () -> UndoCenter.Notice?
    let move: () -> UndoCenter.Notice?
    let moveGroup: () -> UndoCenter.Notice?
    let acceptAll: () -> UndoCenter.Notice?

    private var acceptKey: String? {
        planner.lastAcceptAll.map { "\($0.count)-\($0.batches.map(\.id))" }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: planner.lastDismissed.map(\.id)) { _, _ in sync(.dismissed, dismissed()) }
            .onChange(of: model.lastDuplicate?.id) { _, _ in sync(.duplicate, duplicate()) }
            .onChange(of: model.lastMove) { _, _ in sync(.move, move()) }
            .onChange(of: model.lastMoveGroup) { _, _ in sync(.moveGroup, moveGroup()) }
            .onChange(of: acceptKey) { _, _ in sync(.acceptAll, acceptAll()) }
    }
}
