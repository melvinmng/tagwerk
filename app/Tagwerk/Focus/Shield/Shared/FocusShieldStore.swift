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
                try persist(state, at: url)
                apply(state.flatMap { $0.plan?.isWorking(at: now()) == true ? $0.exceptions : nil })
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
            guard plan.isWorking(at: date) else {
                apply(nil)
                if !plan.work.contains(where: { $0.end > date }) {
                    state.plan = nil
                    try persist(state, at: url)
                }
                return
            }
            let refreshed = try Self.refresh(state.exceptions)
            if refreshed != state.exceptions {
                state.exceptions = refreshed
                try persist(state, at: url)
            }
            apply(plan.isWorking(at: now()) ? state.exceptions : nil)
        }
    }

    /// Never lose an exception silently. Invalid tokens must not turn a partial
    /// restriction into a complete one.
    static func refresh(_ exceptions: Set<ApplicationToken>) throws -> Set<ApplicationToken> {
        guard !exceptions.isEmpty else { return [] }
        var tokens = Array(exceptions)
        try ManagedSettingsStore.refresh(&tokens)
        let updated = Set(tokens)
        guard updated.count == exceptions.count else { throw CocoaError(.fileReadCorruptFile) }
        return updated
    }

    private func load(_ file: URL) throws -> FocusShieldState? {
        do {
            let state = try PropertyListDecoder().decode(FocusShieldState.self, from: Data(contentsOf: file))
            guard state.exceptions.count <= FocusShieldState.maximumExceptions else { throw CocoaError(.fileReadCorruptFile) }
            return state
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
