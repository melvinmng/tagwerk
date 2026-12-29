import AIKit
import Foundation
import GitHubKit
import HealthBridge
import Network
import Observation
import RemindersKit
import SwiftData
import TagwerkCore

/// Creates the long-lived objects once and wires them together.
@MainActor
@Observable
final class AppEnvironment {
    let modelContainer: ModelContainer
    let gateway: EventKitGateway
    /// Reminders for tasks, planning, the weekly review and the shopping list; the gateway unless a test passes a fake.
    let reminderStore: any ReminderStore
    let settings: AppSettings
    /// Categories of the shopping list and the learned assignments (phase 5).
    let shoppingCategories: ShoppingCategoryStore
    /// The shopping list; reads and writes the chosen reminder list.
    let shopping: ShoppingModel
    /// "Mit ChatGPT sortieren"; sends item names only after consent and on the user's tap.
    let shoppingSorter: ShoppingSorter
    let recipeImporter: RecipeImporter
    let recipeTranslator: RecipeTranslator
    /// "Artikel übersetzen"; one checked request with item names only, after the same consent as sorting and on the user's tap.
    let shoppingTranslator: ShoppingTranslator
    /// Items the share extension left for the app (#165); read when the app becomes active, confirmed by the user.
    let shareInbox: ShareInboxModel
    /// "Mit ChatGPT zusammenfassen" on a shared mail (#166); sends only after consent and on the user's tap.
    let mailSummarizer: MailSummarizer
    /// Notes stored on this device only (phase 5); never sent to ChatGPT.
    let notes: NoteStore
    let backup: BackupService
    private(set) var cloud: CloudSync?
    /// The lock session of the notes (NL1a): hides locked notes and private folders until the device owner is checked.
    let noteLock: NoteLock
    /// The lock session of the finance area; separate from the one of the notes.
    let financeLock: FinanceLock
    let taskList: TaskListModel
    let financeTasks: FinanceTasks
    /// The one confirmation capsule ("Erledigt", "Vergeben", the plan's "Verschoben" …) with its timer; drawn by `undoCapsuleHost`.
    let undo = UndoCenter()
    let planning: PlanningModel
    /// The local ratings of the cognitive load of tasks ("Anspruch"); the store of the planning model, so both clean it together.
    var taskLoads: TaskLoadStore { planning.taskLoads }
    /// Travel times before events with a place; asks Apple Maps only for addresses (#168).
    let travelTimes: TravelTimeService
    /// Address completion for the home address in the settings; the simulator can answer with fixed suggestions.
    let addressSuggester: any AddressSuggesting
    let jira: JiraConnection
    let gitHubTokens: TokenManager
    let gitHubLoginClient: DeviceFlowClient
    let gitHub: GitHubTaskProvider
    /// ChatGPT session, client and model choice. Creating it sends nothing (§8.4).
    let ai: AIEnvironment
    /// "Tag/Woche/Monat planen" with ChatGPT; calls only on the user's tap.
    let planner: AIPlanner
    /// "Tag planen" by rules, without AI and without the network; computes only on the user's tap (day planner design §6).
    let dayPlanner: DayPlanner
    /// The assistant chat (design §8.3); sends only what the user writes.
    let assistant: AssistantModel
    /// Reads answers aloud (plan voice-chat).
    let voiceOutput: VoiceOutputModel
    /// A fresh recognizer per conversation; the demo launch argument replaces it with a scripted one.
    let makeRecognizer: @MainActor () -> SpeechRecognizing
    /// The voice mode of the assistant chat (SP5a).
    let voiceMode: VoiceModeController
    /// Per-entry reminder lists that replace the default reminders (plan P4).
    let reminderOverrides: ReminderOverrideStore
    /// Puts the default list for calendar events into the alarms of the events of the shown calendars, once per event (see `EventAlarmDefaults`).
    let eventAlarmDefaults: EventAlarmDefaults
    /// Deadline notifications (design 2b §9); never calls an AI feature.
    let notifications: NotificationScheduler
    /// Target of a tapped notification until the app shows it.
    let notificationNavigator = NotificationNavigator()
    /// Target of a `tagwerk://` link or a shortcut until the app shows it (phase 4).
    let router = AppRouter()
    /// Delegate of the system notification center; held here because the center keeps it weakly.
    @ObservationIgnored private(set) lazy var notificationDelegate = NotificationDelegate(
        navigator: notificationNavigator, router: router, skipBibleStudy: { [weak self] in await self?.skipBibleStudyToday() })
    /// Meals, water and workouts (phase 3); mirrored to Health only after the user allowed it.
    let intake: IntakeStore
    /// Goal plans ("Zielstände"); the plan of a day is the goal that holds on it.
    let goals: GoalStore
    /// "Meine Lebensmittel": own foods with values per 100 g, per 100 ml or per piece.
    let foods: FoodStore
    /// The Health values kept for each day, and the budget that follows from them (one place for every screen).
    let dayHealth: DayHealthStore
    let budgets: DayBudgets
    let health: any HealthStoring
    /// Height, birth year and sex for the cross-check of goals, from Health or typed.
    let bodyProfile: BodyProfileStore
    let healthMirror: HealthMirror
    let capture: CaptureModel
    /// The way into the chat "Ziele planen": sign-in, consent, data sheet, chat.
    let goalPlanning: GoalPlanningFlow
    /// Habits of the "Erfassen" tab, their counter in "Planen" and in the widget (phase 7).
    let habits: HabitsModel
    /// Day entries and the evening checklist of the routines (phase 7).
    let routineStore: RoutineStore
    /// The friends and their contact history. Nothing of it goes to the AI, the widget or the assistant's tools.
    let friendsStore: FriendsStore
    /// The finance data (accounts, balances, items, goals, calculations). Nothing of it goes to the AI, the widget or the assistant's tools.
    let financeStore: FinanceStore
    /// The waiting marks ("Warte auf"): Tagwerk only, never written to a source. Person and note stay on this device (not in the
    /// AI planning, the assistant's tools, the widget or the watch).
    let waitingStore: WaitingStore
    /// The finance data as the views read them: the switch of the module and the figures of the overview. Created at first use.
    @ObservationIgnored private(set) lazy var finance = FinanceModel(store: financeStore, lock: financeLock, settings: settings)
    /// The actions on waiting marks and the sheet and questions they bring up. Created at first use.
    @ObservationIgnored private(set) lazy var waiting = WaitingModel(
        store: waitingStore, taskList: taskList, planning: planning, undo: undo,
        defaultDays: { [settings] in settings.waitingDefaultDays })
    /// The friends as the views read them: lamp sections, counts for the row in "Aufgaben", "Heute gesehen", the suggestion in the
    /// morning start and the question after the task of a friend was ticked off.
    let friends: FriendsModel
    /// The question "Wen hast du heute gesehen?" of the evening wrap-up. Created at first use.
    @ObservationIgnored private(set) lazy var friendEvening = FriendEveningModel(
        store: friendsStore, rhythm: { [settings] in settings.friendRhythm },
        isEnabled: { [settings] in settings.friendEveningQuestionEnabled })
    /// The routine sheets, the evening line and the evening wrap-up (phase 7).
    let routines: RoutinesModel
    /// The daily advice (#364): today's card, its switches and the main switch for the widget.
    let advice: AdviceModel
    /// Repeating evening (and morning) reminders; their own scheduler outside the 50-slot deadline budget.
    let routineNotifications: RoutineNotificationScheduler
    /// Meal estimates with ChatGPT; only after consent and a tap (main design §7).
    let mealEstimator: MealEstimator
    /// Whether the device is online, for the buttons that need the network.
    let connectivity: ConnectivityMonitor
    /// The online search in Open Food Facts (decision LM1d); sends nothing without consent and a contact address.
    let productLookup: any ProductLookingUp
    /// Reads the nutrition table of a package from a photo; same consent as the estimate, only on a tap (decision LM3b).
    let labelReader: LabelReader
    /// Focus timer sessions and the collection (plan P3, #161); stays on this device.
    let focusStore: FocusStore
    /// The focus timer: one session at a time, Live Activity and one notification at the end of the phase.
    let focus: FocusTimerModel
    /// Measures the actual effort when a task is completed and cuts a block that ended early (plan P3, #162).
    let effort: EffortTracker
    /// Writes the snapshot file the widget reads (phase 4); `directory == nil` in tests and unsigned builds.
    let snapshotWriter: WidgetSnapshotWriter
    /// What the controls read while the app is closed (App Group); `nil` in tests and without the group.
    let controlState: ControlState?
    /// Talks to the Apple Watch app; `TagwerkApp` installs it at launch, `nil` in tests and where the watch is unsupported.
    @ObservationIgnored var watchBridge: WatchBridge?
    /// Reads events for the search away from the main thread; its own read-only store.
    let eventSearcher: any EventSearching
    /// Reminders as tasks; also the source of the completed ones for the search.
    private let remindersProvider: RemindersTaskProvider
    /// The clock of the routine notifications and "Heute nicht"; tests pin it.
    private let routineClock: () -> Date
    /// The search sheet is open. Set through `openSearch()`; assistant, notifications and links close it.
    var isSearchPresented = false
    /// The model of the open (or last) search sheet; it holds nothing after `close()`.
    @ObservationIgnored private(set) var activeSearch: SearchModel?
    /// Set by `DemoData` once the sample data is created; the UI tests wait for the marker view it drives.
    var isDemoDataReady = false
    /// Number of EventKit changes `startObservingChanges()` has finished handling, and whether one is being handled now.
    /// Calendar suggestions reload when this changes. UI tests also wait for it before reporting the app as ready.
    private(set) var storeChangesHandled = 0
    @ObservationIgnored private(set) var isHandlingStoreChange = false
    /// A tab another view asks to show (e.g. "Mit KI planen" from the task list jumps to "Planen").
    var requestedTab: Int?
    /// The items of the projects of the project progress (#332), shared by the overview, the project pages and the search.
    let projectProgress: ProjectProgressStore
    /// The local log of the changes the user makes to tasks; collects from its introduction, evaluated in a later stage of #332.
    let taskActivity: TaskActivityStore
    /// Pages on top of the task list (shopping list, notes); a deep link sets it to open the shopping list.
    /// A change that drops an open note leaves a line in the log (`NotesNavigationLog`), whether it was a pop or a replacement.
    var tasksPath: [TasksDestination] = []
    var pluginPath: [TasksDestination] = [] {
        didSet {
            guard case .note? = oldValue.last, !pluginPath.starts(with: oldValue) else { return }
            NotesNavigationLog.pathDroppedNote(old: oldValue.count, new: pluginPath.count, isPrefix: oldValue.starts(with: pluginPath))
        }
    }
    /// Pages on top of the settings (`SettingsDestination`); set by the UI test mode to open a settings page at launch.
    var settingsPath: [SettingsDestination] = []
    /// UI test mode only: the sheet to show over the tabs (`-TagwerkUITestScreen`); always `nil` otherwise.
    var uiTestSheet: UITestScreen?
    /// The row of the settings list to scroll to once the list is shown; the list resets it after scrolling.
    var settingsScrollTarget: SettingsAnchor?
    private let gitHubCache: SwiftDataGitHubCache
    private let gitHubCatalogStore: SwiftDataGitHubCatalogStore
    /// Shows a page or a row of the settings: used by the search. The caller closes what lies above the tabs.
    func openSettings(_ target: SettingsTarget) {
        settingsPath = target.path
        settingsScrollTarget = target.anchor
        requestedTab = 2
    }

