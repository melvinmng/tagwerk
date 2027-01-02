import SwiftUI
import TagwerkCore

struct RootView: View {
    private let initialPrivacyChoice: ((Bool, Bool) -> Void)?

    init(initialPrivacyChoice: ((Bool, Bool) -> Void)? = nil) {
        self.initialPrivacyChoice = initialPrivacyChoice
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var learningImport: LearningFileRequest?
    @State private var calendarImport: CalendarImport?
    @State private var selectedTab = 0
    @Environment(\.scenePhase) private var scenePhase
    @State private var editingTask: TaskItem?
    @State private var openEvent: DayEntry?
    @State private var recurringEdit: RecurringEdit?
    @State private var sheetCoordinator = RootSheetCoordinator()
    /// "Abschließen" of the session capsule asks "Bis wohin gelesen?" in a sheet.
    @State private var endingBibleSession: BibleSessionEndModel?
    /// The question "Kontakt festhalten?" that is open as a sheet.
    @State private var promptTarget: FriendContactPrompt?

    /// K1 (the separate place of the tab bar) did not hold on iOS 27: the search tab sits inside the bar.
    /// The fallback K2 puts the button top right in every tab (`AssistantButton`).
    private var tabSelection: Binding<Int> {
        Binding(get: { selectedTab }, set: { tab in
            guard tab != selectedTab else { return }
            // Only explicit tab selections. Never record the health log or programmatic routes.
            switch tab {
            case 0: AppTelemetry.client.record(.tabsPlan)
            case 1: AppTelemetry.client.record(.tabsTasks)
            case 2: AppTelemetry.client.record(.tabsSettings)
            case 4: AppTelemetry.client.record(.tabsPlugins)
            default: break
            }
            selectedTab = tab
        })
    }

    private var assistantPresented: Binding<Bool> {
        Binding(get: { environment.assistant.isPresented }, set: { environment.assistant.isPresented = $0 })
    }

    private var focusPresented: Binding<Bool> {
        Binding(get: { environment.focus.isPresented }, set: { environment.focus.isPresented = $0 })
    }

    private var startRequest: Binding<FocusTimerModel.StartRequest?> {
        Binding(get: { environment.focus.pendingStart }, set: { environment.focus.pendingStart = $0 })
    }

    private var routinesSheet: Binding<RoutinesModel.Sheet?> {
        Binding(get: { environment.routines.sheet }, set: { environment.routines.sheet = $0 })
    }

    private var searchPresented: Binding<Bool> {
        Binding(get: { environment.isSearchPresented }, set: { environment.isSearchPresented = $0 })
    }

    private var shareItem: Binding<ShareInboxItem?> {
        Binding(get: { environment.shareInbox.current }, set: { if $0 == nil { environment.shareInbox.dismissCurrent() } })
    }

    /// Any sheet over the tabs; shared items wait until none is open (no sheet over a sheet). The question after the task of a friend
    /// was ticked off counts as long as it is waiting or open.
    private var hasOpenSheet: Bool {
        hasOtherOpenSheet || promptTarget != nil || environment.friends.contactPrompt != nil
    }

    /// Any sheet over the tabs except the question after the task of a friend was ticked off, which waits for them.
    private var hasOtherOpenSheet: Bool {
        WakeStore.shared.active != nil || editingTask != nil || openEvent != nil || recurringEdit != nil
            || environment.routines.sheet != nil
            || environment.isSearchPresented || environment.assistant.isPresented || environment.focus.isPresented
            || environment.focus.pendingStart != nil || endingBibleSession != nil
            || environment.goalPlanning.stage != nil || environment.shareInbox.current != nil
            || environment.waiting.sheet != nil || environment.waiting.moveDateRequest != nil
    }

    struct RecurringEdit: Identifiable {
        var id: String { item.id + "\(day)" }
        let item: RecurringItem
        let day: PlanDay
    }

    var body: some View {
        tabsWithSheets
        .modifier(WakePresentation())
        .onChange(of: activeFinanceBalanceRequest, initial: true) { _, request in
            sheetCoordinator.enqueueFinanceBalance(request)
            flushCoordinatedSheets(delay: .milliseconds(250))
        }
        .onChange(of: environment.friends.contactPrompt, initial: true) { _, prompt in
            sheetCoordinator.enqueueFriendPrompt(prompt)
            flushCoordinatedSheets(delay: .milliseconds(350))
        }
        .onChange(of: environment.financeTasks.offersBalanceTask) { _, offers in
            if !offers { environment.financeTasks.discardBalanceEntry() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { environment.financeTasks.discardBalanceEntry() }
        }
        .onChange(of: selectedTab) { _, tab in
            let finance = environment.financeTasks
            if tab != 4, finance.queuedBalanceEntry == nil { finance.discardBalanceEntry() }
        }
        .onChange(of: environment.pluginPath) { _, path in
            let finance = environment.financeTasks
            if path.last != TasksDestination.finance(.overview), finance.queuedBalanceEntry == nil { finance.discardBalanceEntry() }
        }
        .fullScreenCover(isPresented: showsSetup) {
            SetupView(model: environment.makeSetupModel(), loginModel: environment.makeGitHubLoginModel(),
                      chatGPTSignIn: ChatGPTSignInModel(ai: environment.ai)) {
                await environment.loadInitialSources()
            }
        }
    }

    private var mainTabs: some View {
        TabView(selection: tabSelection) {
            Tab("Planen", systemImage: "calendar", value: 0) {
                PlanView(model: environment.planning, isActive: selectedTab == 0,
                         onOpenTask: { id in
                             // The calendar behind the voice mode only scrolls; no second sheet (plan stage 2, point 17).
                             guard !environment.voiceMode.isRunning else { return }
                             editingTask = environment.taskList.items.first { $0.id == id }
                         },
                         onOpenEvent: { event in
                             guard !environment.voiceMode.isRunning else { return }
                             openEvent = .event(event, environment.planning.linkedTask(eventID: event.id)?.id)
                         },
                         onShowTask: showTask,
                         onEditRecurring: { item, day in
                             if !environment.voiceMode.isRunning { recurringEdit = RecurringEdit(item: item, day: day) }
                         })
            }

            Tab("Aufgaben", systemImage: "checklist", value: 1) {
                TaskListView(model: environment.taskList, isActive: selectedTab == 1, onShowDay: showDay,
                             onEditRecurring: { item, day in recurringEdit = RecurringEdit(item: item, day: day) })
            }

            // Value 3 keeps the existing tab values (0 Planen, 1 Aufgaben, 2 Einstellungen) stable.
            if environment.modules.isEnabled(.capture) {
                Tab("Erfassen", systemImage: "plus.circle", value: 3) {
                    CaptureView(model: environment.capture)
                }
            }

            Tab("Plugins", systemImage: "square.grid.2x2", value: 4) {
                PluginHome()
            }

            Tab("Einstellungen", systemImage: "gearshape", value: 2) {
                SettingsView()
            }
        }
    }

    private var tabsWithAccessories: some View {
        mainTabs
        // FO5b: the running focus session sits in the accessory of the tab bar, in every tab. A running Bible Study session takes
        // the place when no focus session runs (the tab bar has one accessory; the focus timer counts down, so it wins).
        .tabViewBottomAccessory(isEnabled: UndoCapsuleMetrics.isAccessoryVisible(focusRunning: environment.focus.isRunning,
                                                                           bibleSessionOpen: sessionCapsule != nil)) {
            if environment.focus.isRunning {
                FocusAccessoryBar()
            } else if let session = sessionCapsule {
                BibleSessionAccessoryBar(session: session, store: environment.notes,
                                         onOpen: { environment.openBibleSessionNote(session) },
                                         onComplete: { completeBibleSession(session) })
            }
        }
        // The one confirmation capsule over the tab bar; a sheet that stays open after "Erledigt" shows it itself.
        .undoCapsuleHost(.tabLevel(accessoryVisible: UndoCapsuleMetrics.isAccessoryVisible(
            focusRunning: environment.focus.isRunning, bibleSessionOpen: sessionCapsule != nil)))
        // Keep the tabs mounted for deep links, focus restoration, import sheets and the separate alarm window.
        .allowsHitTesting(initialPrivacyChoice == nil)
        .accessibilityHidden(initialPrivacyChoice != nil)
        .overlay {
            if let initialPrivacyChoice {
                TelemetryStartView(finish: initialPrivacyChoice)
                    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            }
        }
        .sheet(item: $endingBibleSession) { model in
            BibleSessionEndSheet(model: model) {}
        }
        .overlay(alignment: .topLeading) {
            // UI tests only: tells them that the demo data exists. Never shown outside the UI test mode.
            if UITestMode.isActive && environment.isDemoDataReady {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Demo data ready"))
                    .accessibilityIdentifier(AccessibilityID.App.demoReady)
            }
        }
        .uiTestSheets()
    }

    private var tabsWithTools: some View {
        @Bindable var focus = environment.focus
        return tabsWithAccessories
        .alert("Lernfokus nicht gestartet", isPresented: $focus.studyStartFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Prüfe, ob ein Fokus läuft, der Lernplan aktuell ist und du Zugriff auf die Lerneinheit und ihre Quellen hast.")
        }
        .sheet(isPresented: assistantPresented) {
            ChatView(assistant: environment.assistant)
                .modifier(UITestAppearance())
        }
        .sheet(isPresented: focusPresented) {
            FocusTimerView()
                .modifier(UITestAppearance())
        }
        // "Warte auf": the sheet and the questions of the actions hang here, so every place of the app can bring them up (day page,
        // search, editor). The task list shows the question after "Antwort erhalten" on its own row.
        .waitingPresentations()
        // The consent and the data sheet of the goal planning hang here, never on a row; the next step waits until a sheet has left.
        .sheet(item: Binding(get: { environment.goalPlanning.stage }, set: { if $0 == nil { environment.goalPlanning.dismissed() } }),
               onDismiss: { Task { await environment.goalPlanning.finishPresentation() } }) { stage in
            let flow = environment.goalPlanning
            switch stage {
            case .consent:
                GoalConsentSheet(onAgree: { flow.agree() }, onDecline: { flow.decline() })
            case .data(let session):
                GoalDataSheet(draft: session, initiallyOn: flow.initialSelection(for: session.package),
                              onBegin: { flow.begin(selected: $0, draft: session) }, onCancel: { flow.cancel() })
            }
        }
        .sheet(item: startRequest, onDismiss: { Task { await environment.focus.startSubmitted() } }) { request in
            FocusStartSheet(request: request, base: environment.settings.focusTimerSettings,
                            lastMinutes: environment.settings.focusLastStartMinutes,
                            suggestion: environment.modules.isEnabled(.experiments)
                                ? environment.planning.experiments.focusSuggestion : nil)
                .modifier(UITestAppearance())
        }
        .sheet(isPresented: searchPresented, onDismiss: { environment.closeSearch() }) {
            if let model = environment.activeSearch {
                SearchSheet(model: model,
                            onShowDay: { day in environment.closeSearch(); showDay(day) },
                            onShowTask: { id in environment.closeSearch(); showTask(id) },
                            onShowNoteFolder: { scope in environment.closeSearch(); environment.showNotes(scope) },
                            onShowMorningDay: { day in environment.closeSearch(); environment.showMorningDay(day) },
                            onShowSetting: { id in
                                guard let target = SettingsSearchIndex.target(forID: id) else { return }
                                environment.closeSearch()
                                environment.openSettings(target)
                            },
                            onShowGitHubTarget: { item in
                                environment.closeSearch()
                                environment.showProjectProgress(item.progressReference)
                            },
                            onShowFriend: { item in
                                environment.closeSearch()
                                environment.openFriend(item.id)
                            })
                    .modifier(UITestAppearance())
            }
        }
    }

    private var tabsWithNavigation: some View {
        tabsWithTools
        .background(KeyboardDismissalInstaller())
        // The Return key of every single-line field reads "Fertig" (#188 TA1a); fields with their own value keep it.
        .submitLabel(.done)
        .onChange(of: environment.assistant.isPresented) { _, presented in
            // The chat is its own sheet over the tabs; other sheets close first.
            if presented { editingTask = nil; openEvent = nil; recurringEdit = nil; environment.routines.sheet = nil; environment.closeSearch(); environment.focus.isPresented = false }
        }
        .onChange(of: environment.focus.isPresented) { _, presented in
            // The focus timer is a sheet over the tabs like the chat; other sheets close first.
            if presented { editingTask = nil; openEvent = nil; recurringEdit = nil; environment.routines.sheet = nil; environment.closeSearch(); environment.assistant.isPresented = false }
        }
        .modifier(PlanRefresh(planning: environment.planning, selected: selectedTab == 0))
        .onChange(of: environment.notificationNavigator.receivedCount, initial: true) { _, _ in openNotificationTarget() }
        .onChange(of: environment.router.receivedCount) { _, _ in openRouterTarget() }
        .onChange(of: environment.settings.setupCompleted) { _, _ in
            openNotificationTarget()
            openRouterTarget()
        }
        .sheet(item: $learningImport) { request in
            NavigationStack {
                LearningTransferView(initialFile: request.url)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetToolbarButton(.close) { learningImport = nil }
                        }
                    }
            }
        }
        .sheet(item: $calendarImport) { CalendarImportSheet(request: $0) }
        .onOpenURL { url in
            if url.isFileURL && url.pathExtension.lowercased() == "ics" {
                calendarImport = CalendarImport(url: url)
            } else if environment.settings.setupCompleted, learningImport == nil, let request = LearningFileRequest(url) {
                learningImport = request
            } else {
                environment.router.open(url)
            }
        }
        // An intent may set the route before the first render; then `onChange` never fires.
        .onAppear { openRouterTarget() }
        // A tap on a cold start arrives before the tasks are there. Local tasks load within one update, so the
        // loading set may never visibly change; the items and states do.
        .onChange(of: environment.taskList.loadingSources) { _, _ in openNotificationTarget() }
        .onChange(of: environment.taskList.items) { _, _ in openNotificationTarget() }
        .onChange(of: environment.taskList.sourceStates.mapValues { String(describing: $0) }) { _, _ in openNotificationTarget() }
        .onChange(of: environment.modules.isEnabled(.capture)) { _, enabled in
            if !enabled && selectedTab == 3 { selectedTab = 0 }
        }
        .onChange(of: environment.requestedTab) { _, tab in
            guard let tab else { return }
            if tab == 3 && !environment.modules.isEnabled(.capture) {
                environment.requestedTab = nil
                environment.openDisabledModule(.capture)
                return
            }
            selectedTab = tab
            environment.requestedTab = nil
        }
        .onAppear {
            environment.assistant.tools.onPlanned = {
                environment.assistant.isPresented = false
                selectedTab = 0
            }
        }
    }

