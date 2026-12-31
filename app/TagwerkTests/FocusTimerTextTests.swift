import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct FocusTimerTextTests {
    @Test func clock_formatsMinutesAndHours() {
        #expect(FocusTimerText.clock(0) == "00:00")
        #expect(FocusTimerText.clock(25 * 60) == "25:00")
        #expect(FocusTimerText.clock(24 * 60 + 5) == "24:05")
        #expect(FocusTimerText.clock(3600 + 65) == "1:01:05")
        #expect(FocusTimerText.clock(-5) == "00:00")
    }

    @Test func roundText_onlyWithPomodoro() {
        let pomodoro = FocusTimerSettings()
        #expect(FocusTimerText.roundText(phase: .work(round: 2), settings: pomodoro) == "Runde 2 von 4")
        #expect(FocusTimerText.roundText(phase: .longBreak, settings: pomodoro) == "Runde 4 von 4")
        #expect(FocusTimerText.roundText(phase: .finished, settings: pomodoro) == nil)
        #expect(FocusTimerText.roundText(phase: .work(round: 1), settings: FocusTimerSettings(isPomodoro: false)) == nil)
    }

    @Test func collectionSummary_germanTexts() {
        #expect(FocusTimerText.collectionSummary(FocusReward.summary(of: [])) == "Noch leer")
        #expect(FocusTimerText.collectionSummary(FocusReward.summary(of: [.completed(.one)])) == "1 Baustein")
        #expect(FocusTimerText.collectionSummary(FocusReward.summary(of: Array(repeating: FocusRewardPiece.completed(.two), count: 7))) == "7 Bausteine")
        let mixed: [FocusRewardPiece] = Array(repeating: .completed(.two), count: 5) + [.endedEarly(.one), .endedEarly(.three)]
        #expect(FocusTimerText.collectionSummary(FocusReward.summary(of: mixed)) == "7 Bausteine · 2 vorzeitig beendet")
        #expect(FocusTimerText.focusedText(seconds: 42 * 60 + 10) == "42 min Fokus")
    }

    @Test func columnHeightFitsTheTallestDayWithoutStretchingShortWeeks() {
        let short = FocusBrick(piece: .endedEarly(.one), focusedMinutes: 1)
        let long = FocusBrick(piece: .completed(.five), focusedMinutes: 90)
        #expect(FocusCollectionList.columnHeight(days: [[], [short], []], maximum: 210) == 52)
        #expect(FocusCollectionList.columnHeight(days: [[long, long], [short]], maximum: 150) == 98)
        #expect(FocusCollectionList.columnHeight(days: [Array(repeating: long, count: 8)], maximum: 150) == 150)
        #expect(FocusCollectionList.columnHeight(days: [[long, short, long]], maximum: 210) == 108)
    }

    @Test func weekHeader_showsTheStartAndTheFocusTime() {
        let start = Calendar.tagwerk.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        #expect(FocusTimerText.weekHeader(start: start, focusedMinutes: 275) == "Woche ab 16. Nov. · 4 h 35 min Fokus")
        #expect(FocusTimerText.weekHeader(start: start, focusedMinutes: 40) == "Woche ab 16. Nov. · 40 min Fokus")
    }

    @Test func weekdayNames_followTheCalendarsWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.firstWeekday = 2
        let names = FocusTimerText.weekdayNames(calendar: calendar)
        #expect(names.short.first == "Mo" && names.short.last == "So")
        #expect(names.long.first == "Montag" && names.long.last == "Sonntag")
    }

    @Test func dayAccessibility_countsBricksMinutesAndEarlyEnds() {
        let bricks = [FocusBrick(piece: .completed(.three), focusedMinutes: 25), FocusBrick(piece: .endedEarly(.three), focusedMinutes: 25)]
        #expect(FocusTimerText.dayAccessibility(weekday: "Montag", bricks: bricks) == "Montag: 2 Bausteine, 50 Minuten Fokus, 1 vorzeitig beendet")
        #expect(FocusTimerText.dayAccessibility(weekday: "Dienstag", bricks: []) == "Dienstag: keine Bausteine")
    }

    @Test func dayAccessibility_keepsPartialMinutesUntilTheDayIsSummed() throws {
        let end = Date(timeIntervalSinceReferenceDate: 0)
        let week = try #require(FocusCollection.weeks(sessions: [
            (end, .completed(.one), 100), (end, .endedEarly(.one), 100),
        ], calendar: .tagwerk).first)
        let bricks = try #require(week.days.first { !$0.isEmpty })
        #expect(FocusTimerText.dayAccessibility(weekday: "Montag", bricks: bricks)
                == "Montag: 2 Bausteine, 3 Minuten Fokus, 1 vorzeitig beendet")
    }

    @Test func sessionDetail_showsTheSavedTitleAndFocusTimeExcludingBreaks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 14))!
        let end = start.addingTimeInterval(5 * 60)
        let task = FocusBrick(session: (start, end, "Bericht schreiben", .endedEarly(.one), 100))
        #expect(FocusTimerText.sessionTitle(task) == "Bericht schreiben")
        #expect(FocusTimerText.sessionDetail(task, calendar: calendar, locale: Locale(identifier: "de_DE"))
                == "14:00–14:05 · 1 Minute und 40 Sekunden Fokus · Vorzeitig beendet")

        let free = FocusBrick(session: (start, end, " \n ", .completed(.one), 300))
        #expect(FocusTimerText.sessionTitle(free) == "Freier Fokus")
        #expect(FocusTimerText.sessionDetail(free, calendar: calendar, locale: Locale(identifier: "de_DE"))
                == "14:00–14:05 · 5 Minuten Fokus")
        #expect(Localized.string("Freier Fokus", in: .english, bundle: .main) == "Free focus")
    }

    @Test func search_findsFreeFocusAndShowsTheSessionDateAndExactDuration() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 14)))
        let end = start.addingTimeInterval(300)
        let weeks = FocusCollection.weeks(sessionDetails: [
            (start, end, " \n ", .endedEarly(.one), 100),
            (start, end, "Report", .completed(.one), 300),
        ], calendar: calendar)
        let results = try #require(FocusCollection.search(in: weeks, query: "freier", title: FocusTimerText.sessionTitle))
        #expect(results.count == 1)
        let session = try #require(results.first)
        let locale = Locale(identifier: "de_DE")
        let detail = FocusTimerText.sessionDetail(session, calendar: calendar, locale: locale, showDate: true)
        #expect(detail.contains("2026"))
        #expect(detail.hasSuffix("14:00–14:05 · 1 Minute und 40 Sekunden Fokus · Vorzeitig beendet"))
        #expect(Localized.string("Aufgabentitel suchen", in: .english, bundle: .main) == "Search task titles")
        #expect(Localized.string("Insgesamt \("3 min") Fokus", in: .english, bundle: .main) == "Total focus time: 3 min")
    }

    @Test func sessionDetail_distinguishesTheTwoOccurrencesOfTheRepeatedHour() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let start = try #require(utc.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 0, minute: 50)))
        let end = start.addingTimeInterval(20 * 60)
        let session = FocusBrick(session: (start, end, "", .completed(.two), 1200))
        let details = FocusTimerText.sessionDetail(session, calendar: berlin, locale: Locale(identifier: "en_GB"))
        #expect(details.contains("02:50") && details.contains("02:10"))
        #expect(details.contains(#/\+0?2/#) && details.contains(#/\+0?1/#))
    }

    @Test func endsAt_inBothLanguages() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let end = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 14, minute: 51))!
        #expect(FocusTimerText.endsAt(end, calendar: calendar, locale: Locale(identifier: "de_DE")) == "bis 14:51")
        #expect(FocusTimerText.endsAt(nil, calendar: calendar) == nil)
        let english = Localized.string("bis \("2:51 PM")", in: .english, bundle: .main)
        #expect(english == "until 2:51 PM")
        #expect(FocusTimerText.endsAt(end, calendar: calendar, locale: Locale(identifier: "en_US"))?.contains("2:51") == true)
    }

    @Test func phaseLine_namesPhaseAndRound() {
        let pomodoro = FocusTimerSettings()
        #expect(FocusTimerText.phaseLine(phase: .work(round: 1), settings: pomodoro) == "Fokus · Runde 1 von 4")
        #expect(FocusTimerText.phaseLine(phase: .shortBreak(round: 2), settings: pomodoro) == "Kurze Pause · Runde 2 von 4")
        #expect(FocusTimerText.phaseLine(phase: .work(round: 1), settings: FocusTimerSettings(isPomodoro: false)) == "Fokus")
    }

    @Test func stopMessage_withAndWithoutTitle() {
        #expect(FocusTimerText.stopMessage(focusedSeconds: 18 * 60 + 40, title: "Bericht schreiben")
                == "18 min bleiben als Fokuszeit für „Bericht schreiben“ gespeichert.")
        #expect(FocusTimerText.stopMessage(focusedSeconds: 18 * 60, title: "") == "18 min bleiben als Fokuszeit gespeichert.")
        #expect(Localized.string("\(18) min bleiben als Fokuszeit gespeichert.", in: .english, bundle: .main)
                == "18 min are kept as focus time.")
    }

    @Test func startTitle_namesTheMinutesOrTheRunningSession() {
        #expect(FocusTimerText.startTitle(plannedMinutes: 25, isRunning: false) == "Fokus starten · 25 min")
        #expect(FocusTimerText.startTitle(plannedMinutes: nil, isRunning: false) == "Fokus starten")
        #expect(FocusTimerText.startTitle(plannedMinutes: 25, isRunning: true) == "Fokus öffnen")
        #expect(Localized.string("Fokus starten · \(25) min", in: .english, bundle: .main) == "Start focus · 25 min")
    }

    @Test func settingsSummary_showsTheDurationOrThePomodoroRhythm() {
        #expect(FocusTimerText.settingsSummary(FocusTimerSettings()) == "4 × 25 / 5")
        #expect(FocusTimerText.settingsSummary(FocusTimerSettings(workMinutes: 40, isPomodoro: false)) == "40 min · Pomodoro aus")
        #expect(FocusTimerText.pomodoroSummary(FocusTimerSettings(workMinutes: 50, shortBreakMinutes: 10, rounds: 3)) == "3 × 50 / 10")
    }

    @Test func barAccessibility_englishActionsAndCompletion() {
        #expect(Localized.string("Pausieren", in: .english, bundle: .main) == "Pause")
        #expect(Localized.string("Fortsetzen", in: .english, bundle: .main) == "Resume")
        #expect(Localized.string("Pausiert", in: .english, bundle: .main) == "Paused")
        #expect(Localized.string("Fokuszeit vorbei", in: .english, bundle: .main) == "Focus time over")
        #expect(Localized.string("Öffnet die Abschlussauswahl", in: .english, bundle: .main) == "Opens the end-of-session options")
        #expect(Localized.string("noch \("18 minutes")", in: .english, bundle: .main) == "18 minutes left")
    }

    @Test func captureRow_distinguishesWorkBreaksAndCompletion() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let state = FocusTimerState(start: start, settings: FocusTimerSettings(rounds: 2))
        let phases: [(minutes: Double, status: String, clock: String?, spoken: String)] = [
            (10, "Fokus", "15:00", "Fokus, noch 15 Minuten"),
            (26, "Kurze Pause", "04:00", "Kurze Pause, noch 4 Minuten"),
            (56, "Lange Pause", "14:00", "Lange Pause, noch 14 Minuten"),
            (70, "Geschafft", nil, "Geschafft")
        ]
        var symbols: Set<String> = []
        for phase in phases {
            let snapshot = FocusTimerRules.snapshot(of: state, at: start.addingTimeInterval(phase.minutes * 60))
            let row = FocusTimerPresentation(title: "Bericht schreiben", snapshot: snapshot)
            #expect(row.title == "Bericht schreiben")
            #expect(row.status == phase.status)
            #expect(row.clock == phase.clock)
            #expect(row.accessibilityValue == phase.spoken)
            #expect(row.barAction == (phase.clock == nil ? nil : .pause))
            symbols.insert(row.symbol)
        }
        #expect(symbols.count == phases.count)
    }

    @Test func captureRow_pausedTimerKeepsTheCurrentPhaseAndFrozenTime() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let settings = FocusTimerSettings(rounds: 2)
        let pausedAt = start.addingTimeInterval(27 * 60)
        let paused = FocusTimerState(start: start, settings: settings, pausedSince: pausedAt)
        let running = FocusTimerState(start: start, settings: settings)
        let runningSnapshot = FocusTimerRules.snapshot(of: running, at: pausedAt)
        let runningRow = FocusTimerPresentation(title: "", snapshot: runningSnapshot)

        for date in [pausedAt, pausedAt.addingTimeInterval(60 * 60)] {
            let snapshot = FocusTimerRules.snapshot(of: paused, at: date)
            let row = FocusTimerPresentation(title: "", snapshot: snapshot)
            #expect(row.title == "Freier Fokus")
            #expect(row.status == "Kurze Pause · Pausiert")
            #expect(row.clock == "03:00")
            #expect(row.accessibilityValue == "Kurze Pause, Pausiert, noch 3 Minuten")
            #expect(row.barAction == .resume)
            #expect(row.symbol != runningRow.symbol)
        }
        #expect(Localized.string("Freier Fokus", in: .english, bundle: .main) == "Free focus")
    }

    // MARK: Block ended early (FO15b)

    @Test func trimDetail_longAndShort() {
        let block = TrimmedBlock(plannedMinutes: 60, actualMinutes: 35)
        #expect(FocusTimerText.trimDetail(block) == "35 von 60 min · 25 min früher fertig")
        #expect(FocusTimerText.trimDetail(block, short: true) == "35 von 60 min")
        // Hours read like everywhere else in the plan.
        #expect(FocusTimerText.trimDetail(TrimmedBlock(plannedMinutes: 120, actualMinutes: 90)) == "1 h 30 von 2 h · 30 min früher fertig")
    }
}
