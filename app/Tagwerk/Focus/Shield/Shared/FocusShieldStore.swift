import Foundation
import ManagedSettings

/// The app and its Device Activity extension share this one file and named store.
/// Coordinate the read, write and enforcement together. An in-flight callback must
/// not restore an old shield after the app has paused or stopped a session.
struct FocusShieldStore {
    let directory: URL?
    let apply: (Set<ApplicationToken>?) -> Void

    static func live() -> Self {
        let group = Bundle.main.object(forInfoDictionaryKey: "TagwerkAppGroup") as? String
        let root = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        return Self(directory: root?.appending(path: "FocusShield", directoryHint: .isDirectory)) { exceptions in
            let settings = ManagedSettingsStore(named: .init("tagwerk.focus"))
            if let exceptions {
                settings.shield.applicationCategories = .all(except: exceptions)
            } else {
                settings.clearAllSettings()
            }
        }
    }

    static func receive(_ name: String) {
        guard name.hasPrefix(FocusShieldPlan.prefix) else { return }
        let store = live()
        do {
            try store.reconcile(name, now: Date.init)
        } catch {
            store.apply(nil)
        }
    }

    func read() throws -> FocusShieldState? {
        try coordinate { try load($0) }
    }

    /// The app is the only writer of user preferences and new plans.
    func replace(with state: FocusShieldState?, now: () -> Date) throws {
        do {
            try coordinate { url in
                if let plan = state?.plan, let id = plan.selectionID {
                    let tokens = try profileTokens(id, beside: url)
                    try persist(state, at: url)
                    apply(plan.isWorking(at: now()) ? tokens : nil)
                } else {
                    try persist(state, at: url)
                    apply(state?.activeExceptions(at: now()))
                }
            }
        } catch {
            apply(nil)
            throw error
        }
    }

    func reconcile(_ name: String, now: () -> Date) throws {
        try coordinate { url in
            guard var state = try load(url), let plan = state.plan, plan.owns(name) else { return }
            let date = now()
            if let id = plan.selectionID {
                // A missing, damaged or expired profile must never borrow the global exceptions.
                if let tokens = try? profileTokens(id, beside: url), plan.work.contains(where: { $0.end > date }) {
                    apply(plan.isWorking(at: now()) ? tokens : nil)
                } else {
                    apply(nil)
                    state.plan = nil
                    try persist(state, at: url)
                }
                return
            }
            guard state.isEnabled, state.isConfigured else {
                apply(nil)
                state.plan = nil
                try persist(state, at: url)
                return
            }
            guard plan.isWorking(at: date) else {
                apply(nil)
                if !plan.work.contains(where: { $0.end > date }) {
                    state.plan = nil
                    try persist(state, at: url)
                }
                return
            }
            let original = state.exceptions
            do {
                try state.refresh(using: Self.refresh)
            } catch {
                apply(nil)
                try persist(FocusShieldState(isEnabled: false), at: url)
                return
            }
            if state.exceptions != original { try persist(state, at: url) }
            apply(state.activeExceptions(at: now()))
        }
    }

    /// Selection files live under the same backup-excluded lock as the active plan.
    func writeProfile(_ tokens: Set<ApplicationToken>) throws -> UUID {
        return try coordinate { url in
            let id = UUID()
            let file = profileFile(id, beside: url)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeTokens(FocusProfileExceptions(id: id, tokens: tokens), to: file)
            return id
        }
    }

    /// On cold launch, verify local opt-in without asking Managed Settings to refresh before authorization.
    func hasStoredProfile(_ id: UUID) -> Bool {
        do {
            try coordinate { url in
                let stored = try storedProfile(at: profileFile(id, beside: url))
                try stored.validate(for: id)
            }
            return true
        } catch { return false }
    }

    func readProfile(_ id: UUID) throws -> Set<ApplicationToken> {
        try coordinate { try profileTokens(id, beside: $0) }
    }

    func removeProfile(_ id: UUID) throws {
        try coordinate { try FileManager.default.removeItem(at: profileFile(id, beside: $0)) }
    }

    func revokeProfiles() throws {
        try coordinate { try FileManager.default.removeItem(at: $0.deletingLastPathComponent().appending(path: "profiles")) }
    }

    private func profileFile(_ id: UUID, beside url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: "profiles").appending(path: id.uuidString)
    }

    private func writeTokens(_ selection: FocusProfileExceptions<ApplicationToken>, to file: URL) throws {
        try PropertyListEncoder().encode(selection).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func storedProfile(at file: URL) throws -> FocusProfileExceptions<ApplicationToken> {
        try PropertyListDecoder().decode(FocusProfileExceptions<ApplicationToken>.self, from: Data(contentsOf: file))
    }

    private func profileTokens(_ id: UUID, beside url: URL) throws -> Set<ApplicationToken> {
        let file = profileFile(id, beside: url)
        let selection = try storedProfile(at: file)
        let updated = try selection.refreshed(for: id, using: Self.refresh)
        if updated.tokens != selection.tokens { try writeTokens(updated, to: file) }
        return updated.tokens
    }

    static func refresh(_ exceptions: Set<ApplicationToken>) throws -> Set<ApplicationToken> {
        var tokens = Array(exceptions)
        try ManagedSettingsStore.refresh(&tokens)
        return Set(tokens)
    }

    private func load(_ file: URL) throws -> FocusShieldState? {
        do {
            return try PropertyListDecoder().decode(FocusShieldState.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func persist(_ state: FocusShieldState?, at file: URL) throws {
        guard let state else {
            do { try FileManager.default.removeItem(at: file) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { return }
            return
        }
        try PropertyListEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func coordinate<T>(_ body: (URL) throws -> T) throws -> T {
        guard var directory else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        var error: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: directory.appending(path: "settings.plist"), options: [], error: &error) { url in
            result = Result { try body(url) }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }
}