    /// Age after which the repository/project catalog is fetched again.
    static let catalogMaxAge: TimeInterval = 5 * 60
    @ObservationIgnored private var changeObservation: Task<Void, Never>?
    @ObservationIgnored private var reconnectWatch: Task<Void, Never>?
    @ObservationIgnored private var jiraReconnectWatch: Task<Void, Never>?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var routineUpdates: Task<Void, Never>?
    @ObservationIgnored private var focusUpdates: Task<Void, Never>?
    @ObservationIgnored private var habitSourceUpdates: Task<Void, Never>?
    @ObservationIgnored private var notificationUpdates: Task<Void, Never>?
    @ObservationIgnored private var gitHubRegistration: Task<Void, Never>?
    @ObservationIgnored private var snapshotUpdates: Task<Void, Never>?
    @ObservationIgnored private var adviceSwitchUpdates: Task<Void, Never>?
    @ObservationIgnored private var pendingSnapshot: Task<Void, Never>?

    /// `notificationCenter` defaults to the system center, `health` to HealthKit and `reminderStore` to the
    /// EventKit gateway; tests and demo data pass fakes.
    /// The travel time service; the simulator can answer with fixed demo times (`-TagwerkDemoTravel`).
    private static func makeTravelTimes() -> TravelTimeService {
        #if DEBUG && targetEnvironment(simulator)
        if DemoTravelEstimator.isRequested { return TravelTimeService(estimator: DemoTravelEstimator(), cacheURL: nil) }
        #endif
        return TravelTimeService()
    }

    /// The device check of the note lock; the UI tests can fix its answer.
    private static func makeDeviceOwnerAuthenticator() -> any DeviceOwnerAuthenticating {
        #if DEBUG && targetEnvironment(simulator)
        if let answers = UITestMode.lockAuthentication { return FixedDeviceOwnerAuthenticator(answers: answers) }
        #endif
        return SystemDeviceOwnerAuthenticator()
    }

    private static func makeAddressSuggester() -> any AddressSuggesting {
        #if DEBUG && targetEnvironment(simulator)
        if DemoTravelEstimator.isRequested { return DemoAddressSuggester() }
        #endif
        return MapKitAddressSuggester()
    }

