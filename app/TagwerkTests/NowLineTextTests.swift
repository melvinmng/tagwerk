import Foundation
import SwiftUI
import Testing
import TagwerkCore
@testable import Tagwerk

struct NowLineTextTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    let german = Locale(identifier: "de_DE")
    let english = Locale(identifier: "en_US")

    @MainActor @Test func resizingKeepsTheOriginalScheduleRowOnlyOnTheSameDay() {
        let anchor = ListReadingAnchor<PlanDay>()
        let today = PlanDay(year: 2026, month: 12, day: 23)
        let next = PlanDay(year: 2026, month: 12, day: 24)
        anchor.record("seminar", on: today, at: .large, visible: true)
        anchor.record("lunch", on: today, at: .large, visible: true)
        anchor.record("seminar", on: today, at: .large, visible: false)
        anchor.record("later", on: today, at: .accessibility2, visible: true)
        #expect(anchor.take(on: today, from: .large) == AnyHashable("lunch"))
        #expect(anchor.take(on: today, from: .large) == nil)
        #expect(anchor.take(on: next, from: .accessibility2) == nil)
        anchor.record("lunch", on: today, at: .large, visible: true)
        anchor.record("lunch", on: today, at: .large, visible: false)
        #expect(anchor.take(on: today, from: .large) == nil)
    }

    @MainActor @Test func listAnchorKeepsDistinctIDsAndIgnoresAnotherFilter() {
        let anchor = ListReadingAnchor<String>()
        let id = UUID()
        anchor.record(id, on: "all", at: .small, visible: true)
        anchor.record(id.uuidString, on: "all", at: .small, visible: false)
        #expect(anchor.take(on: "all", from: .small) == AnyHashable(id))
        anchor.record(id, on: "local", at: .large, visible: true)
        #expect(anchor.take(on: "all", from: .large) == nil)
    }

    @Test func time_german_usesTwentyFourHours() {
        #expect(NowText.time(minutes: 14 * 60 + 32, calendar: calendar, locale: german) == "14:32")
    }

    @Test func time_english_usesTwelveHours() {
        let text = NowText.time(minutes: 14 * 60 + 32, calendar: calendar, locale: english)
        #expect(text.hasPrefix("2:32"))
        #expect(text.contains("PM"))
    }

    @Test func rowTitle_namesNowAndTime() {
        #expect(NowText.rowTitle(time: "14:32") == "Jetzt · 14:32")
    }

    @Test func accessibilityLabel_namesNowAndTime() {
        #expect(NowText.accessibilityLabel(time: "14:32") == "Jetzt, 14:32")
    }

    /// The time capsule of the "now" marker at 10:30 reads "Jetzt, 10:30" for VoiceOver (the clock of the UI test `NowMarkerUITests`).
    @Test func capsule_atHalfPastTen_isNamedForVoiceOver() {
        let time = NowText.time(minutes: 10 * 60 + 30, calendar: calendar, locale: german)
        #expect(time == "10:30")
        #expect(NowText.accessibilityLabel(time: time) == "Jetzt, 10:30")
    }

    @Test func runningDetail_inBothLanguages() {
        #expect(NowText.runningDetail(remainingMinutes: 28) == "läuft · noch 28 min")
        #expect(Localized.string("läuft · noch \(28) min", in: .english, bundle: .main) == "running · 28 min left")
    }

    @Test func runningAccessibility_pluralForms() {
        #expect(NowText.runningAccessibility(remainingMinutes: 28) == "läuft, noch 28 Minuten")
        #expect(NowText.runningAccessibility(remainingMinutes: 1) == "läuft, noch 1 Minute")
        #expect(Localized.string("läuft, noch \(28) Minuten", in: .english, bundle: .main) == "running, 28 minutes left")
        #expect(Localized.string("läuft, noch \(1) Minuten", in: .english, bundle: .main) == "running, 1 minute left")
    }
}
