import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct AdviceModelTests {
    final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    final class Counter {
        var value = 0
    }

    let container: ModelContainer
    let settings: AppSettings
    let calendar = testCalendar()
    let clock: Clock
    let deck = AdviceDeck.shared(for: .de)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        clock = Clock(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9))!)
    }

    private func makeModel(controlState: ControlState? = nil, reload: @escaping () -> Void = {}) -> AdviceModel {
        AdviceModel(settings: settings, deck: deck, calendar: calendar, now: { clock.now }, controlState: controlState, reloadWidget: reload)
    }

    private func makeControlState() -> ControlState {
        let suite = "test.advice.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return ControlState(defaults: defaults)
    }

    private func advance(days: Int, hour: Int = 9) {
        let start = calendar.startOfDay(for: clock.now)
        let day = calendar.date(byAdding: .day, value: days, to: start)!
        clock.now = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    // MARK: The card of the day

    @Test func todayCard_onTheAnchorDay_isCardOne() {
        #expect(makeModel().todayCard?.number == 1)
    }

    @Test func todayCard_followsTheClock_andWrapsAfterTheLastCard() {
        let model = makeModel()
        advance(days: 1)
        #expect(model.todayCard?.number == 2)
        advance(days: deck.count - 2)
        #expect(model.todayCard?.number == deck.count)
        advance(days: 1)
        #expect(model.todayCard?.number == 1)
    }

    @Test func todayCard_isNilWhenTheAdviceIsOff_orTheDeckIsEmpty() {
        let model = makeModel()
        settings.adviceEnabled = false
        #expect(model.todayCard == nil)
        settings.adviceEnabled = true
        let empty = AdviceModel(settings: settings, deck: .empty, calendar: calendar, now: { clock.now })
        #expect(empty.todayCard == nil)
        #expect(!empty.showsMorningSection && !empty.showsPlanRow)
    }

    @Test func currentCard_ignoresTheSwitchSoTheListCanMarkIt() {
        let model = makeModel()
        settings.adviceEnabled = false
        #expect(model.currentCard?.number == 1)
    }

    // MARK: Switches

    @Test func theMainSwitch_turnsBothPlacesOff() {
        let model = makeModel()
        #expect(model.showsMorningSection && model.showsPlanRow)
        settings.adviceEnabled = false
        #expect(!model.showsMorningSection && !model.showsPlanRow)
    }

    @Test func thePlaceSwitches_actOnTheirPlaceOnly() {
        let model = makeModel()
        settings.adviceShowsInMorning = false
        #expect(!model.showsMorningSection && model.showsPlanRow)
        settings.adviceShowsInMorning = true
        settings.adviceShowsInPlan = false
        #expect(model.showsMorningSection && !model.showsPlanRow)
    }

    // MARK: Hidden and seen today

    @Test func dismissingTheRow_holdsForTheRestOfTheDayOnly() {
        let model = makeModel()
        model.dismissRowToday()
        #expect(!model.showsPlanRow)
        #expect(model.showsMorningSection, "the row of \"Planen\" is the only thing that goes away")
        advance(days: 0, hour: 23)
        #expect(!model.showsPlanRow)
        advance(days: 1)
        #expect(model.showsPlanRow)
    }

    @Test func seen_isSetByMarkSeenOnly_andHoldsForTheDay() {
        let model = makeModel()
        #expect(!model.isSeenToday)
        model.markSeen()
        #expect(model.isSeenToday)
        advance(days: 1)
        #expect(!model.isSeenToday)
    }

    @Test func revision_countsEveryChangeOfTheDayValues() {
        let model = makeModel()
        let before = model.revision
        model.dismissRowToday()
        model.markSeen()
        #expect(model.revision == before + 2)
    }

    // MARK: Texts

    @Test func rowSubtitle_namesTheCard_thenSaysSeen() {
        let model = makeModel()
        advance(days: 6)
        #expect(model.rowSubtitle == "Rat des Tages · Karte 7 von \(deck.count)")
        model.markSeen()
        #expect(model.rowSubtitle == "Rat des Tages · angesehen")
    }

    @Test func positionAndPartText() throws {
        let model = makeModel()
        let card = try #require(deck.card(number: 7))
        #expect(model.positionText(card) == "7 / \(deck.count)")
        #expect(model.partText(card) == "Teil 2 · Sechs Wege, sympathisch zu wirken")
    }

    // MARK: Widget switch

    @Test func syncWidgetSwitch_reloadsOncePerChange_neverForTheSameValue() {
        let reloads = Counter()
        let state = makeControlState()
        let model = makeModel(controlState: state) { reloads.value += 1 }
        model.syncWidgetSwitch()
        #expect(reloads.value == 1, "the first write stores the value")
        model.syncWidgetSwitch()
        #expect(reloads.value == 1)
        settings.adviceEnabled = false
        model.syncWidgetSwitch()
        #expect(reloads.value == 2)
        #expect(!state.isAdviceEnabled)
        model.syncWidgetSwitch()
        #expect(reloads.value == 2)
    }

    @Test func syncWidgetSwitch_withoutAGroup_doesNothing() {
        let reloads = Counter()
        let model = makeModel(controlState: nil) { reloads.value += 1 }
        model.syncWidgetSwitch()
        #expect(reloads.value == 0)
    }

    @Test func openingTheCard_callsTheOpener() {
        let opened = Counter()
        let model = AdviceModel(settings: settings, deck: deck, calendar: calendar, now: { clock.now }, openSheet: { opened.value += 1 })
        model.open()
        #expect(opened.value == 1)
    }
}
