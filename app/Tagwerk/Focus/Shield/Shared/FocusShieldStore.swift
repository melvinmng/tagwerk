import FamilyControls
import Foundation
import ManagedSettings

/// The app and its Device Activity extension share this one file and named store.
/// Coordinate the read, write and enforcement together. An in-flight callback must
/// not restore an old shield after the app has paused or stopped a session.
struct FocusShieldStore {
    let directory: URL?
    let apply: (FocusShieldState.Rule?) -> Void

    static func live() -> Self {
        let group = Bundle.main.object(forInfoDictionaryKey: "TagwerkAppGroup") as? String
        let root = group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        return Self(directory: root?.appending(path: "FocusShield", directoryHint: .isDirectory)) { rule in
            let settings = ManagedSettingsStore(named: .init("tagwerk.focus"))
            // Replace both dimensions of our named store. Never touch web rules
            // or loosen restrictions belonging to another Screen Time store.
            switch rule {
            case .allExcept(let exceptions):
                settings.shield.applications = nil
                settings.shield.applicationCategories = .all(except: exceptions)
            case .selected(let apps, let categories):
                settings.shield.applicationCategories = categories.isEmpty ? nil : .specific(categories)
                settings.shield.applications = apps.isEmpty ? nil : apps
            case nil:
                settings.clearAllSettings()
            }
        }
    }

    static func receive(_ name: String) {
        guard name.hasPrefix(FocusShieldPlan.prefix) else { return }
        let store = live()
        do {
            // Only the app requests permission and publishes verified plans.
            // A monitor may not have determined its own status yet.
            try store.reconcile(name, now: Date.init, revoked: AuthorizationCenter.shared.authorizationStatus == .denied)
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
                apply(state?.activeRule(at: now()))
            }
        } catch {
            apply(nil)
            throw error
        }
    }

    func reconcile(_ name: String, now: () -> Date, revoked: Bool = false) throws {
        try coordinate { url in
            guard var state = try load(url), let plan = state.plan, plan.owns(name) else { return }
            if revoked {
                apply(nil)
                try persist(FocusShieldState(isEnabled: false), at: url)
                return
            }
            let date = now()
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
            let original = state
            do {
                try state.refresh(apps: Self.refresh, categories: Self.refresh)
            } catch {
                apply(nil)
                try persist(FocusShieldState(isEnabled: false), at: url)
                return
            }
            if state != original { try persist(state, at: url) }
            apply(state.activeRule(at: now()))
        }
    }

    static func refresh(_ apps: Set<ApplicationToken>) throws -> Set<ApplicationToken> {
        var tokens = Array(apps)
        try ManagedSettingsStore.refresh(&tokens)
        return Set(tokens)
    }

    static func refresh(_ categories: Set<ActivityCategoryToken>) throws -> Set<ActivityCategoryToken> {
        var tokens = Array(categories)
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