    private var tabsWithSheets: some View {
        tabsWithNavigation
        .sheet(item: $editingTask) { task in
            AppTaskEditorSheet(item: task, onShowDay: showDay)
        }
        .modifier(PlanEntryPresentation(entry: $openEvent, model: environment.planning, onShowTask: showTask))
        .sheet(item: routinesSheet) { sheet in
            switch sheet {
            case .evening(let day):
                // A sheet is a hierarchy of its own: without the modifier the large text audit of "Tagesabschluss" would run in the standard size.
                EveningSheet(model: environment.routines, day: day, notes: environment.notes, isSignedIn: { environment.ai.isSignedIn },
                             isConcealed: { [environment] in environment.noteLock.isConcealed($0, in: environment.notes) })
                    .modifier(UITestAppearance())
                    .undoCapsuleHost(.sheet)
            case .start(let day): morningSheet(day)
            case .leftover:
                LeftoverSheet(planning: environment.planning, taskList: environment.taskList, onFinished: { _ in })
                    .undoCapsuleHost(.sheet)
            case .week:
                WeekPlanningSheet(model: environment.makeWeekPlanningModel()).modifier(UITestAppearance())
            case .resumeWeek(let week):
                WeekPlanningSheet(model: environment.makeWeekPlanningModel(resumeWeek: week)).modifier(UITestAppearance())
            case .plannedCards(let ids, let minutes):
                RecallStudyView(minutes: minutes, cardIDs: Set(ids)).modifier(UITestAppearance())
            case .recallStudy:
                RecallStudyView(fromWidget: true).modifier(UITestAppearance())
            case .advice:
                // A sheet is a hierarchy of its own, like the wrap-up: the text size of the UI tests has to reach it.
                AdviceSheet(model: environment.advice).modifier(UITestAppearance())
            }
        }
        .modifier(FriendContactPromptSheet(target: $promptTarget, offer: { prompt in
            sheetCoordinator.enqueueFriendPrompt(prompt)
            flushCoordinatedSheets(delay: .milliseconds(350))
        }))
        .sheet(item: $recurringEdit) { edit in
            RecurringEffortSheet(item: edit.item, day: edit.day, model: environment.planning)
        }
        .sheet(item: shareItem, onDismiss: { offerSharedItems() }) { item in
            ShareImportSheet(item: item)
        }
        .onChange(of: environment.shareInbox.refreshRequests) { _, _ in offerSharedItems() }
        .onChange(of: environment.settings.setupCompleted) { _, _ in offerSharedItems() }
        .onChange(of: hasOpenSheet) { _, open in if !open { flushCoordinatedSheets(delay: .milliseconds(350)) } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { flushCoordinatedSheets(delay: .milliseconds(250)) } }
        // The chat and the focus timer are sheets over the tabs; an open shared item closes first and stays in the inbox.
        .onChange(of: environment.assistant.isPresented) { _, presented in if presented { environment.shareInbox.dismissCurrent() } }
        .onChange(of: environment.focus.isPresented) { _, presented in if presented { environment.shareInbox.dismissCurrent() } }
        .onAppear { offerSharedItems() }
    }

