import Foundation
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ModuleControllerTests {
    @Test func freshInstallWithoutDataEntersModuleSelection() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let controller = ModuleController(settings: settings, context: context)

        controller.classifyInitialInstall(freshInstall: true)
        #expect(controller.needsInitialSelection)
        #expect(settings.moduleSetupVersion == 1)

        controller.confirmOnboardingSelection([.notes, .alarm])
        #expect(!controller.needsInitialSelection)
        #expect(settings.moduleSetupVersion == 2)
        #expect(controller.isEnabled(.notes))
        #expect(controller.isEnabled(.alarm))
        #expect(!controller.isEnabled(.remote))
        #expect(!controller.isEnabled(.capture))
        #expect(!controller.isEnabled(.finance))
        #expect(!controller.isEnabled(.advice))
    }

    @Test func existingInstallUpgradePreservesModulesAndExistingSwitches() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.setupCompleted = true
        settings.financeEnabled = false
        settings.adviceEnabled = true
        settings.bibleStudyOffer = .never
        let controller = ModuleController(settings: settings, context: context)

        controller.classifyInitialInstall(freshInstall: false)
        #expect(!controller.needsInitialSelection)
        #expect(settings.moduleSetupVersion == 2)
        #expect(controller.isEnabled(.remote))
        #expect(controller.isEnabled(.notes))
        #expect(controller.isEnabled(.capture))
        #expect(controller.isEnabled(.alarm))
        #expect(controller.isEnabled(.friends))
        #expect(controller.isEnabled(.advice))
        #expect(!controller.isEnabled(.finance))
        #expect(!controller.isEnabled(.bibleStudy))
    }

    @Test func activeAlarmsBlockDisablingAlarmModule() throws {
        @MainActor final class FlagBox { var active = true }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let alarms = FlagBox()
        let controller = ModuleController(settings: settings, context: context,
                                          hasActiveAlarms: { alarms.active },
                                          hasAnyAlarms: { alarms.active })
        controller.classifyInitialInstall(freshInstall: false)

        #expect(controller.setEnabled(false, for: .alarm) == .blockedByActiveAlarm)
        #expect(controller.isEnabled(.alarm))

        alarms.active = false
        #expect(controller.setEnabled(false, for: .alarm) == .applied)
        #expect(!controller.isEnabled(.alarm))
    }

    @Test func setupModelSkipsRemoteStepWhenRemoteModuleNotSelected() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let store = InMemoryReminderStore(lists: [], records: [])
        var confirmed: Set<AppModule>?
        let model = SetupModel(store: store, settings: settings, showsModuleSelection: true,
                               onConfirmModules: { confirmed = $0 })
        #expect(model.phase == .modules)
        #expect(model.current == nil)

        model.toggleModule(.notes)
        model.confirmModules()
        #expect(confirmed == [.notes])
        #expect(model.phase == .permissions)
        #expect(model.visibleSteps.count == 5)
        #expect(!model.visibleSteps.contains(.github))
    }

    @Test func setupModelIncludesRemoteStepWhenRemoteModuleSelected() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let store = InMemoryReminderStore(lists: [], records: [])
        let model = SetupModel(store: store, settings: settings, showsModuleSelection: true)

        model.toggleModule(.remote)
        model.confirmModules()
        #expect(model.visibleSteps.count == 6)
        #expect(model.visibleSteps.contains(.github))
    }

    @Test func routerDiscardsPrefillAndDictationForDisabledModules() {
        let router = AppRouter()
        router.open(.captureMeal, prefill: .meal(text: "Salat"))
        let mealRequest = router.takeRequest(setupCompleted: true, isModuleEnabled: { $0 != .capture })
        #expect(mealRequest?.route == .captureMeal)
        #expect(router.takeCapturePrefill() == nil)

        router.open(.notesDictate)
        _ = router.takeRequest(setupCompleted: true, isModuleEnabled: { $0 != .notes })
        #expect(!router.takeDictationRequest())
    }

    @Test(arguments: [false, true], [false, true])
    func learningCountsOnceWithoutChangingEitherSwitch(goals: Bool, cards: Bool) throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let controller = ModuleController(settings: settings, context: context)
        let baseline = controller.enabledCount
        settings.studyGoalsModuleEnabled = goals
        settings.recallModuleEnabled = cards
        controller.classifyInitialInstall(freshInstall: false)

        #expect(controller.learningEnabled == (goals || cards))
        #expect(controller.enabledCount == baseline + (goals || cards ? 1 : 0))
        #expect(controller.isEnabled(.recall) == cards)
        #expect(controller.isEnabled(.studyGoals) == goals)
        #expect(AppModule.modules(in: .learning) == [.studyGoals, .recall])
        #expect(AppModule.entryCount == AppModule.allCases.count - 1)
        controller.setEnabled(!goals, for: .studyGoals)
        #expect(settings.recallModuleEnabled == cards)
        controller.setEnabled(!cards, for: .recall)
        #expect(settings.studyGoalsModuleEnabled == !goals)
    }

    @Test func learningSearchSharesOneResultAndKeepsBothSwitchTargets() {
        for term in ["Lernen", "Lernziele", "Lernkarten"] {
            let hits = SettingsSearchIndex.hits(for: term).filter { $0.target.focusedModule?.group == .learning }
            #expect(hits.map(\.id) == ["module.learning"])
        }
        #expect(AppRouter.requiredModule(for: .recallStudy) == .recall)
    }

    @Test func settingsSearchFindsModulesPageAndEachModule() {
        #expect(SettingsSearchIndex.target(forID: "page.modules") != nil)
        for module in AppModule.allCases {
            let target = SettingsSearchIndex.target(forID: "module.\(module.rawValue)")
            #expect(target?.path == SettingsDestination.modules.path)
            #expect(target?.focusedModule == module)
        }
    }
}
