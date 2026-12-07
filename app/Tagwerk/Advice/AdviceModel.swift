import Foundation
import Observation
import TagwerkCore

/// The daily advice (#364): which card belongs to today, where it shows up and whether the day's card was seen or hidden.
/// The card follows from the calendar day alone (`AdviceRotation`); nothing here is stored except the two day keys and the
/// three switches in `AppSettings`.
@MainActor
@Observable
final class AdviceModel {
    let settings: AppSettings
    let deck: AdviceDeck
    let calendar: Calendar
    /// Bumped by every change of a day value, so views that read this model follow.
    private(set) var revision = 0

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let controlState: ControlState?
    @ObservationIgnored private let reloadWidget: () -> Void
    @ObservationIgnored private let openSheet: () -> Void
    @ObservationIgnored private let pinnedCardNumber: Int?

    /// `controlState` is the App Group the widget reads (`nil` in tests and without the group); `reloadWidget` asks WidgetKit to
    /// reload the timeline of the advice widget; `openSheet` shows the card sheet over the tabs; `pinnedCardNumber` replaces the
    /// card of the rotation (UI tests only).
    init(settings: AppSettings, deck: AdviceDeck, calendar: Calendar = .tagwerk, now: @escaping () -> Date = { UITestMode.now() },
         controlState: ControlState? = nil, reloadWidget: @escaping () -> Void = {}, openSheet: @escaping () -> Void = {},
         pinnedCardNumber: Int? = UITestMode.adviceCardOverride) {
        self.settings = settings
        self.deck = deck
        self.calendar = calendar
        self.now = now
        self.controlState = controlState
        self.reloadWidget = reloadWidget
        self.openSheet = openSheet
        self.pinnedCardNumber = pinnedCardNumber
    }

    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    var isEnabled: Bool { settings.adviceEnabled }

    /// The card of today by the rotation, whatever the switches say (the list of all cards marks it). A card pinned for the UI
    /// tests (`-TagwerkUITestAdviceCard`) takes the place of the rotation.
    var currentCard: AdviceCard? {
        deck.card(number: pinnedCardNumber ?? AdviceRotation.cardNumber(on: today, count: deck.count))
    }

    /// The card that is shown today; `nil` while the advice is switched off or the deck could not be loaded.
    var todayCard: AdviceCard? {
        isEnabled ? currentCard : nil
    }

    /// The section "Rat des Tages" in the morning sheet.
    var showsMorningSection: Bool {
        todayCard != nil && settings.adviceShowsInMorning
    }

    /// The row in "Planen": on while the place switch is on and the row was not hidden for today.
    var showsPlanRow: Bool {
        _ = revision
        return todayCard != nil && settings.adviceShowsInPlan && settings.adviceRowDismissedDayKey != today.dayKey
    }

    var isSeenToday: Bool {
        _ = revision
        return settings.adviceSeenDayKey == today.dayKey
    }

    /// The "×" of the row: it stays away for the rest of today.
    func dismissRowToday() {
        settings.adviceRowDismissedDayKey = today.dayKey
        revision += 1
    }

    /// Only the tap on "Antwort zeigen" of today's card calls this, never opening a link or a sheet.
    func markSeen() {
        settings.adviceSeenDayKey = today.dayKey
        revision += 1
    }

    func open() { openSheet() }

    // MARK: Texts

    /// "Rat des Tages · Karte 7 von 30", or "Rat des Tages · angesehen" after the answer was shown.
    var rowSubtitle: String {
        if isSeenToday { return String(localized: "Rat des Tages · angesehen") }
        let number = currentCard?.number ?? 0
        let count = deck.count
        return String(localized: "Rat des Tages · Karte \(number) von \(count)")
    }

    /// "7 / 30": a count of numerals, the same in every language.
    func positionText(_ card: AdviceCard) -> String {
        "\(card.number) / \(deck.count)"
    }

    /// "Teil 2 · Sechs Wege, sympathisch zu wirken".
    func partText(_ card: AdviceCard) -> String {
        guard let part = deck.part(of: card) else { return "" }
        return Self.partTitle(part)
    }

    static func partTitle(_ part: AdvicePart) -> String {
        let number = part.number
        let name = part.name
        return String(localized: "Teil \(number) · \(name)")
    }

    // MARK: Widget

    /// Hands the main switch to the widget through the App Group and reloads its timeline when the value changed. The widget
    /// has no access to the app's database; it follows only this one value.
    func syncWidgetSwitch() {
        guard let controlState else { return }
        if controlState.writeAdviceEnabled(isEnabled) { reloadWidget() }
    }
}