    /// The session the capsule above the tab bar shows: the running Bible Study session, except while its note is the open page of
    /// "Aufgaben" (the bar above the text says it there).
    private var sessionCapsule: BibleStudySessionRecord? {
        guard let session = environment.notes.latestOpenSession else { return nil }
        if selectedTab == 4, environment.pluginPath.last == .note(session.noteID) { return nil }
        return session
    }

    /// "Abschließen" of the capsule: the same question as in the note and in the folder list.
    private func completeBibleSession(_ session: BibleStudySessionRecord) {
        guard let model = BibleSessionEndModel(session: session, store: environment.notes) else {
            environment.notes.completeSession(session.id)
            return
        }
        if model.asksForEnd { endingBibleSession = model } else { model.complete() }
    }

    /// "Aufgabe zeigen": the task list with the task scrolled into view and marked (design §13.8 G3).
    private func showTask(_ id: TaskID) {
        environment.tasksPath = []
        selectedTab = 1
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))  // let a sheet close and the tab appear first
            environment.taskList.highlight(id)
        }
    }

    /// Opens the task or day of a tapped notification once the task list can show it.
    private func openNotificationTarget() {
        guard environment.settings.setupCompleted,
              let route = environment.notificationNavigator.takeRoute(taskList: environment.taskList) else { return }
        editingTask = nil
        openEvent = nil
        recurringEdit = nil
        environment.routines.sheet = nil
        environment.closeSearch()
        environment.assistant.isPresented = false
        environment.focus.isPresented = false
        environment.focus.pendingStart = nil
        endingBibleSession = nil
        environment.goalPlanning.dismissed()
        environment.shareInbox.dismissCurrent()
        switch route {
        case .decisionReviews:
            if environment.modules.isEnabled(.decisions) {
                environment.pluginPath = [.decisions]
                selectedTab = 4
            } else {
                environment.openDisabledModule(.decisions)
            }
        case .task(let id): showTask(id)
        case .tasksTab:
            environment.tasksPath = []
            selectedTab = 1
        case .day(let day): showDay(day)
        }
    }

    /// Opens the target of a `tagwerk://` link or shortcut once setup is done; links only navigate.
    private func openRouterTarget() {
        guard let request = environment.router.takeRequest(setupCompleted: environment.settings.setupCompleted,
                                                           isModuleEnabled: { environment.modules.isEnabled($0) }) else { return }
        let hadOpenSheet = hasOpenSheet
        environment.shareInbox.dismissCurrent()
        promptTarget = nil
        environment.friends.dismissContactPrompt()
        editingTask = nil
        openEvent = nil
        recurringEdit = nil
        environment.routines.sheet = nil
        environment.closeSearch()
        environment.assistant.isPresented = false
        if request.route != .focus {
            environment.focus.isPresented = false
        }
        environment.focus.pendingStart = nil
        endingBibleSession = nil
        environment.goalPlanning.dismissed()
        if let required = AppRouter.requiredModule(for: request.route), !environment.modules.isEnabled(required) {
            environment.openDisabledModule(required)
            return
        }
        switch request.route {
        case .planToday: showToday()
        case .planUnplanned:
            environment.planning.showUnplanned()
            selectedTab = 0
        case .recallStudy:
            presentRoutine(afterSheetClosed: hadOpenSheet) {
                guard environment.recallWidget.isAllowed else {
                    environment.openSettings(SettingsTarget(path: SettingsDestination.modules.path, anchor: nil, focusedModule: .recall))
                    return
                }
                selectedTab = 4
                environment.pluginPath = [.recall]
                if let count = environment.recallWidget.refresh(), count > 0 {
                    environment.routines.sheet = .recallStudy
                }
            }
        case .adviceToday:
            if environment.advice.isEnabled, environment.advice.currentCard != nil {
                showToday()
                presentRoutine(afterSheetClosed: hadOpenSheet) { environment.advice.open() }
            } else {
                // Switched off: the link leads to the place where that can be changed (it never changes anything itself).
                environment.openSettings(SettingsTarget(path: [.routines], anchor: nil))
            }
        case .capture, .captureMeal, .captureWorkout, .review: selectedTab = 3
        case .shopping: environment.openShopping()
        case .routineStart:
            showToday()
            presentRoutine(afterSheetClosed: hadOpenSheet) { environment.routines.openStart() }
        case .routineEvening:
            showToday()
            presentRoutine(afterSheetClosed: hadOpenSheet) { environment.routines.openEvening() }
        case .routineWeek:
            showToday()
            presentRoutine(afterSheetClosed: hadOpenSheet) { environment.routines.openWeek() }
        case .notesDictate: environment.openDictatedNote()
        case .bibleStudyStart: environment.openBibleStudyStart()
        case .friends: environment.openFriends()
        case .focus:
            presentRoutine(afterSheetClosed: hadOpenSheet && !environment.focus.isPresented) {
                _ = environment.focus.open(url: FocusLink.url)
            }
        case .routineNow: break  // resolved to the start or the wrap-up by `AppRouter.takeRequest`
        }
    }

    /// Queues a share-inbox presentation through the shared root sheet coordinator.
    private func offerSharedItems() {
        sheetCoordinator.enqueueShareInbox()
        flushCoordinatedSheets(delay: .milliseconds(350))
    }

    /// The morning start. Like the wrap-up, a sheet is a hierarchy of its own: the text size of the UI tests has to reach it.
    private func morningSheet(_ day: PlanDay) -> some View {
        MorningSheet(model: environment.routines, day: day, notes: environment.notes, isSignedIn: { environment.ai.isSignedIn },
                     isConcealed: { [environment] in environment.noteLock.isConcealed($0, in: environment.notes) })
            .modifier(UITestAppearance())
    }

    /// SwiftUI drops a sheet that is presented in the same update in which another one is dismissed, so the routine
    /// sheet goes through the coordinator when a sheet was open.
    private func presentRoutine(afterSheetClosed: Bool, _ present: @escaping @MainActor () -> Void) {
        guard afterSheetClosed else {
            present()
            return
        }
        sheetCoordinator.enqueueRoutine(present)
        flushCoordinatedSheets(delay: .milliseconds(350))
    }

    private func flushCoordinatedSheets(delay: Duration) {
        sheetCoordinator.scheduleFlush(
            after: delay,
            isReady: { scenePhase == .active && environment.settings.setupCompleted },
            isBlocked: { hasOpenSheet || PresentedSheet.isShown },
            isBlockedForFriendPrompt: { hasOtherOpenSheet || promptTarget != nil || PresentedSheet.isShown },
            onFinanceBalance: { request in
                let finance = environment.financeTasks
                guard finance.queuedBalanceEntry == request, finance.beginBalanceEntry(request) else { return false }
                selectedTab = 4
                environment.pluginPath = [.finance(.overview)]
                return true
            },
            onFriendPrompt: { prompt in
                guard environment.friends.contactPrompt == prompt, promptTarget != prompt else { return false }
                promptTarget = prompt
                return true
            },
            onShareInbox: {
                environment.shareInbox.refresh(canPresent: !hasOpenSheet && !PresentedSheet.isShown)
            }
        )
    }

    private var activeFinanceBalanceRequest: UUID? {
        guard scenePhase == .active, environment.settings.setupCompleted else { return nil }
        return environment.financeTasks.queuedBalanceEntry
    }

    private func showToday() {
        environment.planning.scope = .day
        environment.planning.showToday()
        selectedTab = 0
    }

    private func showDay(_ day: PlanDay) {
        environment.planning.scope = .day
        environment.planning.jump(to: day)
        selectedTab = 0
    }

    private var showsSetup: Binding<Bool> {
        Binding(get: { initialPrivacyChoice == nil && !environment.settings.setupCompleted }, set: { _ in })
    }
}

/// Keep the reload owner mounted when another tab is selected. The app also
/// needs fresh planning data on activation while the plan itself is hidden.
private struct PlanRefresh: ViewModifier {
    let planning: PlanningModel
    let selected: Bool
    @Environment(\.scenePhase) private var scenePhase

    private struct Visibility: Equatable {
        let active: Bool
        let selected: Bool
        var visible: Bool { active && selected }
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: Visibility(active: scenePhase == .active, selected: selected)) { old, new in
                if old.visible && !new.visible { planning.planBecameHidden(at: planning.now()) }
                if new.visible && !old.visible {
                    planning.planBecameVisible(at: planning.now(), timeZone: .current, becameActive: !old.active)
                } else if new.active && !old.active {
                    planning.refreshLocalDay(at: planning.now(), timeZone: .current, becameActive: true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                guard scenePhase == .active else { return }
                planning.refreshLocalDay(at: planning.now(), timeZone: .current)
            }
            .task(id: planning.pageRequest) {
                guard scenePhase == .active else { return }
                planning.runsBackgroundLoads = true
                await planning.reload()
            }
    }
}
