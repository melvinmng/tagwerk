import Foundation
import SwiftUI
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct UndoCenterTests {
    /// The timers wait for this gate instead of the clock, so a test decides when "five seconds" are over.
    private let timerGate = Gate()
    private let spoken = SpokenLog()

    @MainActor final class SpokenLog { var lines: [String] = [] }

    private func makeCenter(timers: Bool = true) -> UndoCenter {
        let gate = timerGate, log = spoken
        return UndoCenter(now: testNow, sleep: { _ in await gate.wait() }, timersEnabled: { timers },
                          announce: { log.lines.append($0) })
    }

    private func notice(_ title: String, id: UUID = UUID(), actions: Counter = Counter(), expiries: Counter = Counter()) -> UndoCenter.Notice {
        var notice = UndoCenter.Notice(id: id, title: title, action: { actions.count += 1 })
        notice.onExpire = { expiries.count += 1 }
        return notice
    }

    @MainActor final class Counter { var count = 0 }

    @Test func deletionSpeaksAboutRestoringDataRatherThanReopeningATask() throws {
        let center = makeCenter(timers: false)
        center.showDeletion("2 Personen") {}
        let notice = try #require(center.notice)
        #expect(notice.actionHint.key == "Stellt die gelöschten Daten wieder her")
        #expect(notice.caption.key == "Gelöscht")
    }

    @Test func removedRowsReturnInOrderWithoutReplacingEdits() {
        let center = makeCenter(timers: false)
        let log = SpokenLog()
        log.lines = ["A", "B", "C", "D"]
        let rows = Binding(get: { log.lines }, set: { log.lines = $0 })
        center.removeRows(IndexSet([0, 2]), from: rows, title: "Test")
        #expect(log.lines == ["B", "D"])
        log.lines[0] = "Edited"
        center.perform()
        #expect(log.lines == ["A", "Edited", "C", "D"])
    }

    @Test func recipePhotoUndo_restoresTheOrderWithoutExceedingTen() {
        let center = makeCenter(timers: false)
        let log = SpokenLog()
        let pages = (1...10).map { "Page \($0)" }
        log.lines = pages
        let rows = Binding(get: { log.lines }, set: { log.lines = $0 })
        center.removeRows(IndexSet([0, 6, 9]), from: rows, limit: RecipePhotos.maximumCount, title: "Pages")
        #expect(log.lines.count == 7)
        center.perform()
        #expect(log.lines == pages)

        center.removeRows(IndexSet(integer: 9), from: rows, limit: RecipePhotos.maximumCount, title: "Page 10")
        log.lines.append("Replacement")
        center.perform()
        #expect(log.lines.count == 10 && log.lines.last == "Replacement")
    }

    @Test func show_replacesTheNoticeAndTheOlderTimerDoesNotCloseTheNewOne() async {
        let center = makeCenter()
        let firstExpiries = Counter(), secondExpiries = Counter()
        let first = notice("Eins", expiries: firstExpiries)
        let second = notice("Zwei", expiries: secondExpiries)
        center.show(first)
        center.show(second)
        #expect(center.notice?.id == second.id)
        // The replaced notice counts as expired once, at the moment it is replaced.
        #expect(firstExpiries.count == 1)
        timerGate.open()
        await awaitCondition("the timer of the second notice ended") { center.notice == nil }
        #expect(firstExpiries.count == 1)
        #expect(secondExpiries.count == 1)
    }

    @Test func expiry_closesTheNoticeAndCallsOnExpireOnce() async {
        let center = makeCenter()
        let expiries = Counter()
        center.show(notice("Eins", expiries: expiries))
        #expect(center.notice?.expiresAt == testNow().addingTimeInterval(5))
        timerGate.open()
        await awaitCondition("the notice expired") { center.notice == nil }
        #expect(expiries.count == 1)
    }

    @Test func perform_endsTheTimerClosesTheNoticeAndRunsTheActionOnce() async {
        let center = makeCenter()
        let actions = Counter(), expiries = Counter()
        center.show(notice("Eins", actions: actions, expiries: expiries))
        center.perform()
        #expect(center.notice == nil)
        #expect(actions.count == 1)
        center.perform()
        #expect(actions.count == 1)
        timerGate.open()
        for _ in 0..<50 { await Task.yield() }
        // The button replaces the expiry: the timer that was cancelled must not call it.
        #expect(expiries.count == 0)
    }

    @Test func dismiss_closesOnlyTheNoticeWithThatID() {
        let center = makeCenter()
        let shown = notice("Eins")
        center.show(shown)
        center.dismiss(UUID())
        #expect(center.notice?.id == shown.id)
        center.dismiss(shown.id)
        #expect(center.notice == nil)
    }

    @Test func withoutTimers_theNoticeStaysAndHasNoExpiry() async {
        let center = makeCenter(timers: false)
        let expiries = Counter()
        center.show(notice("Eins", expiries: expiries))
        #expect(center.notice?.expiresAt == nil)
        timerGate.open()
        for _ in 0..<50 { await Task.yield() }
        #expect(center.notice != nil)
        #expect(expiries.count == 0)
    }

    @Test func show_announcesOncePerNotice() {
        let center = makeCenter()
        center.show(notice("Bericht"))
        #expect(spoken.lines.count == 1)
        #expect(spoken.lines[0].contains("Bericht"))
        var custom = notice("Vergeben")
        custom.announcement = "Nummer 151 vergeben"
        center.show(custom)
        #expect(spoken.lines == [spoken.lines[0], "Nummer 151 vergeben"])
    }

    @Test func announcementsMatchTheAvailableAction() {
        let center = makeCenter(timers: false)
        var information = notice("Mia")
        information.caption = "Aktualisiert"
        information.showsAction = false
        center.show(information)
        #expect(spoken.lines == ["Aktualisiert: Mia"])

        var retry = notice("Liste")
        retry.caption = "Speichern fehlgeschlagen"
        retry.actionTitle = "Erneut versuchen"
        center.show(retry)
        #expect(spoken.lines.last == "Speichern fehlgeschlagen: Liste. Erneut versuchen")

        center.showDeletion("Brot") {}
        #expect(spoken.lines.last == "Gelöscht: Brot. Rückgängig verfügbar.")
    }

    @Test func hosts_theNewestIsOnTop_andTheyLeaveInAnyOrder() {
        let center = makeCenter()
        let tab = UUID(), sheet = UUID(), inner = UUID()
        center.register(host: tab)
        #expect(center.topHost == tab)
        center.register(host: sheet)
        center.register(host: inner)
        #expect(center.topHost == inner)
        // The middle one leaves first: the top one stays.
        center.unregister(host: sheet)
        #expect(center.topHost == inner)
        center.unregister(host: inner)
        #expect(center.topHost == tab)
        center.unregister(host: tab)
        #expect(center.topHost == nil)
    }

    @Test func register_twiceKeepsOneEntryAndMovesItOnTop() {
        let center = makeCenter()
        let tab = UUID(), sheet = UUID()
        center.register(host: tab)
        center.register(host: sheet)
        center.register(host: tab)
        #expect(center.hosts == [sheet, tab])
    }
}
