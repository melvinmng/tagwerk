import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DisabledModuleNavigationTests {
    private func makeEnvironment() throws -> AppEnvironment {
        let container = try ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(),
                                             snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}))
        environment.settings.notesModuleEnabled = false
        environment.settings.captureModuleEnabled = false
        return environment
    }

    @Test func linkFocusesDisabledRowAndBackClearsEvenAnUnconsumedRequest() throws {
        let environment = try makeEnvironment()
        environment.settingsScrollTarget = .planning
        environment.openDisabledModule(.notes)

        #expect(environment.requestedTab == 2)
        #expect(environment.settingsPath == SettingsDestination.modules.path)
        #expect(environment.settingsScrollTarget == nil)
        #expect(environment.modules.focusedModule == .notes)
        #expect(environment.modules.disabledRouteNotice == .notes)
        #expect(!environment.modules.isEnabled(.notes))

        environment.settingsPath.removeLast()
        environment.settingsPath.append(.modules)
        #expect(environment.modules.disabledRouteNotice == nil)
        #expect(environment.modules.focusedModule == nil)
        #expect(!environment.modules.isEnabled(.notes))
    }

    @Test func searchReplacesNoticeEvenWhenThePageStaysOpen() throws {
        let environment = try makeEnvironment()
        for module in [AppModule.notes, .capture] {
            environment.openDisabledModule(.notes)
            environment.modules.focusedModule = nil
            let target = try #require(SettingsSearchIndex.target(forID: "module.\(module.rawValue)"))
            environment.openSettings(target)
            #expect(environment.settingsPath == SettingsDestination.modules.path)
            #expect(environment.modules.focusedModule == module)
            #expect(environment.modules.disabledRouteNotice == nil)
            #expect(!environment.modules.isEnabled(module))
        }
    }

    @Test func ordinaryPageAndUnrelatedSearchDiscardTheLink() throws {
        let environment = try makeEnvironment()
        for target in [SettingsTarget(path: SettingsDestination.modules.path, anchor: nil), .ai] {
            environment.openDisabledModule(.notes)
            environment.openSettings(target)
            #expect(environment.settingsPath == target.path)
            #expect(environment.modules.disabledRouteNotice == nil)
            #expect(environment.modules.focusedModule == nil)
        }
    }

    @Test func secondLinkReplacesTheScrolledNoticeUntilExplicitActivation() throws {
        let environment = try makeEnvironment()
        environment.openDisabledModule(.notes)
        environment.modules.focusedModule = nil
        #expect(environment.modules.disabledRouteNotice == .notes)

        environment.openDisabledModule(.capture)
        #expect(environment.modules.focusedModule == .capture)
        #expect(environment.modules.disabledRouteNotice == .capture)
        #expect(!environment.modules.isEnabled(.notes))
        #expect(!environment.modules.isEnabled(.capture))
        #expect(environment.modules.setEnabled(true, for: .capture) == .applied)
        #expect(environment.modules.disabledRouteNotice == nil)
    }

    @Test func financeLinkDoesNotGrantConsent() throws {
        let environment = try makeEnvironment()
        environment.settings.financeEnabled = false
        environment.settings.financeIntroShown = false
        environment.openDisabledModule(.finance)
        #expect(environment.modules.setEnabled(true, for: .finance) == .requiresFinanceIntro)
        #expect(!environment.modules.isEnabled(.finance))
        #expect(!environment.settings.financeIntroShown)
        #expect(environment.modules.disabledRouteNotice == .finance)
    }
}
