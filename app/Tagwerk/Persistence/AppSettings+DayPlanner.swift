import Foundation
import TagwerkCore

/// What the "Tagesplaner" settings page stores, as one JSON value in `AppSettings.dayPlannerSettingsData`: the rules of the
/// planner, a default rating per list and the switch of the optional AI rating (design §4.3, §11). Missing fields take their
/// defaults and unknown fields are ignored, so data written by another version stays readable.
struct DayPlannerSettings: Codable, Equatable {
    var rules: DayPlannerRules
    /// Default rating of the tasks of a list, by `TaskContainer.id` (DT2b). A list without an entry has no default.
    var loadDefaults: [String: CognitiveLoad]
    /// "Fehlenden Anspruch von der KI schätzen lassen" (DT11a): off by default.
    var aiRatingEnabled: Bool

    init(rules: DayPlannerRules = .standard, loadDefaults: [String: CognitiveLoad] = [:], aiRatingEnabled: Bool = false) {
        self.rules = rules
        self.loadDefaults = loadDefaults
        self.aiRatingEnabled = aiRatingEnabled
    }

    private enum CodingKeys: String, CodingKey { case rules, loadDefaults, aiRatingEnabled }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent(DayPlannerRules.self, forKey: .rules) ?? .standard
        // Read as text, so a level this version does not know drops only its own entry and not all list defaults.
        let raw = try container.decodeIfPresent([String: String].self, forKey: .loadDefaults) ?? [:]
        loadDefaults = raw.compactMapValues(CognitiveLoad.init(rawValue:))
        aiRatingEnabled = try container.decodeIfPresent(Bool.self, forKey: .aiRatingEnabled) ?? false
    }

    /// Encodes with sorted keys, so equal settings always give equal bytes (a backup of unchanged settings stays identical).
    var encoded: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// The JSON of the standard settings, for a backup that should restore the defaults.
    static var standardData: Data? { DayPlannerSettings().encoded }
}

extension AppSettings {
    /// All planner settings. Damaged or missing data reads as the standard settings.
    var dayPlannerSettings: DayPlannerSettings {
        get { dayPlannerSettingsData.flatMap { try? JSONDecoder().decode(DayPlannerSettings.self, from: $0) } ?? DayPlannerSettings() }
        set { dayPlannerSettingsData = newValue.encoded }
    }

    var dayPlannerRules: DayPlannerRules {
        get { dayPlannerSettings.rules }
        set {
            var current = dayPlannerSettings
            current.rules = newValue
            dayPlannerSettings = current
        }
    }

    /// The default rating per list, by `TaskContainer.id`.
    var loadDefaults: [String: CognitiveLoad] { dayPlannerSettings.loadDefaults }

    func loadDefault(forContainer containerID: String) -> CognitiveLoad? { loadDefaults[containerID] }

    /// Sets the default rating of a list; `nil` removes it ("Keine Angabe").
    func setLoadDefault(_ level: CognitiveLoad?, forContainer containerID: String) {
        var current = dayPlannerSettings
        current.loadDefaults[containerID] = level
        dayPlannerSettings = current
    }

    /// Whether the optional AI rating of missing values is switched on (design §10.2).
    var aiLoadRatingEnabled: Bool {
        get { dayPlannerSettings.aiRatingEnabled }
        set {
            var current = dayPlannerSettings
            current.aiRatingEnabled = newValue
            dayPlannerSettings = current
        }
    }
}
