import AuthenticationServices
import Foundation
import Observation
import TagwerkCore
import UIKit

@MainActor
private final class JiraBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?
    private let window: UIWindow

    private init(window: UIWindow) {
        self.window = window
        super.init()
    }

    static func open(_ url: URL) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.filter { $0.activationState == .foregroundActive }.compactMap(\.keyWindow)
        guard let window = windows.first else { throw JiraFailure.denied }
        return try await JiraBrowser(window: window).present(url)
    }

    private func present(_ url: URL) async throws -> URL {
        // The system holds its presentation provider weakly. Keep it alive for this attempt only.
        defer { session = nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = ASWebAuthenticationSession(url: url, callback: .customScheme("tagwerk")) { [weak self] url, _ in
                    Task { @MainActor in self?.finish(url) }
                }
                session.presentationContextProvider = self
                // Signing out of Tagwerk must let a new user choose their own Atlassian account on this device.
                session.prefersEphemeralWebBrowserSession = true
                self.session = session
                if Task.isCancelled || !session.start() { finish(nil) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.session?.cancel()
                self?.finish(nil)
            }
        }
    }

    private func finish(_ url: URL?) {
        guard let continuation else { return }
        self.continuation = nil
        if let url { continuation.resume(returning: url) }
        else { continuation.resume(throwing: CancellationError()) }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { window }
    }
}

extension AppSettings {
    var jiraSelections: [String: [String]] {
        get { decodedSettings.jiraSelections.decoded(jiraSelectionsData, default: [:]) }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            jiraSelectionsData = try? encoder.encode(newValue)
        }
    }
}

@MainActor
@Observable
final class JiraConnection {
    private let settings: AppSettings
    private var oauth: JiraOAuth
    private let defaultOrigin: String
    private let store: any JiraCredentialStore
    private let cacheDirectory: URL?
    private let authorize: @MainActor (URL) async throws -> URL
    private(set) var provider: JiraTaskProvider?
    var isConfigured: Bool { oauth.base != nil }
    var serviceOrigin: URL? { oauth.base }
    var hasCustomService: Bool { serviceOrigin != JiraOAuth.origin(defaultOrigin) }
    private(set) var working = false
    private(set) var error: String?
    private(set) var sites: [JiraSite] = []
    private(set) var retryUnlock = false
    @ObservationIgnored private var pending: JiraToken?

    init(settings: AppSettings, store: any JiraCredentialStore = JiraKeychain(),
         transport: any JiraTransport = JiraHTTPS(), origin: String? = nil,
         cacheDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
         authorize: (@MainActor (URL) async throws -> URL)? = nil) {
        self.authorize = authorize ?? JiraBrowser.open
        self.cacheDirectory = cacheDirectory
        self.settings = settings
        self.store = store
        let configured = origin ?? (Bundle.main.object(forInfoDictionaryKey: "JiraOAuthOrigin") as? String ?? "")
        self.defaultOrigin = configured
        self.oauth = JiraOAuth(origin: configured, transport: transport)
    }

    func checkService(_ address: String) async throws -> JiraServiceCheck {
        guard provider == nil, !working, !retryUnlock, pending == nil else { throw JiraFailure.denied }
        return try await JiraOAuth(origin: address, transport: oauth.transport).checkService()
    }

    /// A signed-in session always keeps its issuer. Only a signed-out user can choose the next service.
    func useService(_ checked: JiraServiceCheck?) {
        guard provider == nil, !working, !retryUnlock, pending == nil else { return }
        oauth = JiraOAuth(origin: checked?.origin.absoluteString ?? defaultOrigin, transport: oauth.transport)
        error = nil
    }

    #if DEBUG && targetEnvironment(simulator)
    func installDemo() -> JiraTaskProvider {
        let due = UITestMode.isGitHubTasksRequested ? PlanDay(date: UITestMode.now(), calendar: .tagwerk) : nil
        let blocked = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestJiraWaiting")
        let allowsDueDateOnCreate = !ProcessInfo.processInfo.arguments.contains("-TagwerkUITestJiraNoDueField")
        let inbox = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestJiraInbox")
        let demo = DemoJira.provider(transport: DemoJira.Service(due: due, blocked: blocked,
                                                                allowsDueDateOnCreate: allowsDueDateOnCreate, inbox: inbox))
        provider = demo
        return demo
    }
    #endif

