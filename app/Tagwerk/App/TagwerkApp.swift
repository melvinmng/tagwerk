import AppIntents
import Combine
import HealthBridge
import SwiftData
import SwiftUI
import TagwerkCore
import TagwerkTelemetry
import UserNotifications
import WidgetKit

@main
struct TagwerkApp: App {
    private enum LaunchState {
        case ready(AppEnvironment)
        case failed(error: String, storeURL: URL)
    }

    @State private var launchState: LaunchState
    @State private var answeredTelemetry = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UITestMode.trace("process started, arguments: \(ProcessInfo.processInfo.arguments.dropFirst().joined(separator: " "))")
        _launchState = State(initialValue: Self.bootstrap())
    }

    @MainActor
    private static func bootstrap() -> LaunchState {
        // Neither hosted tests nor UI tests may touch the real App Group, including on startup failure.
        let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || UITestMode.isActive
        let controlState: ControlState? = isTestHost ? nil : .live()
        do {
            let container = try ModelContainerFactory.make(inMemory: UITestMode.isActive)
            var health: (any HealthStoring)?
            #if DEBUG && targetEnvironment(simulator)
            if DemoData.isRequested { health = DemoHealthStore() }
            #endif
            if UITestMode.isActive { UIView.setAnimationsEnabled(false) }
            let freshInstall = try container.mainContext.fetchCount(FetchDescriptor<AppSettings>()) == 0
            let profiles = isTestHost ? FocusProfileStore() : FocusProfileStore.deviceStore(in: .applicationSupportDirectory)
            let environment = try AppEnvironment(modelContainer: container, freshInstall: freshInstall,
                                                 sleepDefaults: isTestHost ? nil : .standard, focusProfiles: profiles, health: health,
                                                 snapshotWriter: isTestHost ? nil : .live(),
                                                 focusShield: isTestHost ? FocusShieldController() : .live(),
                                                 shareInbox: isTestHost ? nil : AppGroup.shareInboxDirectory.map { ShareInbox(directory: $0) },
                                                 controlState: controlState,
                                                 controlReloader: isTestHost ? nil : SystemControlReloader(),
                                                 widgetReloader: isTestHost ? { _ in } : { WidgetCenter.shared.reloadTimelines(ofKind: $0) })
            if !isTestHost || UITestMode.isActive { WakeStore.shared.sleepSession = environment.sleepSession }
            if !isTestHost, health == nil,
               let identifier = Bundle.main.object(forInfoDictionaryKey: "TagwerkCloudContainer") as? String,
               identifier.hasPrefix("iCloud.") {
                environment.configureCloud(identifier: identifier, freshInstall: freshInstall)
            }
            // App Intents run in this process and share the one model container (phase 4 design §8).
            let services = IntentServices(environment: environment)
            AppDependencyManager.shared.add(dependency: services)
            // The controls run their intents here, also when the system starts the app in the background for one.
            ControlActionRouter(writer: services, focus: environment.focus, router: environment.router).install()
            // The watch app talks to the phone here too; hosted tests never activate the system session.
            if !isTestHost { WatchBridge.install(environment: environment, services: services) }
            FocusProfileEntitySource.profiles = { profiles.controlProfiles.profiles }
            HabitEntitySource.activeHabits = { services.activeHabits() }
            FriendEntitySource.provider = { services.friendEntities(includePaused: $0) }
            // New article names become speakable, also after a Siri add that launched the app in the background
            // (`RootView.task` does not run then). Hosted unit tests do not talk to the system.
            if !isTestHost {
                environment.shopping.onNamesChanged = { TagwerkShortcuts.updateAppShortcutParameters() }
            }
            // Set before launch ends, so a tap that launched the app is not lost.
            UNUserNotificationCenter.current().delegate = environment.notificationDelegate
            if !isTestHost { SystemNotificationCenter.registerCategories() }
            return .ready(environment)
        } catch {
            if let controlState, controlState.writeRecallWidget(allowed: controlState.allowsRecallWidget, snapshot: nil) {
                WidgetCenter.shared.reloadTimelines(ofKind: RecallWidgetSnapshot.kind)
            }
            return .failed(error: String(describing: error), storeURL: ModelContainerFactory.persistentConfiguration().url)
        }
    }

    var body: some Scene {
        let currentEnvironment: AppEnvironment? = if case .ready(let environment) = launchState { environment } else { nil }
        WindowGroup {
            switch launchState {
            case .ready(let environment):
                readyView(environment)
            case .failed(let error, let storeURL):
                StoreRecoveryView(errorDescription: error, storeURL: storeURL) {
                    launchState = Self.bootstrap()
                }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) { [currentEnvironment] in
            await currentEnvironment?.makeBackgroundRefresh().run()
        }
    }

    private var initialPrivacyChoice: ((Bool, Bool) -> Void)? {
        guard !answeredTelemetry, let choice = AppTelemetry.launch, choice.needsDecision else { return nil }
        return { usage, diagnostics in
            choice.decide(usage: usage, diagnostics: diagnostics)
            answeredTelemetry = true
        }
    }

    @ViewBuilder
    private func readyView(_ environment: AppEnvironment) -> some View {
        RootView(initialPrivacyChoice: initialPrivacyChoice)
            .environment(environment)
            .modelContainer(environment.modelContainer)
            .modifier(UITestAppearance())
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                environment.recallWidget.refresh()
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase != .inactive else { return }
                AppTelemetry.client.setActive(phase == .active) { expire in
                    let handle = BackgroundTaskHandle(name: "Telemetry delivery", expiration: expire)
                    guard handle.isValid else { return nil }
                    return { handle.end() }
                }
            }
            .task {
                UITestMode.trace("start task entered")
                // A focus session that survived the app being closed or killed; first, before the slow network calls.
                await environment.focus.restore()
                UITestMode.trace("focus session restored")
                // UI test mode: the observation runs before the seeding, so the EventKit echo of the demo data is handled
                // (and waited for by `DemoData`) instead of arriving later, while a test already runs.
                if UITestMode.isActive { environment.startObservingChanges() }
                #if DEBUG && targetEnvironment(simulator)
                let demoSeedResult = await DemoData.seedIfRequested(environment)
                let demoDataCreated = demoSeedResult.created
                let demoSourcesSettled = demoSeedResult == .seeded(settled: true)
                UITestMode.trace("demo data created: \(demoDataCreated)")
                #else
                let demoDataCreated = false
                let demoSourcesSettled = false
                #endif
                // Notes in "Zuletzt gelöscht" go for good after 30 days.
                environment.notes.purgeExpired(calendar: environment.planning.calendar)
                environment.startObservingChanges()
                // The "Planen" tab is shown first; it needs the tasks without waiting for the task tab.
                // In UI test mode, a settled DemoData echo has already refreshed deviceSources, reminders, planning, shopping
                // and event alarm defaults; avoid duplicating that reload on every cold UI test launch.
                if environment.settings.setupCompleted && !demoSourcesSettled {
                    await environment.loadInitialSources()
                    environment.eventAlarmDefaults.requestRun()
                }
                await environment.ai.refreshAccount()
                await environment.activateGitHubIfSignedIn()
                environment.startReconnectWatch()
                environment.startNotificationUpdates()
                environment.startRoutineReminderUpdates()
                environment.startFocusUpdates()
                environment.startHabitSourceUpdates()
                environment.startSnapshotUpdates()
                environment.startAdviceWidgetSync()
                // Last statements of the start: the UI tests wait for the marker this sets, so nothing of the start
                // may change the screen afterwards. A screen asked for with `-TagwerkUITestScreen` opens in the same update.
                #if DEBUG && targetEnvironment(simulator)
                if demoDataCreated {
                    environment.openUITestScreen()
                    environment.openUITestRoute()
                }
                #endif
                if demoDataCreated { environment.isDemoDataReady = true }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active, let cloud = environment.cloud else { return }
                while !Task.isCancelled {
                    await cloud.sync()
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    Task { await environment.refreshDeviceSources() }
                    environment.noteLock.refresh()
                    environment.recallWidget.refresh()
                    environment.financeLock.refresh()
                    // Items shared from other apps; the root view opens their sheets once nothing else is open.
                    environment.shareInbox.appBecameActive()
                    Task {
                        await environment.focus.restore()
                        // A start before the first unlock could not read the GitHub sign-in; try again.
                        await environment.activateGitHubIfSignedIn()
                        // Own task: a slow GitHub answer must not hold up the steps below.
                        Task { await environment.refreshGitHubOnForeground() }
                        Task {
                            await environment.activateJiraIfUnlocked()
                            await environment.taskList.reloadOnForeground(.jira, maxAge: ForegroundRefreshPolicy.defaultMaxAge)
                        }
                        environment.eventAlarmDefaults.requestRun()
                        // The permission may have changed in the iOS settings; the time zone may have changed.
                        await environment.notifications.reschedule()
                        await environment.routineNotifications.reschedule()
                        // Health entries that could not be written or deleted earlier.
                        await environment.capture.reload()  // follows to the new day after midnight
                        await environment.habits.reload(day: environment.capture.day)
                        await environment.capture.syncPending()
                    }
                case .background:
                    PlanningDiagnostics.shared.endSession()
                    // Flush pending debounced edits before locking, taking a snapshot, or starting backup.
                    environment.notes.flushPendingEdits()
                    // Everything protected is closed again, before anything else runs.
                    environment.noteLock.appDidEnterBackground()
                    environment.recallWidget.refresh()
                    environment.financeLock.appDidEnterBackground()
                    environment.decisionLock.lockNow()
                    environment.notes.attachments?.cleanupExports()
                    // Directly, not debounced: the app may be suspended before a delayed run starts.
                    // The snapshot reads the store directly, so it is written first, before any await.
                    environment.writeSnapshot()
                    // The automatic backup and the follow-up work below must finish before the app is suspended; one background
                    // task covers all of it and is ended exactly once, by whichever of expiration and completion comes first.
                    let backgroundTask = BackgroundTaskHandle(name: "tagwerk.background")
                    environment.backup.runAutomaticBackupIfDue()
                    Task {
                        defer { backgroundTask.end() }
                        let cloudSync = Task { await environment.cloud?.sync() }
                        if UIApplication.shared.applicationState == .background {
                            await WakeStore.shared.setBackgrounded(true)
                        }
                        await environment.makeBackgroundRefresh().submitNext()
                        await environment.notifications.reschedule()
                        // Health entries that could not be written or deleted earlier.
                        await environment.capture.reload()  // follows to the new day after midnight
                        await environment.habits.reload(day: environment.capture.day)
                        await environment.capture.syncPending()
                        // Again after the reload, in case Health catch-up or the new day changed something.
                        environment.writeSnapshot()
                        _ = await cloudSync.value
                    }
                default:
                    break
                }
            }
    }
}

/// One `UIBackgroundTaskIdentifier` that is ended exactly once, whether the system expires it or the work finishes first.
@MainActor
private final class BackgroundTaskHandle {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    var isValid: Bool { identifier != .invalid }

    init(name: String, expiration: @escaping @MainActor @Sendable () -> Void = {}) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            guard let self, isValid else { return }
            expiration()
            end()
        }
    }

    /// Ends the task; later calls do nothing.
    func end() {
        guard identifier != .invalid else { return }
        let task = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }
}
