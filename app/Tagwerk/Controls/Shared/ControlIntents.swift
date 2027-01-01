import AppIntents
import Foundation
import TagwerkCore

/// What a control asks the app to do. Plain data, so the app side can be tested without the system.
enum ControlAction: Equatable, Sendable {
    case logWater(milliliters: Int)
    case checkHabit(id: UUID)
    case setFocus(Bool)
    case setFocusProfile(id: UUID, enabled: Bool)
    /// Shows a screen of the app. Navigates only; never writes anything (like a `tagwerk://` link).
    case open(AppRoute)
}

/// Connects the controls to the app. Only the app sets the handler, at launch (`TagwerkApp.init`), because the system
/// may start the app in the background just to run the intent and `RootView` never appears then. These are Live
/// Activity intents, which run in the app's process; in the widget extension the handler stays `nil`.
@MainActor
enum ControlActionBridge {
    static var handler: (@MainActor (ControlAction) async throws -> Void)?
}

/// "+250 ml" of the water control. Adding twice records twice, on purpose.
struct ControlLogWaterIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wasser erfassen"
    static let isDiscoverable = false

    @Parameter(title: "Menge", default: 250, inclusiveRange: (50, 1000))
    var milliliters: Int

    init() {}

    init(milliliters: Int) {
        self.milliliters = milliliters
    }

    func perform() async throws -> some IntentResult {
        try await ControlActionBridge.handler?(.logWater(milliliters: milliliters))
        return .result()
    }
}

/// The habit control: checks the chosen habit off for today; a second tap changes nothing. Without a chosen habit (the
/// control asks for one when it is added, but the list may have been empty) a tap does nothing.
struct ControlCheckHabitIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Gewohnheit abhaken"
    static let isDiscoverable = false

    @Parameter(title: "Gewohnheit")
    var habit: HabitEntity?

    init() {}

    init(habit: HabitEntity?) {
        self.habit = habit
    }

    func perform() async throws -> some IntentResult {
        if let habit { try await ControlActionBridge.handler?(.checkHabit(id: habit.id)) }
        return .result()
    }
}

/// The focus toggle: starts a free session or ends the running one.
struct ControlSetFocusIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Fokus"
    static let isDiscoverable = false

    @Parameter(title: "Läuft")
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        try await ControlActionBridge.handler?(.setFocus(value))
        return .result()
    }
}

/// An unconfigured control does nothing. Only a public profile identity crosses the process boundary.
struct ControlSetProfileIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Fokusprofil"
    static let isDiscoverable = false

    @Parameter(title: "Vorausgewählt")
    var value: Bool

    @Parameter(title: "Fokusprofil")
    var profileID: String?

    init() {}

    init(id: UUID?) {
        profileID = id?.uuidString
    }

    func perform() async throws -> some IntentResult {
        if let profileID, let id = UUID(uuidString: profileID) {
            try await ControlActionBridge.handler?(.setFocusProfile(id: id, enabled: value))
        }
        return .result()
    }
}

/// The opening controls ("Erfassen", "Tagesroutine", "Einkaufsliste", "Notiz diktieren"). A control cannot open the app
/// through `OpenURLIntent` with the private `tagwerk://` scheme (#167 device test: the tap did nothing), so these controls
/// run an App Intent that asks the system to bring the app to the foreground (`supportedModes`). `perform()` then runs in
/// the app's process and hands the route to the router; the app navigates as it does for a link.
struct ControlOpenIntent: AppIntent {
    static let title: LocalizedStringResource = "Tagwerk öffnen"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    /// The only screens a control may open. Everything else is ignored, so a crafted parameter cannot reach other routes.
    static let allowedRoutes: [AppRoute] = [.capture, .routineNow, .shopping, .notesDictate]

    /// `AppRoute.rawValue`, because an `AppRoute` is no `AppEnum` and the intent is not offered to Shortcuts.
    @Parameter(title: "Ziel")
    var route: String

    init() {}

    init(route: AppRoute) {
        self.route = route.rawValue
    }

    func perform() async throws -> some IntentResult {
        if let route = AppRoute(rawValue: route), Self.allowedRoutes.contains(route) {
            try await ControlActionBridge.handler?(.open(route))
        }
        return .result()
    }
}
