import Foundation
import GitHubKit
import Observation
import Synchronization

/// The device-flow steps the login needs; `DeviceFlowClient` is the real implementation.
protocol DeviceLogin: Sendable {
    func requestCode() async throws -> DeviceCode
    func pollForToken(_ code: DeviceCode) async throws -> GitHubCredentials
}

extension DeviceFlowClient: DeviceLogin {}

/// "Mit GitHub anmelden": shows the user code, waits for confirmation on github.com, stores the tokens.
@MainActor
@Observable
final class GitHubLoginModel {
    enum Phase: Equatable {
        case idle
        case requestingCode
        case showingCode(DeviceCode)
        case signedIn(String)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private let login: any DeviceLogin
    private let session: GitHubSession
    private let onSignedIn: () async -> String?
    private let onSignedOut: () async -> Void
    @ObservationIgnored private let loginTask = Mutex<Task<Void, Never>?>(nil)
    @ObservationIgnored private var attemptID = 0

    init(login: any DeviceLogin, session: GitHubSession,
         onSignedIn: @escaping () async -> String?, onSignedOut: @escaping () async -> Void) {
        self.login = login
        self.session = session
        self.onSignedIn = onSignedIn
        self.onSignedOut = onSignedOut
    }

    deinit {
        loginTask.withLock { $0?.cancel() }
    }

    /// Runs the whole device flow; returns when signed in, failed or cancelled.
    func start() async {
        loginTask.withLock { $0 }?.cancel()
        attemptID += 1
        let attempt = attemptID
        let task = Task { await runLogin(attempt: attempt) }
        loginTask.withLock { $0 = task }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func cancel() {
        attemptID += 1
        loginTask.withLock {
            $0?.cancel()
            $0 = nil
        }
        phase = .idle
    }

    func signOut() async {
        cancel()
        await session.signOut()
        await onSignedOut()
    }

    private func runLogin(attempt: Int) async {
        guard attempt == attemptID else { return }
        phase = .requestingCode
        do {
            let code = try await login.requestCode()
            guard attempt == attemptID, !Task.isCancelled else { return }
            phase = .showingCode(code)
            let credentials = try await login.pollForToken(code)
            guard attempt == attemptID, !Task.isCancelled else { return }
            try await session.signIn(credentials)
            guard attempt == attemptID, !Task.isCancelled else { return }
            let name = await onSignedIn()
            guard attempt == attemptID, !Task.isCancelled else { return }
            phase = .signedIn(name ?? "GitHub")
        } catch is CancellationError {
            if attempt == attemptID { phase = .idle }
        } catch {
            guard attempt == attemptID, !Task.isCancelled else { return }
            phase = .failed(Self.message(for: error))
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case GitHubAuthError.expired: String(localized: "Der Code ist abgelaufen. Bitte neu starten.")
        case GitHubAuthError.denied: String(localized: "Die Anmeldung wurde auf GitHub abgelehnt.")
        case GitHubAuthError.network: String(localized: "Keine Verbindung zu GitHub.")
        default: String(localized: "Anmeldung fehlgeschlagen: \(error.localizedDescription)")
        }
    }
}
