import Foundation
import TagwerkCore
import WidgetKit

/// One moment of the timeline of "Rat des Tages": the card of that calendar day.
struct AdviceTimelineEntry: TimelineEntry {
    let date: Date
    /// `nil` when the deck could not be read.
    let card: AdviceCard?
    /// Number of cards in the deck ("Karte 7 von 30").
    let count: Int
    /// The main switch from the app's settings.
    let isEnabled: Bool

    /// Whether the widget shows a card; otherwise it asks to switch the advice on.
    var shownCard: AdviceCard? { isEnabled ? card : nil }
}

/// Computes the card from the date alone (WR3a, fixed anchor), so the widget needs neither the app, nor a snapshot file, nor
/// the network, and uses none of the app's widget reloads. It reads only the main switch from the App Group; after a change
/// the app reloads this kind.
struct AdviceTimelineProvider: TimelineProvider {
    /// The card of the gallery and the placeholder.
    static let sampleCardNumber = 7

    func placeholder(in context: Context) -> AdviceTimelineEntry {
        let deck = AdviceDeck.shared(for: .current)
        return AdviceTimelineEntry(date: .now, card: deck.card(number: Self.sampleCardNumber), count: deck.count, isEnabled: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (AdviceTimelineEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now, deck: AdviceDeck.shared(for: .current), isEnabled: Self.isEnabled))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AdviceTimelineEntry>) -> Void) {
        let deck = AdviceDeck.shared(for: .current)
        let isEnabled = Self.isEnabled
        // Today and the next six midnights: the card changes at midnight without the app. After the last entry iOS asks again.
        let entries = AdviceRotation.timelineDates(from: .now, calendar: .widget).map { entry(at: $0, deck: deck, isEnabled: isEnabled) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private static var isEnabled: Bool { ControlState.live()?.isAdviceEnabled ?? true }

    private func entry(at date: Date, deck: AdviceDeck, isEnabled: Bool) -> AdviceTimelineEntry {
        let number = AdviceRotation.cardNumber(at: date, calendar: .widget, count: deck.count)
        return AdviceTimelineEntry(date: date, card: deck.card(number: number), count: deck.count, isEnabled: isEnabled)
    }
}