    func restore() -> JiraTaskProvider? {
        guard provider == nil else { return provider }
        do {
            let credentials = try store.load()
            retryUnlock = false
            guard let credentials else { return nil }
            // The issuer was stored with the grant in the device keychain. Never send a refresh to a new build default.
            let original = JiraOAuth(origin: credentials.token.issuer.absoluteString, transport: oauth.transport)
            guard original.base != nil else {
                error = JiraFailure.configuration.message
                return nil
            }
            oauth = original
            error = nil
            let source = makeProvider(credentials)
            provider = source
            return source
        } catch {
            // Access before first unlock is temporary. Never clear a keychain item on a read failure.
            retryUnlock = true
            self.error = JiraFailure.keychain.message
            return nil
        }
    }

    private static var invalidSelection: String {
        String(localized: "Die gespeicherte Jira-Auswahl ist nicht lesbar. Wähle die Quellen erneut.")
    }

    /// A damaged selection is not permission to load the entire site.
    private func selectedIDs(for key: String) -> Set<String>? {
        if error == Self.invalidSelection { error = nil }
        guard let data = settings.jiraSelectionsData else { return nil }
        guard let selections = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            error = Self.invalidSelection
            return []
        }
        return selections[key].map { Set($0) }
    }

    /// The provider survives an in-place backup restore. Load the restored selection before the first network read.
    @discardableResult
    func restoreSelection() -> Bool {
        guard let provider else { return false }
        let restored = selectedIDs(for: provider.account.namespace)
        guard provider.selection != restored else { return false }
        provider.choose(restored, persist: false)
        return true
    }

    private func makeProvider(_ credentials: JiraCredentials) -> JiraTaskProvider {
        let session = JiraSession(credentials: credentials, store: store, oauth: oauth)
        let api = JiraAPI(session: session, transport: oauth.transport)
        let key = credentials.account.namespace
        return JiraTaskProvider(api: api, cache: JiraCache(account: credentials.account, directory: cacheDirectory),
                                selection: selectedIDs(for: key),
                                persistSelection: { [weak self, settings] ids in
                                    settings.jiraSelections[key] = ids?.sorted()
                                    if self?.error == Self.invalidSelection { self?.error = nil }
                                })
    }

    func start(in tasks: TaskListModel) async {
        guard !working, provider == nil, sites.isEmpty, !retryUnlock else { return }
        guard let base = oauth.base else { error = JiraFailure.configuration.message; return }
        working = true
        error = nil
        defer { working = false }
        do {
            let attempt = JiraAuthorization()
            let callback = try await authorize(attempt.url(base: base))
            let token = try await oauth.exchange(attempt, callback: callback)
            let choices = try await oauth.sites(using: token)
            pending = token
            sites = choices
            if choices.count == 1, let site = choices.first { try await connect(site, in: tasks) }
        } catch is CancellationError {
            cancelChoice()
        } catch {
            self.error = (error as? JiraFailure ?? .denied).message
            cancelChoice()
        }
    }

    func select(_ site: JiraSite, in tasks: TaskListModel) async {
        guard !working, sites.contains(site) else { return }
        working = true
        defer { working = false }
        do { try await connect(site, in: tasks) }
        catch { self.error = (error as? JiraFailure ?? .denied).message }
    }

    private func connect(_ site: JiraSite, in tasks: TaskListModel) async throws {
        guard let pending, provider == nil else { throw JiraFailure.denied }
        let credentials = try await oauth.identify(site, using: pending)
        try Task.checkCancellation()
        guard self.pending != nil else { throw CancellationError() }
        do { try store.save(credentials) }
        catch { throw JiraFailure.keychain }
        cancelChoice()
        error = nil
        let source = makeProvider(credentials)
        self.provider = source
        retryUnlock = false
        await tasks.register(source, reloadOnlySource: true)
    }

    func cancelChoice() {
        pending = nil
        sites = []
    }

    @discardableResult
    func disconnect(expired: Bool = false) -> Bool {
        do { try store.delete(); error = nil }
        catch {
            self.error = JiraFailure.keychain.message
            if !expired { return false }
        }
        provider?.clear()
        provider = nil
        cancelChoice()
        return true
    }
}
