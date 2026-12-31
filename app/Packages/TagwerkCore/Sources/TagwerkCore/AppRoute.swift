import Foundation

/// Targets of `tagwerk://` links (widgets, shortcuts). Links only navigate; they never write data or start an
/// estimate, because any app or web page can open them (phase 4 design §5.5).
public enum AppRoute: String, Sendable, Hashable, CaseIterable {
    case planToday = "plan/today"
    /// "Planen" in the week view with the drawer "Ungeplant" open (widget "Ungeplant", #363).
    case planUnplanned = "plan/unplanned"
    case capture = "capture"
    case captureMeal = "capture/meal"
    case captureWorkout = "capture/workout"
    case review = "review"
    /// The shopping list (phase 5); without a chosen list the app shows its settings page instead.
    case shopping = "shopping"
    /// The morning start and the evening wrap-up (phase 7): "Planen" on today with the sheet above it.
    case routineStart = "routine/start"
    case routineEvening = "routine/evening"
    /// The guided weekly planning (#164).
    case routineWeek = "routine/week"
    /// A new brain-dump note with dictation running (Control Center control, #167).
    case notesDictate = "notes/dictate"
    /// The routine that fits the time of day: morning start or evening wrap-up (Control Center control, #167).
    case routineNow = "routine/now"

    /// The start sheet of a Bible Study session (the notification of the Bible Study reminder).
    case bibleStudyStart = "bible/start"

    /// The advice card of the day (widget "Rat des Tages", #364); with the advice switched off the settings page.
    case adviceToday = "advice/today"

    /// Fixed destination only. The app resolves permission and current due cards again.
    case recallStudy = "recall/study"

    /// The page "Freunde" in the tab "Aufgaben" (the UI tests open it with `-TagwerkUITestRoute friends`).
    case friends = "friends"

    /// The focus timer sheet (phase-end notifications and the Live Activity link `tagwerk://focus`).
    case focus = "focus"

    public static let scheme = "tagwerk"

    /// Parses `tagwerk://<host>/<path>`; query parameters are ignored on purpose.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        let path = url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        self.init(rawValue: path.isEmpty ? host : "\(host)/\(path)")
    }

    public var url: URL {
        URL(string: "\(Self.scheme)://\(rawValue)")!
    }
}
