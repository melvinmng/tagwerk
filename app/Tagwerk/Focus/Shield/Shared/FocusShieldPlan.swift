import Foundation
import ManagedSettings

/// A random revision distinguishes callbacks from an earlier plan, even when a
/// session was only paused. No task, calendar or account identifiers leave the app.
struct FocusShieldPlan: Codable, Equatable, Sendable {
    static let prefix = "tagwerk.focus."
    let revision: UUID
    let work: [DateInterval]

    init(work: [DateInterval]) {
        revision = UUID()
        self.work = work
    }

    func name(at index: Int) -> String { "\(Self.prefix)\(revision.uuidString).\(index)" }

    func owns(_ name: String) -> Bool { work.indices.contains { self.name(at: $0) == name } }

    func isWorking(at date: Date) -> Bool {
        work.contains { $0.start <= date && date < $0.end }
    }

    /// Device Activity requires a 15-minute interval. For shorter work, keep
    /// the real end and request an end warning at the real start. Earlier callbacks
    /// only reconcile the plan at the current time, so they cannot start work early.
    struct Window: Equatable {
        let start: Date
        let end: Date
        let warningSeconds: Int?

        init(_ work: DateInterval) {
            let from = Date(timeIntervalSince1970: work.start.timeIntervalSince1970.rounded(.up))
            end = Date(timeIntervalSince1970: work.end.timeIntervalSince1970.rounded(.up))
            start = min(from, end.addingTimeInterval(-15 * 60))
            warningSeconds = from > start && from < end ? Int(end.timeIntervalSince(from)) : nil
        }
    }
}

enum FocusShieldMode: String, Codable, Identifiable {
    case allExcept, selected
    var id: Self { self }

    static let maximumApps = 50
    static let maximumCategories = 50

    func accepts(apps: Int, categories: Int, websites: Int) -> Bool {
        guard websites == 0, (0...Self.maximumApps).contains(apps),
              (0...Self.maximumCategories).contains(categories) else { return false }
        switch self {
        case .allExcept: return apps > 0 && categories == 0
        case .selected: return apps > 0 || categories > 0
        }
    }
}

typealias FocusShieldState = FocusShieldSettings<ApplicationToken, ActivityCategoryToken>

/// Preferences are local to this installation. A missing file opts into setup,
/// never into imposing a restriction. The extension enforces the same rule.
struct FocusShieldSettings<App: Codable & Hashable, Category: Codable & Hashable>: Codable, Equatable {
    enum Rule: Equatable {
        case allExcept(Set<App>)
        case selected(apps: Set<App>, categories: Set<Category>)
    }

    private(set) var isEnabled: Bool
    private(set) var mode: FocusShieldMode = .allExcept
    private(set) var exceptions: Set<App> = []
    private(set) var confirmedWithoutExceptions = false
    private(set) var blockedApps: Set<App> = []
    private(set) var blockedCategories: Set<Category> = []
    var plan: FocusShieldPlan?

    init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Legacy plans only contained exceptions. Never interpret a partial
        // new-format record as permission to shield all apps.
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        exceptions = try values.decode(Set<App>.self, forKey: .exceptions)
        confirmedWithoutExceptions = try values.decodeIfPresent(Bool.self, forKey: .confirmedWithoutExceptions) ?? false
        plan = try values.decodeIfPresent(FocusShieldPlan.self, forKey: .plan)
        if values.contains(.mode) || values.contains(.blockedApps) || values.contains(.blockedCategories) {
            mode = try values.decode(FocusShieldMode.self, forKey: .mode)
            blockedApps = try values.decode(Set<App>.self, forKey: .blockedApps)
            blockedCategories = try values.decode(Set<Category>.self, forKey: .blockedCategories)
        }
        guard exceptions.count <= FocusShieldMode.maximumApps,
              blockedApps.count <= FocusShieldMode.maximumApps,
              blockedCategories.count <= FocusShieldMode.maximumCategories else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    var isConfigured: Bool {
        switch mode {
        case .allExcept: !exceptions.isEmpty || confirmedWithoutExceptions
        case .selected: !blockedApps.isEmpty || !blockedCategories.isEmpty
        }
    }

    mutating func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if !enabled { plan = nil }
    }

    /// The mode and its selection change together, only after confirmation.
    mutating func select(_ newMode: FocusShieldMode, apps: Set<App>, categories: Set<Category>, websites: Int) -> Bool {
        guard newMode.accepts(apps: apps.count, categories: categories.count, websites: websites) else { return false }
        switch newMode {
        case .allExcept:
            exceptions = apps
            confirmedWithoutExceptions = false
        case .selected:
            blockedApps = apps
            blockedCategories = categories
        }
        mode = newMode
        return true
    }

    mutating func confirmWithoutExceptions() {
        guard exceptions.isEmpty else { return }
        mode = .allExcept
        confirmedWithoutExceptions = true
    }

    /// Refresh both saved choices atomically. Dropping one exception could block an extra app.
    mutating func refresh(apps: (Set<App>) throws -> Set<App>, categories: (Set<Category>) throws -> Set<Category>) throws {
        let allowed = try exceptions.isEmpty ? [] : apps(exceptions)
        let blocked = try blockedApps.isEmpty ? [] : apps(blockedApps)
        let groups = try blockedCategories.isEmpty ? [] : categories(blockedCategories)
        guard allowed.count == exceptions.count, blocked.count == blockedApps.count,
              groups.count == blockedCategories.count else { throw CocoaError(.fileReadCorruptFile) }
        exceptions = allowed
        blockedApps = blocked
        blockedCategories = groups
    }

    func activeRule(at date: Date) -> Rule? {
        guard isEnabled, isConfigured, plan?.isWorking(at: date) == true else { return nil }
        switch mode {
        case .allExcept: return .allExcept(exceptions)
        case .selected: return .selected(apps: blockedApps, categories: blockedCategories)
        }
    }
}
