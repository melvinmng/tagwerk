import Foundation
import GitHubKit
import SwiftUI
import TagwerkCore

/// Screens the UI test mode can open at launch with `-TagwerkUITestScreen <name>`, so an audit does not have to scroll to a
/// settings page row by row. The names are stable identifiers of the tests, not routes of the app: the argument is only read in
/// debug builds for the simulator (`UITestMode.screen`), so no `tagwerk://` link and no release build can reach it.
enum UITestScreen: RawRepresentable, Hashable, CaseIterable {
    case settings(SettingsDestination)
    case share(ShareTarget)
    case challenge(WakeChallenge)
    case layout(UITestLayoutPage)
    case githubRepositoryPicker
    case githubProjectPicker
    case githubLabelPicker

    static var allCases: [UITestScreen] {
        SettingsDestination.allCases.map(Self.settings) + ShareTarget.allCases.map(Self.share)
            + WakeChallenge.allCases.map(Self.challenge) + UITestLayoutPage.allCases.map(Self.layout)
            + [.githubRepositoryPicker, .githubProjectPicker, .githubLabelPicker]
    }

    var rawValue: String {
        switch self {
        case .settings(let page): "settings.\(page.rawValue)"
        case .share(let target): "share.\(target.rawValue)"
        case .challenge(let kind): "challenge.\(kind.rawValue)"
        case .layout(let page): "layout.\(page.rawValue)"
        case .githubRepositoryPicker: "github.repositoryPicker"
        case .githubProjectPicker: "github.projectPicker"
        case .githubLabelPicker: "github.labelPicker"
        }
    }

    init?(rawValue: String) {
        guard let screen = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = screen
    }

    /// The screen named by the value after `-TagwerkUITestScreen` in `arguments`; `nil` without the argument, without a value
    /// and for a name that is not listed (the app then starts on its first screen, and the test that asked fails on the missing page).
    static func named(in arguments: [String]) -> UITestScreen? {
        guard let index = arguments.firstIndex(of: UITestMode.screenArgument), index + 1 < arguments.count else { return nil }
        return UITestScreen(rawValue: arguments[index + 1])
    }

    /// The pages pushed onto the stack of the "Einstellungen" tab, outermost first.
    var settingsPath: [SettingsDestination] {
        switch self {
        case .settings(let destination): destination.path
        case .share, .challenge, .layout, .githubRepositoryPicker, .githubProjectPicker, .githubLabelPicker: []
        }
    }

    /// The import previews and GitHub pickers use invented content without touching the live inbox or a remote account.
    var isSheet: Bool {
        switch self {
        case .share, .challenge, .layout, .githubRepositoryPicker, .githubProjectPicker, .githubLabelPicker: true
        case .settings: false
        }
    }
}

extension UITestScreen: Identifiable {
    var id: String { rawValue }
}

#if DEBUG && targetEnvironment(simulator)
extension AppEnvironment {
    /// UI test mode only: opens the screen of `-TagwerkUITestScreen`, with the mechanism of `openShopping()` and the other router
    /// targets (a typed navigation path plus `requestedTab`). Called once before the app reports itself as ready, so the screen
    /// and the "demo data ready" marker appear in the same update.
    func openUITestScreen() {
        guard let screen = UITestMode.screen else { return }
        if screen.isSheet {
            uiTestSheet = screen
            return
        }
        settingsPath = screen.settingsPath
        requestedTab = 2
    }
}

extension AppEnvironment {
    /// UI test mode only: hands the route of `-TagwerkUITestRoute` to the router, which the root view then opens like a link.
    /// Called together with `openUITestScreen()`, before the app reports itself as ready.
    func openUITestRoute() {
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestDecisionTap") {
            notificationDelegate.handle(NotificationPayload.userInfo(for: .decisionReviews))
            return
        }
        guard let route = UITestMode.route else { return }
        router.open(route)
    }
}

/// Only an unsaved step is edited. These fixtures never schedule alarms.
private struct ChallengeEditorFixture: View {
    @State private var step: WakeStep