    private static func makeFoodStore(container: ModelContainer) -> FoodStore {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestFailFirstFoodSave") {
            var shouldFail = true
            return FoodStore(container: container, saveContext: { context in
                if shouldFail {
                    shouldFail = false
                    throw CocoaError(.fileWriteUnknown)
                }
                try context.save()
            })
        }
        #endif
        return FoodStore(container: container)
    }

    init(modelContainer: ModelContainer, notificationCenter: (any NotificationCenterClient)? = nil,
         health: (any HealthStoring)? = nil, snapshotWriter: WidgetSnapshotWriter? = nil,
         reminderStore: (any ReminderStore)? = nil, eventSearcher: (any EventSearching)? = nil,
         focusNotificationCenter: (any FocusNotificationCenter)? = nil, focusShield: FocusShieldController = FocusShieldController(),
         travelTimes: TravelTimeService? = nil, addressSuggester: (any AddressSuggesting)? = nil, shareInbox: ShareInbox? = nil,
         controlState: ControlState? = nil, controlReloader: ControlReloading? = nil,
         adviceWidgetReloader: @escaping (String) -> Void = { _ in },
         deviceOwnerAuthenticator: (any DeviceOwnerAuthenticating)? = nil,
         routineClock: @escaping () -> Date = Date.init) throws {
        self.modelContainer = modelContainer
        self.routineClock = routineClock
        self.controlState = controlState
        self.snapshotWriter = snapshotWriter ?? WidgetSnapshotWriter(directory: nil, reload: {})
        let context = modelContainer.mainContext
        let settings = try AppSettings.current(in: context)
        settings.migrateWorkoutGoalIfNeeded()
        settings.migrateVoiceAnswerLanguageIfNeeded()
        let gateway = EventKitGateway()
        let reminderStore: any ReminderStore = reminderStore ?? gateway
        let reminderOverrides = ReminderOverrideStore(context: context)
        let reminders = RemindersTaskProvider(store: reminderStore, estimates: SwiftDataEstimateStore(context: context),
                                              selectedListIDs: { settings.selectedReminderListIDs.map(Set.init) },
                                              excludedListID: { settings.shoppingListID },
                                              alarmAnchors: reminderOverrides)
        self.settings = settings
        self.gateway = gateway
        self.reminderStore = reminderStore
        let searcher: any EventSearching = eventSearcher ?? EventSearchReader()
        self.eventSearcher = searcher
        self.remindersProvider = reminders
        let attachments = NoteAttachmentStore(context: context)
        let noteStore = NoteStore(context: context, attachments: attachments)
        // The fixed folders must exist before the first frame; a restore may bring notes without them.
        noteStore.ensureDefaultFolders()
        attachments.purgeOrphans(existingNoteIDs: Set(noteStore.allNotes().map(\.id)))
        self.notes = noteStore
        let authenticator: any DeviceOwnerAuthenticating = deviceOwnerAuthenticator ?? Self.makeDeviceOwnerAuthenticator()
        self.noteLock = NoteLock(settings: settings, authenticator: authenticator)
        let financeLock = FinanceLock(settings: settings, authenticator: authenticator)
        self.financeLock = financeLock
        self.backup = BackupService(context: context, settings: settings, attachments: attachments,
                                    canProtectNotes: { authenticator.canAuthenticate() }, afterRestore: { [noteStore] in
            noteStore.ensureDefaultFolders()
            noteStore.save()
        })
        let shoppingCategories = ShoppingCategoryStore(context: context, settings: settings)
        self.shoppingCategories = shoppingCategories
        self.shopping = ShoppingModel(store: reminderStore, settings: settings, categories: shoppingCategories)
        // UI tests with `-TagwerkUITestGitHubTasks` have a GitHub source with invented issues in memory (no account, no network).
        let demoGitHubIssues = UITestMode.isGitHubTasksRequested ? DemoGitHubIssues(now: { UITestMode.now() }) : nil
        #if DEBUG && targetEnvironment(simulator)
        let jira = UITestMode.isActive
            ? JiraConnection(settings: settings, store: DemoJira.MemoryOnly(), transport: DemoJira.Service(), origin: "")
            : JiraConnection(settings: settings)
        #else
        let jira = JiraConnection(settings: settings)
        #endif
        self.jira = jira
        var taskProviders: [any TaskProvider] = [reminders, LocalTaskProvider(context: context)]
        if !UITestMode.isActive, let source = jira.restore() { taskProviders.append(source) }
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isJiraTasksRequested {
            taskProviders.append(jira.installDemo())
        }
        #endif
        if let demoGitHubIssues { taskProviders.append(DemoGitHubTaskProvider(issues: demoGitHubIssues)) }
        let taskList = TaskListModel(providers: taskProviders, now: { UITestMode.now() })
        self.taskList = taskList
        let planStore = PlanStore(context: context)
        let suggestionStore = SuggestionStore(context: context)
        let blockPlanner = BlockPlanner(store: gateway, planStore: planStore, links: EventLinkStore(context: context),
                                        settings: settings, calendar: .tagwerk)
        let travelTimes = travelTimes ?? Self.makeTravelTimes()
        self.travelTimes = travelTimes
        self.addressSuggester = addressSuggester ?? Self.makeAddressSuggester()
        self.planning = PlanningModel(taskList: taskList, calendarStore: UITestMode.calendarStore(wrapping: gateway),
                                      reminderStore: reminderStore, planStore: planStore,
                                      efforts: RecurringEffortStore(context: context), blocks: blockPlanner, settings: settings,
                                      marks: EventMarkStore(context: context), suggestions: suggestionStore,
                                      now: { UITestMode.now() }, travelTimes: travelTimes)

        let clientID = Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String ?? ""
        // GitHub requests fail after 15 s instead of the default 60 s, so the cache appears quickly offline.
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        let transport = URLSessionTransport(session: URLSession(configuration: configuration))
        let loginClient = DeviceFlowClient(clientID: clientID, transport: transport)
        let tokens = TokenManager(store: KeychainCredentialStore(), client: loginClient)
        self.gitHubLoginClient = loginClient
        self.gitHubTokens = tokens
        let cache = SwiftDataGitHubCache(context: context)
        let catalogStore = SwiftDataGitHubCatalogStore(context: context)
        self.gitHubCache = cache
        self.gitHubCatalogStore = catalogStore
        self.gitHub = GitHubTaskProvider(
            api: GitHubAPI(transport: transport, tokens: tokens),
            tokens: tokens,
            cache: cache,
            catalogStore: catalogStore,
            personalStore: SwiftDataPersonalIssuePlans(container: context.container),
            selectedProjectIDs: { settings.selectedProjectIDs.map(Set.init) }
        )
        let ai = AIEnvironment.make(settings: settings)
        self.ai = ai
        self.planner = AIPlanner(responder: ai.client, model: { try await ai.selectedModel() }, planning: planning,
                                 store: suggestionStore, consumeModelFallback: {
                                     defer { ai.modelFallbackNotice = false }
                                     return ai.modelFallbackNotice
                                 })
        self.dayPlanner = DayPlanner(planning: planning, planner: planner, store: suggestionStore)
        planner.workAhead = { settings.aiWorkAhead }
        planner.longerDays = { AIPlanner.LongerDays(rawValue: settings.aiLongerDays) ?? .forDeadlines }
        planner.preferences = { settings.aiPlanningRules }
        let tools = AppTools(taskList: taskList, planning: planning, planner: planner,
                             events: { interval in gateway.events(in: interval, calendarIDs: nil) },
                             gitHub: { [taskList] in taskList.provider(for: .github) as? GitHubTaskProvider },
                             shopping: shopping,
                             search: SearchToolSources(
                                 events: Self.searchEventSource(searcher: searcher, store: reminderStore, planning: planning, settings: settings),
                                 calendarNames: Self.searchCalendarNames(planning: planning),
                                 completedTasks: Self.searchCompletedSource(reminders: reminders, taskList: taskList),
                                 // The only source of notes for the assistant: `NoteToolAccess` leaves private notes out.
                                 notes: { [noteStore] in Self.assistantSearchNotes(store: noteStore) },
                                 shopping: Self.searchShoppingSource(shopping: shopping),
                                 searchOnline: Self.searchOnlineSource(taskList: taskList),
                                 notesAllowed: { settings.noteAssistantConsent }),
                             noteAccess: NoteToolAccess(store: noteStore))
        tools.summaryAccess = { [taskList, settings, reminderStore] task, group, child in
            switch task.id.source {
            case .local: return true
            case .reminders:
                return reminderStore.accessState == .fullAccess && task.container.id != settings.shoppingListID
                    && (settings.selectedReminderListIDs?.contains(task.container.id) ?? true)
            case .github:
                guard let provider = taskList.provider(for: .github) as? GitHubTaskProvider,
                      provider.login != nil else { return false }
                let selection = settings.selectedProjectIDs.map(Set.init) ?? provider.defaultSelectedProjectIDs
                return task.statuses.contains { placement in
                    (!child || placement.subContainerID == group.id) && selection.contains(placement.subContainerID)
                        && !GitHubMapping.isDone(placement.current)
                }
            case .jira:
                guard let provider = taskList.provider(for: .jira) as? JiraTaskProvider else { return false }
                return provider.api.session.active && provider.isListed(task)
            }
        }
        self.assistant = AssistantModel(responder: ai.client, sharing: ai.sharing, tools: tools, model: { try await ai.selectedModel() },
                                        store: ChatStore(context: context), planning: planning)
        self.voiceOutput = VoiceOutputModel(speaker: SystemSpeaker(), audio: SystemVoiceAudioSession.shared, preferences: {
            VoiceOutputModel.Preferences(germanVoiceID: settings.voiceGermanVoiceID, englishVoiceID: settings.voiceEnglishVoiceID,
                                         rate: settings.voiceRate)
        })
        let voiceOutput = self.voiceOutput
        // Withdrawing the consent ends the note session, from the settings screen as well as from a backup restore.
        assistant.watchNoteConsent { settings.noteAssistantConsent }
        // Locking a note ends the note session: the chat forgets what it read of notes before.
        noteStore.onNoteLocked = { [weak assistant] in assistant?.endNoteSession() }
        // The notes chat: the tools wrap the app tools and select notes only through `NoteToolAccess`.
        let noteAccess = NoteToolAccess(store: noteStore)
        assistant.noteTools = NoteChatTools(base: tools, access: noteAccess, hasConsent: { settings.noteAssistantConsent })
        assistant.hasNoteConsent = { settings.noteAssistantConsent }
        assistant.readPolicy = { ReadAloudPolicy(rawValue: settings.voiceReadAloud) ?? .never }
        assistant.announcesActions = { settings.voiceAnnounceActions }
        assistant.fixedVoiceLanguage = { settings.contentLanguages.fixedAnswerLanguage }
        assistant.shoppingLanguage = { settings.contentLanguages.shoppingLanguage() }
        assistant.readAutomatically = { id, text, fallback in voiceOutput.speak(id: id, text: text, explicit: false, fallback: fallback) }
        #if DEBUG && targetEnvironment(simulator)
        let demoVoice = ProcessInfo.processInfo.arguments.contains("-TagwerkDemoVoice")
        let makeRecognizer: @MainActor () -> SpeechRecognizing = {
            demoVoice ? DemoSpeechRecognizer() as SpeechRecognizing : AppleSpeechRecognizer(kind: .dictation)
        }
        #else
        let makeRecognizer: @MainActor () -> SpeechRecognizing = { AppleSpeechRecognizer(kind: .dictation) }
        #endif
        self.makeRecognizer = makeRecognizer
        self.voiceMode = VoiceModeController(
            assistant: assistant, makeRecognizer: makeRecognizer, output: voiceOutput, tone: SystemTonePlayer(),
            audio: SystemVoiceAudioSession.shared,
            settings: {
                VoiceModeController.Settings(language: settings.contentLanguages.dictationLanguage(at: .chat),
                                             sendDelay: settings.voiceModeSendDelay, silenceLimit: settings.voiceModeSilenceLimit)
            })
        self.voiceMode.onLanguageSwitched = { settings.rememberDictationLanguage($0, at: .chat) }
        let gitHubProvider = self.gitHub
        assistant.reader = GitHubRepositoryReader(api: gitHubProvider.api)
        let shopping = self.shopping
        assistant.shoppingItemName = { id in shopping.openItems.first { $0.id == id }?.name }
        assistant.gitHubDirectory = { [taskList] in taskList.provider(for: .github) as? GitHubTaskProvider }
        assistant.issueReference = { id in
            gitHubProvider.issueReference(for: id).map { IssueReference(repository: $0.repository, number: $0.number, nodeID: $0.nodeID) }
        }
        let deadlineMarks = self.planning.deadlineMarks
        self.reminderOverrides = reminderOverrides
        // Switched off in the UI tests (their demo calendars must stay as they are) and until the user has saved defaults of their own:
        // the built-in "Keine" must never strip the alarms of events nobody chose it for.
        self.eventAlarmDefaults = EventAlarmDefaults(
            store: gateway, records: CalendarAlarmRecordStore(context: context),
            defaults: { [gateway, settings] in
                guard !UITestMode.isActive, gateway.calendarAccessState == .fullAccess, settings.reminderDefaultsData != nil else { return nil }
                return settings.reminderDefaults
            },
            calendarIDs: { [planning = self.planning] in planning.readableCalendarIDs() })
        taskList.reminderMarkInputs = { [reminderOverrides, settings] in (reminderOverrides.overrides(), settings.reminderDefaults) }
        planning.eventReminderOverrides = { [reminderOverrides] in reminderOverrides.overrides() }
        self.notifications = NotificationScheduler(
            center: notificationCenter ?? SystemNotificationCenter(), taskList: taskList,
            deadlineEvents: { interval, ids in
                gateway.calendarAccessState == .fullAccess ? gateway.events(in: interval, calendarIDs: ids) : nil
            },
            markedDeadlines: MarkedDeadlineSource(calendarIDs: { Set(deadlineMarks.marks().map(\.calendarID)) },
                                                  markedIDs: { deadlineMarks.markedIDs(in: $0) }),
            settings: settings, reminderOverrides: reminderOverrides,
            // The calendars Tagwerk shows: the default list reaches the events of those, not of calendars the user hid.
            eventsWithReminders: { [planning = self.planning] interval in
                gateway.calendarAccessState == .fullAccess ? gateway.events(in: interval, calendarIDs: planning.readableCalendarIDs()) : nil
            },
            followUps: { [taskList] in taskList.followUpReminders })
        let healthStore = health ?? HealthKitStore()
        let intake = IntakeStore(context: context)
        let mirror = HealthMirror(store: intake, health: healthStore)
        self.health = healthStore
        self.bodyProfile = BodyProfileStore(settings: settings, health: healthStore, calendar: .tagwerk)
        self.intake = intake
        let goals = GoalStore(context: context, settings: settings, calendar: .tagwerk)
        goals.migrateIfNeeded()
        // Goals edited in the settings before the plans took over (one plan, never updated) carry over once; later it is a no-op.
        goals.reconcileWithSettings()
        self.goals = goals
        self.foods = Self.makeFoodStore(container: modelContainer)
        self.healthMirror = mirror
        let dayHealth = DayHealthStore(context: context, now: { UITestMode.now() })
        self.dayHealth = dayHealth
        let budgets = DayBudgets(intake: intake, goals: goals, dayHealth: dayHealth, health: healthStore, settings: settings,
                                 calendar: .tagwerk, now: { UITestMode.now() })
        self.budgets = budgets
        // The chat "Ziele planen": its own tools; the plan of today is the base every proposal builds on.
        let goalDay = { PlanDay(date: Date(), calendar: .tagwerk) }
        assistant.goalTools = GoalChatTools(hasConsent: { settings.goalPlanningConsent }, currentPlan: { budgets.plan(on: goalDay()) },
                                            adopt: { goals.adopt($0) }, today: goalDay)
        assistant.hasGoalConsent = { settings.goalPlanningConsent }
        // Withdrawing the consent ends the goal session: the package is dropped and the history in memory is reduced to its stored form.
        assistant.watchGoalConsent { settings.goalPlanningConsent }
        // Hosted tests wait for the neighbour read, so it never outlives the store of its test; the app lets it run behind the page.
        let waitsForPrefetch = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || UITestMode.isActive
        self.capture = CaptureModel(store: intake, mirror: mirror, health: healthStore, settings: settings, budgets: budgets,
                                  now: { UITestMode.now() }, waitsForPrefetch: waitsForPrefetch)
        // An adopted goal plan reaches the head of "Erfassen" and the widget at once, not with the next reload.
        assistant.goalTools?.onAdopted = { [capture] in Task { await capture.reload() } }
        let goalData = GoalDataBuilder(intake: intake, budgets: budgets, weights: capture.weights, health: healthStore,
                                       bodyProfile: bodyProfile, goals: goals, calendar: .tagwerk, now: Date.init)
        self.goalPlanning = GoalPlanningFlow(settings: settings, builder: goalData, assistant: assistant, isSignedIn: { ai.isSignedIn })
        self.routineStore = RoutineStore(context: context)
        let friendsStore = FriendsStore(context: context, now: { UITestMode.now() }, calendar: .tagwerk)
        self.friendsStore = friendsStore
        if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGitHubWaiting") {
            settings.gitHubContactLinks["alex"] = .addressBook(identifier: "demo-alex", name: "Alex Weber")
        }
        taskList.blockerContact = { [settings, friendsStore] key in
            settings.remoteContactLinks[key]?.resolve(in: friendsStore)
        }
        let friends = FriendsModel(store: friendsStore, rhythm: { [settings] in settings.friendRhythm },
                                   showNotice: { [undo = self.undo] in undo.show($0) }, settings: settings,
                                   tasks: .live(taskList: taskList))
        self.friends = friends
        let financeStore = FinanceStore(context: context, now: { UITestMode.now() }, calendar: .tagwerk)
        self.financeStore = financeStore
        let financeTasks = FinanceTasks(store: financeStore, settings: settings, lock: financeLock, taskList: taskList)
        self.financeTasks = financeTasks
        let waitingStore = WaitingStore(context: context, now: { UITestMode.now() }, calendar: .tagwerk)
        self.waitingStore = waitingStore
        // The habit sources of the routines read the evening wrap-ups, the journal and the Bible Study sessions.
        let routineDays = self.routineStore
        let noteDays = self.notes
        self.habits = HabitsModel(store: HabitStore(context: context), intake: intake, health: healthStore, settings: settings,
                                  daySources: HabitDaySources(closedDays: { routineDays.closedDays(in: $0) },
                                                              journalDays: { noteDays.journalDays(in: $0) },
                                                              bibleStudyDays: { noteDays.completedSessionDays(in: $0) }),
                                  now: { UITestMode.now() })
        self.mealEstimator = MealEstimator(responder: ai.client, model: { try await ai.selectedModel() },
                                           hasConsent: { settings.mealEstimationConsent })
        let lookupTransport: any HTTPTransport
        let connectivity: ConnectivityMonitor
        #if DEBUG && targetEnvironment(simulator)
        if DemoProductTransport.isRequested {
            lookupTransport = DemoProductTransport()
            connectivity = ConnectivityMonitor(fixed: true)
        } else {
            lookupTransport = ProductLookup.makeTransport()
            connectivity = ConnectivityMonitor()
        }
        #else
        lookupTransport = ProductLookup.makeTransport()
        connectivity = ConnectivityMonitor()
        #endif
        self.connectivity = connectivity
        self.productLookup = ProductLookup(
            transport: lookupTransport, hasConsent: { settings.foodLookupConsent }, contact: { settings.foodLookupContact },
            isOnline: { connectivity.isOnline },
            version: { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" })
        self.labelReader = LabelReader(responder: ai.client, model: { try await ai.selectedModel() },
                                       hasConsent: { settings.mealEstimationConsent })
        self.shoppingSorter = ShoppingSorter(responder: ai.client, model: { try await ai.selectedModel() },
                                             hasConsent: { settings.hasShoppingSortConsent })
        self.shoppingTranslator = ShoppingTranslator(responder: ai.client, model: { try await ai.selectedModel() },
                                                     hasConsent: { settings.hasShoppingSortConsent })
        self.recipeImporter = RecipeImporter(responder: ai.client, model: { try await ai.selectedModel() },
                                             hasConsent: { settings.shoppingRecipeConsent })
        self.recipeTranslator = RecipeTranslator(responder: ai.client, model: { try await ai.selectedModel() },
                                                 hasConsent: { settings.shoppingRecipeConsent })
        self.shareInbox = ShareInboxModel(inbox: shareInbox, isSetupCompleted: { settings.setupCompleted })
        self.mailSummarizer = MailSummarizer(responder: ai.client, model: { try await ai.selectedModel() },
                                             hasConsent: { settings.mailSummaryConsent })
        let planning = self.planning
        let localTasks = LocalTaskProvider(context: context)
        self.routines = RoutinesModel(
            store: routineStore, planning: planning, taskList: taskList, habits: habits, settings: settings,
            completedCount: { interval in
                // Same readers as the weekly review: reminders (without the shopping list) and local tasks.
                let listIDs = ShoppingListFilter.taskListIDs(selected: settings.selectedReminderListIDs.map(Set.init),
                                                             all: reminderStore.lists().map(\.id), shopping: settings.shoppingListID)
                return await reminderStore.completionDates(in: interval, listIDs: listIDs).count
                    + localTasks.completionDates(in: interval).count
            },
            // The same clock as the plan, so the wrap-up belongs to the day and the weekday the plan shows (the UI tests pin both).
            now: { UITestMode.now() },
            // GitHub issues closed that day; `nil` while GitHub is not connected (asked at every use).
            closedIssueCount: { [taskList] in
                guard let gitHub = taskList.provider(for: .github) as? GitHubTaskProvider else { return nil }
                return { interval in try await gitHub.closedIssueCount(in: interval) }
            },
            jiraClosedCount: { [taskList] in
                guard let jira = taskList.provider(for: .jira) as? JiraTaskProvider else { return nil }
                return { interval in try await jira.closedIssueDates(in: interval).count }
            })
        let routinesModel = self.routines
        self.advice = AdviceModel(
            settings: settings, deck: AdviceDeck.shared(for: .current), calendar: .tagwerk, controlState: controlState,
            reloadWidget: { adviceWidgetReloader(AdviceWidgetKind.identifier) }, openSheet: { routinesModel.sheet = .advice })
        // The Bible Study reminder reads the sessions of the notes: which days are done and where reading goes on.
        let bibleStudyNotes = self.notes
        self.routineNotifications = RoutineNotificationScheduler(
            center: notificationCenter ?? SystemNotificationCenter(), store: routineStore, settings: settings, now: routineClock,
            bibleStudyCompletedDays: { bibleStudyNotes.completedSessionDays(in: $0) },
            bibleStudyNextPassage: { showsPassage, locale in
                // LP9: a running reading plan names its next section; without one the reminder continues the last session.
                if let plan = bibleStudyNotes.reminderPlanPassage() {
                    return BibleStudyReminders.planPassageText(bookName: plan.book.name(locale: locale), passage: plan.passage,
                                                               showsPassage: showsPassage, locale: locale)
                }
                let continuation = bibleStudyNotes.reminderContinuation()
                return BibleStudyReminders.nextPassageText(bookName: continuation?.book.name(locale: locale), next: continuation?.next,
                                                           showsPassage: showsPassage, locale: locale)
            })
        let routines = self.routines
        let routineNotifications = self.routineNotifications
        // A started or completed session changes the verse the reminder names and the days that get one.
        bibleStudyNotes.onBibleStudyChanged = { Task { await routineNotifications.reschedule() } }
        // A checked point must not remind on that evening any more; unchecking plans the reminder again while it is ahead.
        routines.onChecklistToggled = { id, day, isChecked in
            if isChecked {
                await routineNotifications.itemChecked(id, on: day)
            } else {
                await routineNotifications.reschedule()
            }
        }
        let focusStore = FocusStore(context: context)
        self.focusStore = focusStore
        let focus = FocusTimerModel(store: focusStore, settings: { settings.focusTimerSettings }, activity: FocusActivityController(),
                                    notifications: FocusNotificationScheduler(center: focusNotificationCenter),
                                    controlState: controlState, controlReloader: controlReloader,
                                    shield: focusShield, asksDurationAtStart: { settings.focusAsksDurationAtStart })
        self.focus = focus
        focus.postponeTask = { key in
            guard let id = TaskID(key: key) else { return }
            await planning.assign(id, to: planning.planDay(for: .tomorrow), moveBlocks: true)
        }
        focus.installIntentHandler()
        let effort = EffortTracker(store: focusStore, blocks: blockPlanner, calendarStore: gateway, settings: settings)
        self.effort = effort
        // Only the expected minutes per task go to the planning, and only while the setting is on.
        planner.expectedMinutes = { effort.expectedMinutes(for: $0) }
        planning.trimmedBlockLookup = { effort.trimmedBlocks(among: $0) }
        taskList.onCompletedItem = { [friends] item, date in
            // A timer running for the task ends first, so its focus time counts for this completion.
            await focus.didComplete(taskKey: item.id.key)
            if await effort.didComplete(item, at: date) { await planning.reload() }
            // The task "Bei … melden" of a friend: the question "Kontakt festhalten?" follows.
            await MainActor.run { friends.taskCompleted(item.id) }
            financeTasks.taskCompleted(item.id)
        }
        taskList.onHandedOver = { id in await planning.didHandOver(id) }
        taskList.onCompletionFailed = { id in await planning.didFailCompletion(id) }
        let taskActivity = TaskActivityStore(context: context)
        self.taskActivity = taskActivity
        taskList.onActivity = { entries in taskActivity.record(entries) }
        // "Rückgängig" after completing a task takes the completion out of the log again, so the progress does not count it.
        taskList.onActivityReverted = { entries in taskActivity.remove(entries) }
        // A move of the planned work day in "Planen" is a reschedule as well (the due date is logged by the task list).
        planStore.onDayMoved = { id, from, to in
            taskActivity.recordPlanDayMove(of: id, from: from, to: to, among: taskList.items, at: taskList.now())
        }
        // "Widerrufen" of a move takes its entry back; the way back is no reschedule of its own.
        planStore.onDayMoveUndone = { id, undone, restored in
            taskActivity.removePlanDayMove(of: id, from: restored, to: undone)
        }
        // The UI test mode shows fixed demo data and keeps nothing on the device.
        let projectProgress = ProjectProgressStore(
            sources: (UITestMode.isActive
                ? ProjectProgressSources.demo(now: { UITestMode.now() }, gitHubIssues: demoGitHubIssues,
                                              includeGitHub: !UITestMode.isJiraTasksRequested || UITestMode.isGitHubTasksRequested)
                : ProjectProgressSources.live(taskList: taskList, settings: settings, reminderStore: reminderStore, gitHub: gitHubProvider,
                        estimates: SwiftDataEstimateStore(context: context),
                        time: ProjectTimeReader(focusStore: focusStore,
                                                blocks: { blockPlanner.blocks(forTaskKeys: $0, in: $1) },
                                                calendarAvailable: { gateway.calendarAccessState == .fullAccess }),
                        activity: { taskActivity.entries() },
                        context: context, recordActivity: { taskActivity.record($0) })).includingJira(taskList: taskList),
            cache: UITestMode.isActive ? nil : SwiftDataProjectProgressCache(context: context),
            now: { UITestMode.now() })
        self.projectProgress = projectProgress
        taskList.onCompletionChanged = { id, isCompleted in
            if !isCompleted { financeTasks.balanceTaskReopened(id) }
            // "Rückgängig": the sample goes and a block that was cut gets its end back, before the plan reads again.
            if !isCompleted, await effort.didReopen(id) { await planning.reload() }
            await planning.didChangeCompletion(id, isCompleted: isCompleted)
            await MainActor.run {
                routines.focusChanged(id, isCompleted: isCompleted)
                // A question that is still open goes away; the task belongs to the person again.
                if !isCompleted { friends.taskReopened(id) }
            }
            // A project that is open (the board of GitHub, a list of Reminders) lists the task in its old state otherwise, up to five
            // minutes. The reading runs on its own: the hooks of the next completion and "Rückgängig" do not wait for the network.
            Task { @MainActor in await projectProgress.refreshLoaded(containingTask: id) }
        }
        taskList.onAssignmentChanged = { id in
            Task { @MainActor in await projectProgress.refreshLoaded(containingTask: id) }
        }
        // The waiting marks follow the task list (completing, deleting, handing over, complete loads). After the hooks above, so the
        // mark of a reopened task is back before the plan reads again.
        WaitingWiring.connect(store: waitingStore, taskList: taskList, defaultDays: { [settings] in settings.waitingDefaultDays })
        taskList.onIssueAccessLost = { [weak self] id in
            if id.source == .jira { self?.assistant.tools.clearJiraResults() }
            self?.activeSearch?.evaluate()
            projectProgress.removeInaccessibleIssue(id)
            self?.notifications.scheduleSoon()
        }
        // Each service forgets only its own cached data after an expired or revoked sign-in.
        taskList.onSignedOut = { [weak self] source in
            if source == .jira {
                self?.assistant.tools.clearJiraResults()
                self?.activeSearch?.evaluate()
                jira.disconnect(expired: true)
                projectProgress.clearJira()
                Task { await self?.notifications.removeNotifications(of: .jira) }
            }
            if source == .github {
                self?.activeSearch?.gitHubSignedOut()
                self?.gitHub.forgetAccount()
                cache.clear()
                catalogStore.clear()
                projectProgress.clearGitHub()
            }
        }
        // "Erledigt" on the Live Activity can start the app in the background, where no list is loaded yet: the tasks
        // are loaded first (with GitHub registered), because completing needs the displayed item and its version.
        focus.completeTask = { [weak self] key in
            guard let self, let id = TaskID(key: key) else { return }
            if !taskList.items.contains(where: { $0.id == id }) { await loadTasksInBackground() }
            await taskList.complete(id)
        }
        // The confirmation capsule: the task list offers "Rückgängig" (also before the write has ended) and tells when an issue
        // left the lists; the central capsule shows it on the topmost surface.
        let undo = self.undo
        taskList.onUndoOffered = { [weak self] offer in
            var notice = UndoCenter.Notice(id: offer.token, title: offer.title, action: {
                Task {
                    // The projects that list the task follow through `onCompletionChanged`, like for any other completion.
                    await taskList.undoComplete()
                    await planning.reload()
                    await self?.activeSearch?.refresh()
                }
            })
            notice.onExpire = { taskList.expireUndo(token: offer.token) }
            undo.show(notice)
        }
        taskList.onUndoWithdrawn = { token in undo.dismiss(token) }
        // Ticking an item of the shopping list offers "Rückgängig" in the same capsule, above the input bar of the page.
        shopping.onUndoOffered = { [weak self] offer in
            var notice = UndoCenter.Notice(id: offer.token, title: offer.title, action: {
                Task {
                    await shopping.undoCheckOff(token: offer.token)
                    // An open search lists the shopping items from the model: it shows the reopened item again.
                    await self?.activeSearch?.refresh()
                }
            })
            notice.caption = "Abgehakt"
            notice.actionHint = "Markiert den Artikel wieder als offen"
            notice.onExpire = { shopping.expireUndo(token: offer.token) }
            undo.show(notice)
        }
        // The entries of "Erfassen" (water, meals, workouts, weights, deletions) use the same capsule.
        let capture = self.capture
        capture.onUndoOffered = { notice in undo.show(notice.centerNotice(for: capture)) }
        capture.onUndoWithdrawn = { id in undo.dismiss(id) }
        taskList.onHandedOverNotice = { handedOver in
            var notice = UndoCenter.Notice(id: UUID(), title: handedOver.title, action: { taskList.dismissHandedOver() })
            notice.caption = handedOver.caption
            notice.symbol = handedOver.symbol
            notice.actionTitle = handedOver.id.source == .jira ? "In Jira öffnen" : "Auf GitHub öffnen"
            notice.actionSymbol = "arrow.up.right"
            notice.actionHint = "Öffnet das Issue im Browser"
            notice.announcement = handedOver.announcement
            notice.link = handedOver.url
            notice.duration = 8
            notice.onExpire = { if taskList.lastHandedOver == handedOver { taskList.dismissHandedOver() } }
            undo.show(notice)
        }
        // Closing the lock rebuilds the rows of an open search, so no passage of a hidden note stays in the model (NL4a).
        noteLock.onLock = { [weak self] in
            self?.notes.attachments?.cleanupExports()
            self?.activeSearch?.protectionChanged()
        }
        // A locked note is open to the assistant while the lock session is open (NoteStore.lockHoldsBack). When the session ends,
        // the assistant's note session ends with it, so no text of an unlocked note stays in the chat.
        assistant.dayData = ChatDayData(
            intake: intake, plan: { day in
                day == budgets.today ? budgets.plan(on: day) : budgets.storedPlan(on: day)
            }, storedPlan: { budgets.storedPlan(on: $0) }, habits: habits,
            routines: routineStore, focus: focusStore, foods: foods
        )
        assistant.calendarReadable = { gateway.calendarAccessState == .fullAccess }
        assistant.authorizeNoteRead = { [weak assistant, noteLock] in
            guard let assistant else { return false }
            guard assistant.tools.noteAccess?.visibleNotes().contains(where: { $0.isLocked }) == true else { return true }
            guard await noteLock.authenticateForChat() else { return false }
            if assistant.protectedHistoryStart == nil {
                assistant.protectedHistoryStart = assistant.conversation?.history.lastIndex { if case .user = $0 { true } else { false } } ?? 0
            }
            return true
        }
        noteLock.attach(to: noteStore, endingNoteSessionOf: assistant)
        noteStore.onLockMarksChanged = { [weak self] in self?.activeSearch?.protectionChanged() }
    }

    /// The model of the sheet "Mail zu Aufgabe" for a shared item: the mail if the extension parsed one, else its text.
    func makeMailTaskModel(for item: ShareInboxItem) -> MailTaskModel {
        let settings = self.settings
        let consent: @MainActor () -> Bool = { settings.mailSummaryConsent }
        let grant: @MainActor () -> Void = { settings.mailSummaryConsent = true }
        if let mail = item.mail {
            return MailTaskModel(mail: mail, summarizer: mailSummarizer, hasConsent: consent, grantConsent: grant)
        }
        return makeMailTaskModel(text: item.text ?? item.title)
    }

    /// The model for a mail copied as text (selected in Mail, or pasted from the clipboard).
    func makeMailTaskModel(text: String) -> MailTaskModel {
        let settings = self.settings
        return MailTaskModel(text: text, summarizer: mailSummarizer, hasConsent: { settings.mailSummaryConsent },
                             grantConsent: { settings.mailSummaryConsent = true })
    }

    /// A model for the suggestions of one thoughts note; the sheet drops it when it closes (design §9.3).
    func makeNoteSuggestionModel() -> NoteSuggestionModel {
        let settings = self.settings
        let planning = self.planning, taskList = self.taskList, gateway = self.gateway, ai = self.ai
        return NoteSuggestionModel(
            responder: ai.client, model: { try await ai.selectedModel() }, tools: assistant.tools,
            describer: ActionCardDescriber(planning: planning, gitHubDirectory: assistant.gitHubDirectory,
                                           shoppingItemName: assistant.shoppingItemName),
            notes: notes, hasConsent: { settings.noteSuggestionConsent },
            context: {
                NoteSuggestionContext.make(taskList: taskList, planning: planning,
                                           events: { gateway.events(in: $0, calendarIDs: planning.readableCalendarIDs()) },
                                           planCalendarID: settings.planCalendarID, now: .now)
            },
            gitHubDirectory: { [assistant] in assistant.gitHubDirectory() },
            editorContext: { [assistant] in assistant.proposalEditorContext() })
    }

    /// The background refresh: GitHub is registered without the catalog, every source loads once, then the
    /// notifications are rescheduled. Nothing here reaches an AI feature (§8.4).
    func makeBackgroundRefresh() -> BackgroundRefresh {
        BackgroundRefresh(
            prepare: { [weak self] in
                // Rejoin a weekly alarm after a skipped or changed day even if no tab was opened.
                if !UITestMode.isActive { await WakeStore.shared.restoreSeries() }
                return await self?.registerGitHubIfSignedIn(reloadOnlySource: false) ?? false
            },
            reload: { [weak self] in await self?.taskList.reload() },
            reschedule: { [weak self] in
                await self?.notifications.reschedule()
                // The dated evening reminders run out after three days: fill them up as well.
                await self?.routineNotifications.reschedule()
            },
            writeSnapshot: { [weak self] in self?.writeSnapshot() },
            nextRefill: { [weak self] in self?.notifications.nextRefill })
    }

    /// Loads every source once, registering GitHub first when signed in; for work that runs without the app's first
    /// screen, like a Focus filter. Does not read the GitHub catalog.
    func loadTasksInBackground() async {
        if await !registerGitHubIfSignedIn(reloadOnlySource: false) { await taskList.reload() }
    }

    /// Adds GitHub to the task list when credentials exist.
    func activateGitHubIfSignedIn() async {
        guard await registerGitHubIfSignedIn(reloadOnlySource: true) else { return }
        // Warm the catalog for issue creation, reusing a recent load from the task source.
        _ = await gitHub.catalog(maxAge: Self.catalogMaxAge)
    }

    /// Registers GitHub once, also when start, foreground and background refresh ask at the same time.
    /// The foreground has already loaded the other providers. A cold background launch still needs them.
    /// Returns `true` only to the caller whose registration performed the requested load.
    private func registerGitHubIfSignedIn(reloadOnlySource: Bool) async -> Bool {
        if let running = gitHubRegistration {
            await running.value
            return false
        }
        guard taskList.provider(for: .github) == nil else { return false }
        let registration = Task { @MainActor [weak self] in
            guard let self, await gitHubTokens.isSignedIn, taskList.provider(for: .github) == nil else { return }
            await taskList.register(gitHub, reloadOnlySource: reloadOnlySource)
        }
        gitHubRegistration = registration
        await registration.value
        gitHubRegistration = nil
        return taskList.provider(for: .github) != nil
    }

    /// Removes GitHub from the task list after signing out and forgets cached issues.
    func deactivateGitHub() async {
        activeSearch?.gitHubSignedOut()
        gitHub.forgetAccount()
        gitHubCache.clear()
        gitHubCatalogStore.clear()
        projectProgress.clearGitHub()
        settings.selectedProjectIDs = nil
        await taskList.unregister(.github)
        // After a voluntary sign-out GitHub has no state, so the scheduler would keep its notifications.
        await notifications.removeNotifications(of: .github)
    }

    func activateJiraIfUnlocked() async {
        guard !UITestMode.isActive, jira.retryUnlock, let provider = jira.restore() else { return }
        await taskList.register(provider, reloadOnlySource: true)
    }

    func deactivateJira() async {
        guard jira.disconnect() else { return }
        assistant.tools.clearJiraResults()
        projectProgress.clearJira()
        await taskList.unregister(.jira)
        await notifications.removeNotifications(of: .jira)
        activeSearch?.evaluate()
        writeSnapshot()
    }

    var isGitHubActive: Bool { taskList.provider(for: .github) != nil }

    func makeGitHubLoginModel() -> GitHubLoginModel {
        GitHubLoginModel(
            login: gitHubLoginClient,
            tokens: gitHubTokens,
            onSignedIn: { [weak self] in
                await self?.activateGitHubIfSignedIn()
                return self?.gitHub.login
            },
            onSignedOut: { [weak self] in await self?.deactivateGitHub() }
        )
    }

    func makeSetupModel() -> SetupModel {
        let notifications = self.notifications
        return SetupModel(store: reminderStore, settings: settings, calendarStore: gateway, isChatGPTSignedIn: ai.isSignedIn,
                          notificationsAllowed: notifications.authorization == .authorized,
                          requestNotifications: { await notifications.requestAuthorization() })
    }

    /// Current authorization of a source that needs system permission; `nil` for sources without one.
    func accessState(for source: TaskSource) -> AccessState? {
        source == .reminders ? reminderStore.accessState : nil
    }

    /// Asks the system for access (only possible while it is undetermined) and reloads the list.
    func requestAccess(for source: TaskSource) async {
        guard source == .reminders else { return }
        _ = try? await reminderStore.requestAccess()
        await taskList.reload()
    }

    // MARK: Shopping list (phase 5)

    /// The reminder lists that feed tasks and the weekly review: the selection without the shopping list.
    /// `nil` means all lists; an empty set means none.
    func taskReminderListIDs() -> Set<String>? {
        ShoppingListFilter.taskListIDs(selected: settings.selectedReminderListIDs.map(Set.init),
                                       all: reminderStore.lists().map(\.id), shopping: settings.shoppingListID)
    }

    /// Shows the shopping page in the "Aufgaben" tab, or its settings page while no list is chosen.
    /// Replaces whatever was pushed there; used by the deep link and the shortcut.
    func openShopping() {
        pluginPath = [settings.shoppingListID == nil ? .shoppingSettings : .shopping]
        requestedTab = 4
    }

    /// Shows the page "Freunde" in the tab "Aufgaben". Replaces whatever was pushed there.
    func openFriends() {
        pluginPath = [.friends]
        requestedTab = 4
    }

    /// Shows the page of one friend in the tab "Aufgaben", with the list "Freunde" below it. Replaces whatever was pushed there.
    func openFriend(_ id: UUID) {
        pluginPath = [.friends, .friend(id)]
        requestedTab = 4
    }

    /// Counts the requests to show the section "Warte auf" of the task list; the list scrolls to it when the number changes.
    private(set) var waitingRevealRequests = 0

    /// Shows the task list with the section "Warte auf" opened (the day page's line "n wartende Aufgaben ruhen"). Replaces whatever was
    /// pushed on the tab "Aufgaben".
    func showWaiting() {
        settings.waitingSectionExpanded = true
        tasksPath = []
        requestedTab = 1
        waitingRevealRequests += 1
    }

    /// "Heute nicht" on the Bible Study reminder: the calendar day is remembered and the reminder of today goes at once. The
    /// planner leaves the day out from now on, so the next run does not bring it back.
    func skipBibleStudyToday() async {
        let today = PlanDay(date: routineClock(), calendar: planning.calendar)
        settings.bibleStudySkippedDayKey = today.dayKey
        try? modelContainer.mainContext.save()
        await routineNotifications.removeBibleStudyReminder(on: today)
        await routineNotifications.reschedule()
    }

    /// Leads into the note of a running Bible Study session from any tab: the tab "Aufgaben" with the path folder › note. The note
    /// stays as it is when it is open already.
    func openBibleSessionNote(_ session: BibleStudySessionRecord) {
        requestedTab = 4
        if pluginPath.last == .note(session.noteID) { return }
        let folderID = notes.note(id: session.noteID)?.folderID ?? notes.ensureBibleStudyFolder().id
        pluginPath = [.notes, .notesFolder(.folder(folderID)), .note(session.noteID)]
    }

    /// Shows the list of the Bible Study folder in the "Aufgaben" tab; it opens the start sheet once
    /// (`AppRouter.bibleStudyStartRequested`).
    func openBibleStudyStart() {
        // A note that is open stays open: the request is dropped, so the start sheet does not appear when the user leaves the note
        // later. Replacing the path under a note the user is writing in is what threw the user out of a running session (#305).
        if case .note? = pluginPath.last {
            _ = router.takeBibleStudyStartRequest()
            NotesNavigationLog.startRequestKeptNote()
            requestedTab = 4
            return
        }
        let folder = notes.ensureBibleStudyFolder()
        pluginPath = [.notes, .notesFolder(.folder(folder.id))]
        requestedTab = 4
    }

    /// Shows the notes of "Brain Dump" in the "Aufgaben" tab; the list starts a recording (`AppRouter.dictationRequested`).
    /// The note is created by the list's own send action, so nothing is written here.
    func openDictatedNote() {
        if notes.folder(role: .brainDump) == nil { notes.ensureDefaultFolders() }
        guard let folder = notes.folder(role: .brainDump) else {
            // No folder to record into: show the notes overview and drop the request, so no later list starts recording.
            _ = router.takeDictationRequest()
            pluginPath = [.notes]
            requestedTab = 4
            return
        }
        pluginPath = [.notes, .notesFolder(.folder(folder.id))]
        requestedTab = 4
    }

    /// Creates an empty note in "Brain Dump" and opens it for writing from anywhere in the app (the plus button of the
    /// folder overview). The editor removes the note again when it closes without text, so a tap that is not followed
    /// by writing leaves nothing behind. Replaces whatever was pushed in the tab "Aufgaben".
    func openNewBrainDumpNote() {
        if notes.folder(role: .brainDump) == nil { notes.ensureDefaultFolders() }
        guard let folder = notes.folder(role: .brainDump) else {
            pluginPath = [.notes]
            requestedTab = 4
            return
        }
        let note = notes.createBlank(folderID: folder.id)
        pluginPath = [.notes, .notesFolder(.folder(folder.id)), .note(note.id)]
        requestedTab = 4
    }

    /// Opens a notes list in the tab "Aufgaben", on top of the folder overview. Replaces whatever was pushed there.
    /// A locked folder asks for Face ID in its list like at every other opening.
    func showNotes(_ scope: NotesScope) {
        pluginPath = [.notes, .notesFolder(scope)]
        requestedTab = 4
    }

    /// Opens the page of one project (#332) in the tab "Aufgaben", on top of the overview. Replaces whatever was pushed there.
    func showProjectProgress(_ reference: ProjectProgressReference) {
        tasksPath = [.projectProgressOverview, .projectProgress(reference)]
        requestedTab = 1
    }

    /// The list "Im Ordner zeigen" opens for a note: its folder; "Notizen" for a note without a folder or whose folder is
    /// gone (where `NoteStore` lists it, but only own notes, not thought notes); "Zuletzt gelöscht" for a note in the trash.
    /// "Alle Notizen" is the fallback for a note that does not exist or would not appear in "Notizen".
    func notesScope(ofNote noteID: UUID) -> NotesScope {
        guard let note = notes.note(id: noteID) else { return .all }
        if note.deletedAt != nil { return .trash }
        if let folderID = note.folderID, notes.folder(id: folderID) != nil { return .folder(folderID) }
        return note.kind == .free ? .standard : .all
    }

    /// The only place that changes the shopping list. Everything that shows reminders as tasks follows at once:
    /// the task list, the plan, the notifications and the widget snapshot.
    func setShoppingList(_ id: String?) async {
        settings.shoppingListID = id
        await taskList.reload(only: [.reminders])
        await planning.reload()
        await shopping.reload()
        notifications.scheduleSoon()
        scheduleSnapshot()
    }

    // MARK: Search

    /// Opens the search sheet with a fresh model; the previous one is closed.
    func openSearch() {
        activeSearch?.close()
        activeSearch = makeSearchModel()
        isSearchPresented = true
    }

    /// Closes the sheet and stops the model; what it loaded is dropped.
    func closeSearch() {
        isSearchPresented = false
        activeSearch?.close()
    }

    /// Folder names by id, the label of a note in a folder.
    static func folderNames(_ notes: NoteStore) -> [UUID: String] {
        Dictionary(notes.folders().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// The friends of the app search: the name and the name of the circle, in alphabetical order. Only the search sheet reads them;
    /// the assistant builds its own sources (`AppTools+Search`) and gets no friends.
    static func searchFriendsSource(store: FriendsStore) -> @MainActor () -> [FriendSearchItem] {
        let cache = RevisionCache<Int, [FriendSearchItem]>(context: store.context)
        return {
            cache.value(for: store.revision) {
                store.friends()
                    .sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }
                    .map { FriendSearchItem(id: $0.id, name: $0.displayName, detail: FriendText.circleName($0.circle)) }
            }
        }
    }

    /// Open items of a list that is set up; completed ones stay out (spec F7). Shared by the search sheet and the assistant.
    static func searchShoppingSource(shopping: ShoppingModel) -> @MainActor () -> [ShoppingSearchItem] {
        {
            guard shopping.state == .ready else { return [] }
            return shopping.openItems.map { ShoppingSearchItem(id: $0.id, name: $0.name, quantity: $0.quantity) }
        }
    }

    /// The online issue search of the search sheet and the assistant; reads the GitHub provider when it runs, so a
    /// sign-in after the start counts. Throws `IssueSearchError.signedOut` without one.
    static func searchOnlineSource(taskList: TaskListModel) -> @MainActor (String) async throws -> [OnlineIssue] {
        { [weak taskList] text in
            guard let taskList, let gitHub = taskList.provider(for: .github) as? GitHubTaskProvider else {
                throw IssueSearchError.signedOut
            }
            // Issues that are among the tasks already stay out; the search adds closed and unassigned ones.
            let loaded = Set(taskList.items.filter { $0.id.source == .github }.map(\.id.rawValue))
            return try await gitHub.searchOnline(text, excluding: loaded)
        }
    }

    /// A note as the search sees it. The search reads the plain text only: no Markdown, no HTML, no attachment references.
    /// `gratitude` is the gratitude of the day of a morning note; the app search appends it to the text, the assistant never gets it.
    /// A hidden note (`isConcealed`: protected and not unlocked) carries its title line only, and no gratitude and no scan text, so the
    /// search finds it by its title and nothing of the note stays in the search model (NL4a).
    /// `scanText` is the text recognised in the scans of the note; the app search passes it, the assistant never does.
    static func searchItem(for note: NoteRecord, folderNames: [UUID: String], gratitude: [String] = [], scanText: String = "",
                           isConcealed: Bool = false) -> NoteSearchItem {
        let folderName = note.kind == .free ? note.folderID.flatMap { folderNames[$0] } : nil
        let text = isConcealed ? NoteText.title(note.text)
            : ([MarkdownText.plainText(note.text)] + gratitude).joined(separator: "\n")
        return NoteSearchItem(id: note.id, text: text, kindLabel: folderName ?? kindLabel(of: note.kind),
                              updatedAt: note.updatedAt, dayKey: note.kind == .free || note.kind == .bibleStudy ? nil : note.dayKey,
                              isConcealed: isConcealed, scanText: isConcealed ? "" : scanText)
    }

    /// The notes the assistant's `search` may read: only what `NoteToolAccess` shows, never the gratitude of a day.
    static func assistantSearchNotes(store: NoteStore) -> [NoteSearchItem] {
        let access = NoteToolAccess(store: store)
        let folderNames = folderNames(store)
        return access.visibleNotes().map { searchItem(for: $0, folderNames: folderNames) }
    }

    /// What the app search reads (not the assistant): the live notes, the gratitude of a day with a morning note appended to that
    /// note's text, and every day that only has gratitude as an item of its own. `scanTexts` gives the text recognised in the
    /// scans of a note (by note ID); the search finds a scan by it.
    static func appSearchNotes(live: [NoteRecord], folderNames: [UUID: String], gratitudeDays: [PlanDay: [String]],
                               calendar: Calendar, scanTexts: [UUID: String] = [:],
                               isConcealed: (NoteRecord) -> Bool = { _ in false }) -> [NoteSearchItem] {
        var morningDays = Set<PlanDay>()
        var items = live.map { note -> NoteSearchItem in
            var gratitude: [String] = []
            let concealed = isConcealed(note)
            if note.kind == .morning, let day = note.dayKey.flatMap(NoteDayKey.day) {
                morningDays.insert(day)
                gratitude = concealed ? [] : gratitudeDays[day] ?? []
            }
            return searchItem(for: note, folderNames: folderNames, gratitude: gratitude, scanText: scanTexts[note.id] ?? "",
                              isConcealed: concealed)
        }
        items += gratitudeSearchItems(gratitudeDays: gratitudeDays, morningNoteDays: morningDays, calendar: calendar)
        return items
    }

    /// The text recognised in the scans of each note that has any, by note ID.
    static func scanTexts(of notes: [NoteRecord], attachments: NoteAttachmentStore?,
                          isConcealed: (NoteRecord) -> Bool = { _ in false }) -> [UUID: String] {
        guard let attachments else { return [:] }
        let index = attachments.index()
        return notes.reduce(into: [:]) { result, note in
            guard !isConcealed(note) else { return }
            let text = NoteAttachmentStore.scanText(text: note.text, index: index)
            if !text.isEmpty { result[note.id] = text }
        }
    }

    /// The days that only have gratitude, one search item each: "Dankbar für: A · B", labelled "Tagesstart", with an id derived
    /// from the day so it stays the same between two searches. Days with a morning note are left out (their gratitude is part of
    /// the note's item). Only the app search uses these items.
    static func gratitudeSearchItems(gratitudeDays: [PlanDay: [String]], morningNoteDays: Set<PlanDay>,
                                     calendar: Calendar) -> [NoteSearchItem] {
        gratitudeDays.filter { !morningNoteDays.contains($0.key) && !$0.value.isEmpty }
            .sorted { $0.key > $1.key }
            .map { day, entries in
                NoteSearchItem(id: gratitudeItemID(for: day), text: NotesListView.gratitudeLine(entries),
                               kindLabel: kindLabel(of: .morning), updatedAt: day.startDate(in: calendar), dayKey: day.dayKey,
                               routineDay: day)
            }
    }

    /// A fixed prefix plus year, month and day: the same day always gives the same id.
    static func gratitudeItemID(for day: PlanDay) -> UUID {
        let year = UInt16(clamping: day.year)
        return UUID(uuid: (0x54, 0x57, 0x47, 0x52, 0x41, 0x54, 0x49, 0x54, UInt8(year >> 8), UInt8(year & 0xFF),
                           UInt8(clamping: day.month), UInt8(clamping: day.day), 0, 0, 0, 0))
    }

    /// "Tagesstart" of the day in "Aufgaben": the page of a day that only has gratitude, on top of the folder.
    func showMorningDay(_ day: PlanDay) {
        guard let folder = notes.folder(role: .morningRoutine) else { return }
        pluginPath = [.notes, .notesFolder(.folder(folder.id)), .morningDay(day)]
        requestedTab = 4
    }

    /// Name of a note's kind in a search row.
    static func kindLabel(of kind: NoteKind) -> String {
        switch kind {
        case .free: String(localized: "Notiz")
        case .morning: String(localized: "Tagesstart")
        case .evening: String(localized: "Tagesabschluss")
        case .dream: String(localized: "Dream Log")
        case .journal: String(localized: "Tagebuch")
        case .bibleStudy: String(localized: "Bible Study")
        }
    }

    /// Events for the search sheet and the assistant: the calendars "Planen" reads, fetched off the main thread,
    /// time blocks dropped, duplicates merged like in "Planen". `nil` without calendar access.
    private static func searchEventSource(searcher: any EventSearching, store: any ReminderStore, planning: PlanningModel,
                                          settings: AppSettings) -> @MainActor (DateInterval) async -> [CalendarEvent]? {
        { interval in
            guard store.calendarAccessState == .fullAccess else { return nil }
            let selected = planning.readableCalendarIDs()
            let raw = await searcher.events(in: interval, calendarIDs: selected)
            guard store.calendarAccessState == .fullAccess else { return nil }
            let current = planning.readableCalendarIDs()
            let visible = current == selected ? raw : raw.filter { current?.contains($0.calendarID) ?? true }
            return SearchEvents.prepare(visible, planCalendarID: settings.planCalendarID, merge: settings.mergeDuplicateEvents)
        }
    }

    private static func searchCalendarNames(planning: PlanningModel) -> @MainActor () -> [String: String] {
        { Dictionary(planning.eventCalendars.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }) }
    }

    /// Completed reminders of the last 12 months plus all completed local tasks.
    private static func searchCompletedSource(reminders: RemindersTaskProvider, taskList: TaskListModel) -> @MainActor () async -> [CompletedTask] {
        {
            let now = Date.now
            let start = Calendar.tagwerk.date(byAdding: .month, value: -12, to: now) ?? now
            // The end lies slightly ahead, so a reminder completed this very moment is not cut off.
            let interval = DateInterval(start: start, end: now.addingTimeInterval(60))
            let local = (taskList.provider(for: .local) as? LocalTaskProvider)?.completedTasks() ?? []
            return await reminders.completedTasks(in: interval) + local
        }
    }

    /// Wires a search model to the app's sources. Tasks are read from the loaded list, events through the
    /// search reader in the calendars "Planen" reads, completed reminders of the last 12 months and all
    /// completed local tasks on demand.
    private struct NoteSearchCacheKey: Equatable {
        var notesRevision: Int
        var attachmentsRevision: Int
        var routinesRevision: Int
        var isUnlocked: Bool
        var isEnabled: Bool
        var locksPrivateFolders: Bool
        var canAuthenticate: Bool
        var calendarID: Calendar.Identifier
        var timeZoneID: String
    }

    func makeSearchModel() -> SearchModel {
        let planning = self.planning
        let taskList = self.taskList
        let settings = self.settings
        let reminderStore = self.reminderStore
        let searcher = self.eventSearcher
        let reminders = self.remindersProvider
        let searchOnline = isGitHubActive ? Self.searchOnlineSource(taskList: taskList) : nil
        var githubTargets = isGitHubActive ? GitHubTargetSearch.source(provider: gitHub) : nil
        // UI tests have no GitHub account: with `-TagwerkUITestGitHubCatalog` the search finds invented repositories and projects.
        if let catalog = UITestMode.githubCatalog { githubTargets = { GitHubTargetSearch.items(from: catalog) } }
        let notes = self.notes
        let noteLock = self.noteLock
        let routines = self.routines
        let shopping = self.shopping
        var cachedNoteKey: NoteSearchCacheKey?
        var cachedNoteItems: [NoteSearchItem] = []
        let friends = friendsStore
        let noteKey: @MainActor () -> NoteSearchCacheKey = {
            let protection = noteLock.protection
            return NoteSearchCacheKey(
                notesRevision: notes.revision,
                attachmentsRevision: notes.attachments?.revision ?? 0,
                routinesRevision: routines.revision,
                isUnlocked: noteLock.isUnlocked,
                isEnabled: protection.isEnabled,
                locksPrivateFolders: protection.locksPrivateFolders,
                canAuthenticate: protection.canAuthenticate,
                calendarID: planning.calendar.identifier,
                timeZoneID: planning.calendar.timeZone.identifier
            )
        }
        var sources = SearchSources(
            openTasks: { taskList.items },
            events: Self.searchEventSource(searcher: searcher, store: reminderStore, planning: planning, settings: settings),
            calendarNames: Self.searchCalendarNames(planning: planning),
            completedTasks: Self.searchCompletedSource(reminders: reminders, taskList: taskList),
            deadlineEventIDs: { planning.deadlineEventIDs(among: $0) },
            plannedTaskIDs: { planning.planStore.assignedTaskIDs() },
            notes: {
                let key = noteKey()
                if let cachedNoteKey, cachedNoteKey == key {
                    return cachedNoteItems
                }
                // A note in a folder shows the folder name as its label; the trash is not searched. The gratitude of the
                // morning routine is searched here and nowhere else (never by the assistant).
                let folderNames = Self.folderNames(notes)
                // Hidden notes are found by their title only, until the lock is open (NL4a).
                let privateFolderIDs = notes.privateFolderIDs()
                let isConcealed: (NoteRecord) -> Bool = { noteLock.isConcealed($0, privateFolderIDs: privateFolderIDs) }
                let live = notes.notes()
                let items = Self.appSearchNotes(
                    live: live,
                    folderNames: folderNames,
                    gratitudeDays: routines.gratitudeDays(),
                    calendar: planning.calendar,
                    scanTexts: Self.scanTexts(of: live, attachments: notes.attachments, isConcealed: isConcealed),
                    isConcealed: isConcealed
                )
                cachedNoteKey = key
                cachedNoteItems = items
                return items
            },
            shopping: Self.searchShoppingSource(shopping: shopping),
            friends: Self.searchFriendsSource(store: friendsStore),
            settings: { SettingsSearchIndex.searchItems(for: $0) },
            githubTargets: githubTargets,
            jira: { [weak taskList] in taskList?.provider(for: .jira) as? JiraTaskProvider },
            searchOnline: searchOnline)
        sources.forgetNotes = {
            cachedNoteKey = nil
            cachedNoteItems = []
        }
        sources.calendarAccess = { reminderStore.calendarAccessState == .fullAccess }
        sources.remindersAccess = { reminderStore.accessState == .fullAccess }
        sources.selectedCalendars = { planning.readableCalendarIDs() }
        sources.snapshotValidator = {
            let key = noteKey()
            let items = taskList.items
            let friendRevision = friends.revision
            let shoppingState = shopping.state
            let shoppingItems = shopping.openItems
            let calendarAccess = reminderStore.calendarAccessState
            let reminderAccess = reminderStore.accessState
            let calendars = planning.readableCalendarIDs()
            return {
                noteKey() == key && items == taskList.items && friends.revision == friendRevision
                    && shopping.state == shoppingState && shopping.openItems == shoppingItems
                    && reminderStore.calendarAccessState == calendarAccess && reminderStore.accessState == reminderAccess
                    && planning.readableCalendarIDs() == calendars
            }
        }
        if settings.shoppingListID != nil {
            // A failed write leaves the item on the list; the model reads the rows again either way.
            sources.checkOffShopping = { id in try? await shopping.checkOff(id: id) }
        }
        return SearchModel(sources: sources, calendar: planning.calendar)
    }

    func configureCloud(identifier: String, freshInstall: Bool) {
        guard let attachments = notes.attachments else { return }
        let context = modelContainer.mainContext
        let store = CloudLocalStore(context: context, settings: settings, attachments: attachments,
                                    canProtect: { [noteLock] in noteLock.canAuthenticate })
        let service = CloudSync(local: store, database: PrivateCloudDatabase(identifier: identifier), freshInstall: freshInstall,
                                flush: { [notes] in notes.flushPendingEdits() }, refresh: { [weak self] in
            guard let self else { return }
            self.notes.ensureDefaultFolders()
            await self.reloadAfterRestore()
        })
        service.observe(context)
        cloud = service
    }

    /// After a restore replaced the data: everything that keeps a copy in memory reads again.
    func reloadAfterRestore() async {
        // Invalidate derived data before any of the asynchronous reloads can yield to a view.
        friendsStore.noteExternalChange()
        financeStore.noteExternalChange()
        if jira.restoreSelection() { projectProgress.clearJira() }
        notes.save()
        activeSearch?.protectionChanged()
        habits.refreshLocal()
        await taskList.reload()
        await planning.reload()
        await shopping.reload()
        await capture.reload()
        // The restore wrote routine days, the evening checklist, focus marks and reminder lists straight into the store.
        routineStore.noteExternalChange()
        reminderOverrides.noteExternalChange()
        waitingStore.noteExternalChange()
        routines.refreshFocus()
        // Local notifications were planned from the replaced data.
        notifications.scheduleSoon()
        await routineNotifications.reschedule()
        writeSnapshot()
    }

    func restartSetup() {
        settings.setupCompleted = false
    }

    /// Keeps GitHub from staying offline: retries with growing pauses while it is offline or failing,
    /// and at once when the network comes back.
    func startReconnectWatch() {
        guard reconnectWatch == nil else { return }
        let reconnector = Reconnector(model: taskList, source: .github)
        reconnectWatch = Task { [weak self] in
            while !Task.isCancelled {
                if let self, ReconnectPolicy.needsRetry(self.taskList.sourceStates[.github]) {
                    await reconnector.runUntilOnline()
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        let jiraReconnector = Reconnector(model: taskList, source: .jira)
        jiraReconnectWatch = Task { [weak self] in
            while !Task.isCancelled {
                if let self, ReconnectPolicy.needsRetry(self.taskList.sourceStates[.jira]) {
                    await jiraReconnector.runUntilOnline()
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in await self?.retryGitHubIfNeeded() }
            Task { @MainActor in
                guard let self, ReconnectPolicy.needsRetry(self.taskList.sourceStates[.jira]) else { return }
                await self.taskList.reload(only: [.jira])
            }
        }
        monitor.start(queue: DispatchQueue(label: "de.tagwerk.network"))
        pathMonitor = monitor
    }

    /// The default reminders were changed in the settings: the notification plan and the handled calendar events follow.
    func reminderDefaultsDidChange() {
        notifications.scheduleSoon()
        eventAlarmDefaults.requestRun()
    }

    /// Immediate retry, e.g. when the network returns.
    func retryGitHubIfNeeded() async {
        guard ReconnectPolicy.needsRetry(taskList.sourceStates[.github]) else { return }
        await taskList.reload(only: [.github])
    }

    /// The app returns to the foreground: GitHub is read again when it is offline or failing, or when its last live load is older
    /// than `gitHubForegroundMaxAge`. Reminders and local tasks are not touched; a running GitHub load is not doubled.
    func refreshGitHubOnForeground() async {
        await taskList.reloadOnForeground(.github, maxAge: Self.gitHubForegroundMaxAge)
    }

    /// How old the last live GitHub load may be before coming back to the foreground reloads it.
    static let gitHubForegroundMaxAge: TimeInterval = ForegroundRefreshPolicy.defaultMaxAge

    /// Reloads the list whenever Reminders or Calendar report a change.
    func startObservingChanges() {
        guard changeObservation == nil else { return }
        let changes = gateway.changes
        changeObservation = Task { [weak self] in
            for await _ in changes {
                self?.isHandlingStoreChange = true
                // EventKit changes concern Reminders only; GitHub and local tasks stay as they are.
                await self?.taskList.reload(only: [.reminders])
                await self?.planning.reload(remindersChanged: true)
                // The open search fetches its events again.
                self?.activeSearch?.eventStoreChanged()
                // The shopping list follows here, because the stream has room for one consumer only.
                await self?.shopping.reload()
                // Deadline calendar events may have changed; this is the only consumer of `changes`.
                self?.notifications.scheduleSoon()
                // New events get the default alarms; the writes of this very pass echo back and find nothing left to do.
                self?.eventAlarmDefaults.requestRun()
                // Today's events may have changed while "Planen" shows another period.
                self?.scheduleSnapshot()
                self?.storeChangesHandled += 1
                self?.isHandlingStoreChange = false
            }
        }
    }

    /// Reschedules notifications whenever tasks, source states or notification settings change.
    /// The first value arrives at once and schedules after the start.
    /// Re-plans the routine reminders when the bedtime, the checklist or one of the switches changes.
    func startRoutineReminderUpdates() {
        guard routineUpdates == nil else { return }
        // An untouched three-point list of an earlier version is replaced before the first reminders are planned.
        routineStore.replaceLegacySuggestion()
        // Once per installation: "Helle Lichter ausmachen" of an untouched five-point list reminds 60 minutes before bedtime.
        if !settings.lightsOffsetUpgradeDone {
            settings.lightsOffsetUpgradeDone = true
            routineStore.upgradeLightsOffset()
        }
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            hasher.combine(settings.bedtimeMinutes)
            hasher.combine(settings.eveningRemindersEnabled)
            hasher.combine(settings.morningReminderEnabled)
            hasher.combine(settings.morningReminderMinutes)
            hasher.combine(settings.weekPlanningReminderEnabled)
            hasher.combine(settings.weekPlanningReminderWeekday)
            hasher.combine(settings.weekPlanningReminderMinutes)
            hasher.combine(settings.bibleStudyReminderEnabled)
            hasher.combine(settings.bibleStudyReminderTimesData)
            hasher.combine(settings.bibleStudyReminderShowsPassage)
            hasher.combine(settings.bibleStudySkippedDayKey)
            hasher.combine(routineStore.checklist())
            return hasher.finalize()
        }
        routineUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                await self?.routineNotifications.reschedule()
            }
        }
    }

    /// The habit sources of the routines (a closed wrap-up, a written journal entry, a completed Bible Study session) live in
    /// other stores. Every write there bumps a `revision` (the notes bump `habitRevision`, so the autosave of a free note does not run this); the habits read their facts again, so the rows and the counter follow
    /// without opening the tab or relaunching.
    func startHabitSourceUpdates() {
        guard habitSourceUpdates == nil else { return }
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            hasher.combine(notes.habitRevision)
            hasher.combine(routineStore.revision)
            return hasher.finalize()
        }
        habitSourceUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                self?.habits.refreshLocal()
            }
        }
    }

    /// Keeps today's focus marks in line with the tasks after every load (design: a task that left the list is done once
    /// its source has answered).
    func startFocusUpdates() {
        guard focusUpdates == nil else { return }
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            hasher.combine(taskList.items.map { "\($0.id.key)|\($0.title)" })
            hasher.combine(taskList.sourceStates.mapValues { String(describing: $0) })
            hasher.combine(taskList.loadingSources)
            return hasher.finalize()
        }
        focusUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                self?.routines.refreshFocus()
            }
        }
    }

    func startNotificationUpdates() {
        guard notificationUpdates == nil else { return }
        // "Only this one" lists of repeating tasks are useless once the series moved on.
        reminderOverrides.removeStaleOnlyDue(today: PlanDay(date: .now, calendar: planning.calendar))
        // Marking or unmarking a deadline event changes the notifications and the widget's deadline rows.
        planning.onDeadlinesChanged = { [weak self] in
            self?.notifications.scheduleSoon()
            self?.scheduleSnapshot()
        }
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            hasher.combine(taskList.items)
            // Planning, moving back to the drawer or leaving a task on a past day changes the widget "Ungeplant"
            // without touching the events above.
            hasher.combine(planning.unplanned.map(\.id))
            hasher.combine(taskList.sourceStates.mapValues { String(describing: $0) })
            hasher.combine(settings.leadTimeMinutes)
            hasher.combine(settings.reminderDefaultsData)
            hasher.combine(reminderOverrides.revision)
            hasher.combine(settings.deadlineCalendarNotifications)
            hasher.combine(settings.notifiedTaskSources)
            hasher.combine(settings.deadlineCalendarIDs)
            // Follow-up days of the waiting marks and their switch (plan waiting-for S3).
            hasher.combine(taskList.waitingMarks)
            hasher.combine(taskList.detachedWaitingMarks)
            hasher.combine(settings.waitingFollowUpNotifications)
            // Quiet hours; the bedtime counts while the window starts at it.
            hasher.combine(settings.quietHoursEnabled)
            hasher.combine(settings.quietHoursStartsAtBedtime)
            hasher.combine(settings.quietStartMinutes)
            hasher.combine(settings.quietEndMinutes)
            hasher.combine(settings.bedtimeMinutes)
            hasher.combine(settings.focusQuietSince)
            return hasher.finalize()
        }
        notificationUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                self?.notifications.scheduleSoon()
                // The bell of an event follows its Tagwerk notification list; the lists changed or the deadline setting did.
                self?.planning.refreshEventReminderLists()
            }
        }
    }

    /// The trends page "Verlauf und Ziele" (intake charts and weight).
    func makeTrendModel() -> TrendModel {
        TrendModel(store: intake, capture: capture, goals: goals)
    }

    /// The weekly review (phase 4); completed reminders only from the selected lists and with full access.
    func makeWeekReviewModel() -> WeekReviewModel {
        let reminderStore = self.reminderStore
        let settings = self.settings
        let local = LocalTaskProvider(context: modelContainer.mainContext)
        var closedIssueDates: (@MainActor (DateInterval) async throws -> [Date])?
        if let gitHub = taskList.provider(for: .github) as? GitHubTaskProvider {
            closedIssueDates = { interval in try await gitHub.closedIssueDates(in: interval) }
        }
        var jiraClosedDates: (@MainActor (DateInterval) async throws -> [Date])?
        if let source = taskList.provider(for: .jira) as? JiraTaskProvider {
            jiraClosedDates = { interval in try await source.closedIssueDates(in: interval) }
        }
        return WeekReviewModel(store: intake, health: health, settings: settings, budgets: budgets, calendar: capture.calendar,
                               now: { UITestMode.now() }, weights: capture.weights,
                               completedReminders: { [weak self] interval in
                                   await reminderStore.completionDates(in: interval, listIDs: self?.taskReminderListIDs())
                               },
                               completedLocalTasks: { interval in local.completionDates(in: interval) },
                               habits: habits, routineStore: routineStore,
                               openPlanWeek: { [weak self] week in
                                   guard let self else { return }
                                   planning.scope = .week
                                   planning.anchor = week
                                   requestedTab = 0
                               },
                               // Closed GitHub issues of the week; `nil` while GitHub is not connected.
                               closedIssueDates: closedIssueDates, jiraClosedDates: jiraClosedDates)
    }

    /// The guided weekly planning (#164): the weekly review moved to the reviewed week, plus the deadlines of the planned one.
    func makeWeekPlanningModel() -> WeekPlanningModel {
        let taskList = self.taskList, planning = self.planning
        return WeekPlanningModel(
            weekReview: makeWeekReviewModel(), calendar: capture.calendar, now: { UITestMode.now() },
            tasks: { taskList.items.filter { !$0.isCompleted } },
            deadlineEvents: { range in
                await planning.planInputs(in: range).flatMap { day in
                    day.events.filter(\.deadline).map { WeekPlanningModel.DeadlineEvent(title: $0.title, day: day.day) }
                }
            })
    }

    // MARK: Widget snapshot (phase 4 design §4.1)

    /// The snapshot for today and the next two days; reads EventKit and SwiftData, never the network.
    func makeSnapshot(now: Date = .now) -> WidgetSnapshot {
        let today = PlanDay(date: now, calendar: planning.calendar)
        return WidgetSnapshot.make(createdAt: now, days: planning.snapshotInput(from: today, days: 3),
                                   todayIntake: snapshotIntake(on: today),
                                   todayHabits: snapshotHabits(existing: snapshotWriter.current(), now: now),
                                   unplanned: planning.snapshotUnplanned(today: today),
                                   showsNutrition: settings.widgetShowsNutrition, calendar: planning.calendar)
    }

    /// Today's habit counter. While Health values are not current (a cold start, a background run, a failed read) a
    /// counter calculated without them could be lower than the real one; then the last written counter of the same day
    /// is kept when it is higher (design §10: "last known values").
    private func snapshotHabits(existing: WidgetSnapshot?, now: Date) -> SnapshotHabits? {
        habits.refreshLocal(notify: false)
        let calendar = planning.calendar
        guard habits.today == PlanDay(date: now, calendar: calendar), let counter = habits.todayCounter else { return nil }
        if !habits.hasCurrentHealthFacts, let old = existing?.habits(at: now, calendar: calendar), old.total == counter.total {
            return SnapshotHabits(done: max(old.done, counter.done), total: counter.total)
        }
        return counter
    }

    /// The day's figures straight from the stores: correct after midnight and on a background launch without a reload. The budget
    /// comes from the same place as the head of "Erfassen" (`DayBudgets`), so the widget shows the same number. Steps come from the
    /// last Health read of the capture model and only while they belong to today; like calories and water they stay out of the
    /// file when the nutrition switch is off.
    private func snapshotIntake(on day: PlanDay) -> SnapshotIntake? {
        guard settings.widgetShowsNutrition else { return nil }
        let figures = budgets.figures(on: day)
        let steps = day == capture.today ? capture.todaySteps : nil
        return SnapshotIntake(kcal: figures.totals.kcal, hasEstimate: figures.totals.hasEstimate, goalKcal: figures.plan.kcal,
                              waterMilliliters: figures.totals.waterMilliliters, goalWaterMilliliters: figures.plan.waterMilliliters,
                              steps: steps, goalSteps: figures.plan.stepsPerDay, creditedKcal: figures.budget.credited)
    }

    /// Writes the snapshot. The plan part is only written from loaded task sources; otherwise (Siri in the
    /// background, a refresh that ran out of time) only today's intake of the existing file is replaced.
    func writeSnapshot(now: Date = .now) {
        guard settings.setupCompleted else {
            snapshotWriter.write(WidgetSnapshot(createdAt: now, days: []))
            return
        }
        if taskList.allSourcesSettled {
            snapshotWriter.write(makeSnapshot(now: now))
        } else if let existing = snapshotWriter.current() {
            let today = PlanDay(date: now, calendar: planning.calendar)
            snapshotWriter.write(existing.replacingToday(intake: snapshotIntake(on: today),
                                                         habits: snapshotHabits(existing: existing, now: now),
                                                         on: today, createdAt: now))
        }
    }

    /// Writes the snapshot one second after the last change (several changes arrive together).
    func scheduleSnapshot() {
        pendingSnapshot?.cancel()
        pendingSnapshot = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.writeSnapshot()
        }
    }

    /// The habits active today, as names and symbols only, for the configuration dialog of the habit control (#167).
    func writeControlHabits() {
        guard let controlState else { return }
        let today = habits.today
        controlState.writeHabits(habits.habits.filter { HabitRules.isActive($0, on: today, today: today) }
            .map { ControlHabit(id: $0.id, name: $0.name, symbol: $0.symbol) })
    }

    /// Keeps the advice widget in line with the main switch of the daily advice: stores it in the App Group at the start and
    /// after every change, and reloads the widget only when the stored value changed. The widget needs nothing else from the app.
    func startAdviceWidgetSync() {
        guard adviceSwitchUpdates == nil else { return }
        advice.syncWidgetSwitch()
        let changes = Observations { @MainActor [weak self] () -> Bool in
            self?.settings.adviceEnabled ?? true
        }
        adviceSwitchUpdates = Task { [weak self] in
            for await _ in changes { self?.advice.syncWidgetSwitch() }
        }
    }

    /// Rewrites the snapshot whenever the plan, tasks, today's intake or the widget-relevant settings change.
    func startSnapshotUpdates() {
        guard snapshotUpdates == nil else { return }
        capture.onTodayChanged = { [weak self] in
            self?.habits.refreshLocal()
            self?.scheduleSnapshot()
        }
        habits.onChanged = { [weak self] in self?.scheduleSnapshot() }
        habits.onListChanged = { [weak self] in
            TagwerkShortcuts.updateAppShortcutParameters()
            self?.writeControlHabits()
        }
        writeControlHabits()
        // Refreshes the speakable article names once at start; later changes are reported by the hook that
        // `TagwerkApp` installs at launch (it must also exist when an intent launches the app in the background).
        TagwerkShortcuts.updateAppShortcutParameters()
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            for day in planning.days {
                for event in day.events + day.blocks {
                    hasher.combine(event.id)
                    hasher.combine(event.title)
                    hasher.combine(event.start)
                    hasher.combine(event.end)
                }
                hasher.combine(day.deadlines)
            }
            hasher.combine(taskList.items)
            // A waiting mark makes a task rest or return, which changes the counts of the widgets and the watch.
            hasher.combine(taskList.waitingMarks)
            // Planning, moving back to the drawer or leaving a task on a past day changes the widget "Ungeplant"
            // without touching the events above.
            hasher.combine(planning.unplanned.map(\.id))
            hasher.combine(taskList.sourceStates.mapValues { String(describing: $0) })
            hasher.combine(settings.setupCompleted)
            hasher.combine(settings.widgetShowsNutrition)
            hasher.combine(settings.goalKilocalories)
            hasher.combine(settings.goalWaterMilliliters)
            // The budget follows the plan, the Health values of today and the switches; a change there rewrites the file.
            hasher.combine(capture.todayFigures)
            hasher.combine(settings.selectedCalendarIDs)
            hasher.combine(settings.planCalendarID)
            hasher.combine(settings.deadlineCalendarIDs)
            hasher.combine(capture.todayIntake)
            hasher.combine(capture.todaySteps)
            hasher.combine(settings.goalStepsPerDay)
            hasher.combine(habits.todayCounter)
            return hasher.finalize()
        }
        snapshotUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                self?.scheduleSnapshot()
            }
        }
    }
}