    init(kind: WakeChallenge) {
        var initial = WakeStep(kind: kind)
        if UITestMode.isChallengeReady {
            switch kind {
            case .hunt: initial.targets = [.chair]
            case .code: initial.barcode = "0123456789012"
            case .photo:
                let rect = CGRect(x: 0, y: 0, width: 240, height: 160)
                initial.reference = UIGraphicsImageRenderer(size: rect.size).pngData { context in
                    UIColor.systemIndigo.setFill()
                    context.fill(rect)
                    UIImage(systemName: "house.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                        .draw(in: CGRect(x: 76, y: 40, width: 88, height: 80))
                }
            default: break
            }
        }
        _step = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack { WakeStepEditor(step: $step) }
    }
}

/// Exercise the real picker and its consent boundary without tokens, a cache or a network client.
private struct LabelPickerFixture: View {
    @MainActor private final class Source: LabelPickerSource {
        let account = UUID()
        let offlineSince: Date? = nil
        let login: String? = "example"

        func repositoryLabels(_ repository: String, session: UUID, refresh: Bool) async throws -> [RepositoryLabel] {
            let fixture = #"{"id":42,"name":"ExampleMarker","color":"2096fa"}"#
            return [try JSONDecoder().decode(RepositoryLabel.self, from: Data(fixture.utf8))]
        }

        func changeRepositoryLabel(_ change: RepositoryLabelChange, repository: String, session: UUID) async throws -> [RepositoryLabel] {
            throw CancellationError()
        }
    }

    @State private var source = Source()
    @State private var selection: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                GitHubLabelPicker(source: source, repository: "example/project", selection: selection,
                                  creating: true, readOnly: false, measuresUsage: true,
                                  toggle: { label, selected, _ in selection = selected ? [label.name] : [] },
                                  deleted: { _ in })
                NavigationLink("Tagwerk verbessern") { TelemetrySettingsView() }
            }
        }
    }
}

/// UI test mode only: sheets with invented data, opened over the tabs by `-TagwerkUITestScreen`.
struct UITestSheets: ViewModifier {
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content.sheet(item: Bindable(environment).uiTestSheet) { screen in
            switch screen {
            case .githubLabelPicker:
                LabelPickerFixture()
            case .githubProjectPicker:
                ProjectPickerSheet(projects: Self.projects, linkedProjectIDs: ["PVT_1"], linkedRepository: "beispiel/app",
                                   initialSelection: ["PVT_1"]) { _ in }
            case .githubRepositoryPicker:
                RepositoryPickerSheet(repositories: Self.repositories, selected: "beispiel/app",
                                      recent: ["beispiel/app", "beispiel/studium"]) { _ in }
            case .share(let target):
                ShareImportSheet(item: Self.sharedItem(target)).modifier(UITestAppearance())
            case .challenge(let kind):
                ChallengeEditorFixture(kind: kind).modifier(UITestAppearance())
            case .layout(let page):
                UITestLayoutSheet(page: page).modifier(UITestAppearance())
            case .settings:
                EmptyView()
            }
        }
    }

    private static func sharedItem(_ target: ShareTarget) -> ShareInboxItem {
        let title = "Planning the spring picnic with the whole team"
        let args = ProcessInfo.processInfo.arguments
        if target == .shopping, let index = args.firstIndex(of: "-TagwerkUITestShoppingText"), index + 1 < args.count,
           let data = Data(base64Encoded: args[index + 1]), let text = String(data: data, encoding: .utf8) {
            return ShareInboxItem(createdAt: .now, target: target, title: title, text: text)
        }
        let text = "2 apples\n1 l milk\n2 bananas"
        let mail = MailMessage(subject: title, senderName: "Robin", bodyText: "Please bring the supplies on Friday.")
        return ShareInboxItem(createdAt: .now, target: target, title: title, text: text,
                              mail: target == .mailTask ? mail : nil)
    }

    private static let repositories: [String] = ["beispiel/app", "beispiel/studium", "beispiel/web"]
        + (1...25).map { "beispiel/repository-\($0)" }

    private static let projects: [ProjectInfo] = [
        ProjectInfo(id: "PVT_1", number: 1, title: "App", fields: [ProjectField(id: "F", name: "Status",
            orderedOptions: ["Backlog", "Ready", "In progress", "Done"].map { ProjectFieldOption(id: $0, name: $0) })],
            repositories: ["beispiel/app"]),
        ProjectInfo(id: "PVT_2", number: 2, title: "Studium und Klausuren", fields: [], repositories: []),
        ProjectInfo(id: "PVT_3", number: 3, title: "Privat und Haushalt", fields: [], repositories: []),
    ]
}
#endif

extension View {
    /// Adds the sheets of the UI test mode; changes nothing outside it.
    func uiTestSheets() -> some View {
        #if DEBUG && targetEnvironment(simulator)
        modifier(UITestSheets())
        #else
        self
        #endif
    }
}
