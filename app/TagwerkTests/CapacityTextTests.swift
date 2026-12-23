import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct CapacityTextTests {
    private func clock(_ minutes: Int) -> String { "\(minutes / 60):" + String(format: "%02d", minutes % 60) }

    private func capacity(busy: [Range<Int>] = [], travel: [Range<Int>] = [], blocks: [Range<Int>] = [], untimed: Int = 0,
                          count: Int = 0, estimated: Int = 0, lunch: Bool = true, now: Int? = nil,
                          dayOff: Bool = false) -> DayCapacity {
        var input = CapacityInput(hours: dayOff ? nil : WorkHours(startMinutes: 540, endMinutes: 1080), lunchStartMinutes: 720,
                                  lunchMinutes: lunch ? 60 : 0, bufferMinutes: 10, busyIntervals: busy,
                                  untimedPlannedMinutes: untimed, estimatedCount: estimated, travelIntervals: travel,
                                  blockIntervals: blocks, untimedCount: count)
        input.nowMinutes = now
        return TagwerkCore.capacity(input)
    }

    @Test func windowDoesNotRepeatTheFreeTimeBeforeWork() {
        let hours = WorkHours(startMinutes: 540, endMinutes: 1080)
        #expect(CapacityText.workWindow(capacity(now: 200), hours: hours, isAfterWork: false, clock: clock) == "9:00–18:00")
        #expect(CapacityText.workWindow(capacity(now: 660), hours: hours, isAfterWork: false, clock: clock)
                == "9:00–18:00 · Ganzer Tag: 8 h frei")
        #expect(CapacityText.workWindow(capacity(now: 1081), hours: hours, isAfterWork: true, clock: clock)
                == "9:00–18:00 · Arbeitszeit vorbei · Ganzer Tag: 8 h frei")
    }

    @Test func daySegmentsAndFreeTimeFillTheWindowExactlyOnce() {
        let day = capacity(busy: [640..<780], travel: [730..<860], blocks: [800..<910, 870..<930], untimed: 40, count: 2)
        let occupied = CapacityText.deductions(day).reduce(0) { $0 + $1.minutes(day) }
        #expect(occupied + day.freeMinutes == day.breakdown.windowMinutes)
        #expect(CapacityText.deductions(capacity(lunch: false)).isEmpty)
    }

    @Test func largerChoicesKeepRowsBalanced() {
        let widths: [CGFloat] = [58, 68, 61, 70]
        #expect(ActionGridLayout.columns(width: 298, gap: 6, idealWidths: widths) == 4)
        #expect(ActionGridLayout.columns(width: 297, gap: 6, idealWidths: widths) == 2)
        #expect(ActionGridLayout.columns(width: 146, gap: 6, idealWidths: widths) == 2)
        #expect(ActionGridLayout.columns(width: 145, gap: 6, idealWidths: widths) == 1)
        #expect(ActionGridLayout.columns(width: 210, gap: 6, idealWidths: [58, 68, 70]) == 1)
        #expect(ActionGridLayout.columns(width: 0, gap: 6, idealWidths: []) == 1)
    }

    @Test func planningControlsShareARowOnlyWhenBothFit() {
        #expect(ActionGridLayout.columns(width: 300, gap: 8, idealWidths: [130, 146]) == 2)
        #expect(ActionGridLayout.columns(width: 300, gap: 8, idealWidths: [90, 150]) == 1)
        #expect(ActionGridLayout.columns(width: 320, gap: 8, idealWidths: [120]) == 1)
    }

    /// The day of the 28 Nov report: appointment 12:00–14:00, lunch, six tasks without effort and without a time block.
    private func reportedDay(now: Int? = nil) -> DayCapacity {
        capacity(busy: [720..<840], untimed: 180, count: 6, estimated: 6, now: now)
    }

    private func line(_ value: DayCapacity) -> String? {
        CapacityText.explanation(value, hours: WorkHours(startMinutes: 540, endMinutes: 1080), clock: clock)
    }

    @Test func explanation_reportedDay_namesWindowAndLunch() {
        #expect(line(capacity(busy: [720..<780])) == "9:00–18:00 · 1 h Pause")
    }

    @Test func explanation_namesEveryDeduction() {
        // Event 10:00–11:00 with buffer 80 min, trip 30 min, block 14:00–15:00; 30 min of tasks without a time are no deduction.
        let value = capacity(busy: [600..<660], travel: [840..<870], blocks: [900..<960], untimed: 30)
        #expect(line(value) == "9:00–18:00 · 1 h Pause · 1 h 20 min Termine · 30 min Fahrzeit · 1 h eingeplant")
    }

    @Test func explanation_leavesOutPartsWithoutMinutes() {
        #expect(line(capacity(lunch: false)) == "9:00–18:00")
        #expect(line(capacity(blocks: [600..<645], lunch: false)) == "9:00–18:00 · 45 min eingeplant")
        // Tasks without a time block are named by the hint, not by the explanation line.
        #expect(line(capacity(untimed: 45, lunch: false)) == "9:00–18:00")
    }

    @Test func explanation_dayOff_hasNoLine() {
        let off = TagwerkCore.capacity(CapacityInput(hours: nil, lunchStartMinutes: 720, lunchMinutes: 60, bufferMinutes: 10,
                                                     busyIntervals: [], untimedPlannedMinutes: 0, estimatedCount: 0))
        #expect(CapacityText.explanation(off, hours: nil, clock: clock) == nil)
    }

    @Test func summary_ofTheReportedDay() {
        #expect(CapacityText.summary(capacity(busy: [720..<780])) == "8 h frei von 8 h")
    }

    // MARK: Tasks without a time block

    @Test func summary_reportedDay_untimedTasksTakeNoFreeTime() {
        #expect(CapacityText.summary(reportedDay(now: 804)) == "6 h 40 frei von 6 h 40")
        #expect(CapacityText.remaining(reportedDay(now: 804)) == "3 h 50 noch frei")
        #expect(CapacityText.explanation(reportedDay(), hours: WorkHours(startMinutes: 540, endMinutes: 1080), clock: clock)
                == "9:00–18:00 · 1 h Pause · 1 h 20 min Termine")
    }

    @Test func summary_dayOffWithUntimedTasksOnly_isNoWorkday() {
        let value = capacity(untimed: 90, count: 3, dayOff: true)
        #expect(CapacityText.summary(value) == "kein Arbeitstag")
        #expect(CapacityText.remaining(value) == "kein Arbeitstag")
    }

    @Test func untimedHint_reportedDay_fitsIntoTheTimeStillFree() {
        #expect(CapacityText.untimedHint(reportedDay(now: 804)) == "6 Aufgaben ohne Uhrzeit · 3 h – passen heute noch")
    }

    @Test func excessIsSeparatedFromTheWorkloadAndSpokenAfterIt() throws {
        let overloaded = try #require(CapacityText.untimedDetails(reportedDay(now: 960)))
        #expect(overloaded.workload == "6 Aufgaben ohne Uhrzeit · 3 h")
        #expect(overloaded.overflow == "heute 1 h zu viel")
        #expect(overloaded.spoken == "6 Aufgaben ohne Uhrzeit · 3 h – heute 1 h zu viel")
        #expect(CapacityText.untimedDetails(reportedDay(now: 804))?.overflow == nil)
        #expect(CapacityText.untimedDetails(capacity(untimed: 45, count: 1, dayOff: true))?.overflow == nil)
    }

    @Test func singularPlanCountsStayConsistentWithThePreviewAndVoiceOver() {
        #expect(DayPlanText.appliedDetail(time: "08:30", blocks: 1) == "08:30 · 1 Block")
        #expect(DayPlanText.appliedDetail(time: "08:30", blocks: 3) == "08:30 · 3 Blöcke")
        #expect(DayPlanText.previewSummary(blocks: 1, minutes: 45) == "1 Block · 45 min · noch nichts im Kalender")
        #expect(DayPlanText.previewAnnouncement(blocks: 1, warnings: 1, leftOver: 1)
                == "Vorschlag mit 1 Block, 1 Warnung, 1 Aufgabe nicht eingeplant")
        #expect(DayPlanText.previewAnnouncement(blocks: 2, warnings: 0, leftOver: 3)
                == "Vorschlag mit 2 Blöcken, 0 Warnungen, 3 Aufgaben nicht eingeplant")
        #expect(DayPlanText.leftOutLine(count: 1, firstTitle: nil, minutes: 15) == "1 Aufgabe passt nicht (15 min)")
    }

    @Test func untimedHint_today_exceeds() {
        // At 16:00 120 min are still free; 180 min of tasks are 1 h more.
        #expect(CapacityText.untimedHint(reportedDay(now: 960)) == "6 Aufgaben ohne Uhrzeit · 3 h – heute 1 h zu viel")
    }

    @Test func untimedHint_futureDay_fitsAndExceeds() {
        #expect(CapacityText.untimedHint(reportedDay()) == "6 Aufgaben ohne Uhrzeit · 3 h – passen in die freie Zeit")
        let tooMuch = capacity(busy: [720..<840], untimed: 450, count: 15)
        #expect(CapacityText.untimedHint(tooMuch) == "15 Aufgaben ohne Uhrzeit · 7 h 30 – 50 min zu viel")
    }

    @Test func untimedHint_singular() {
        #expect(CapacityText.untimedHint(capacity(untimed: 30, count: 1)) == "1 Aufgabe ohne Uhrzeit · 30 min – passt in die freie Zeit")
        #expect(CapacityText.untimedHint(capacity(untimed: 30, count: 1, now: 600)) == "1 Aufgabe ohne Uhrzeit · 30 min – passt heute noch")
    }

    @Test func untimedHint_withoutTasks_isNil() {
        #expect(CapacityText.untimedHint(capacity(busy: [720..<840])) == nil)
    }

    @Test func untimedHint_dayOff_namesOnlyTheEffort() {
        #expect(CapacityText.untimedHint(capacity(untimed: 180, count: 6, dayOff: true)) == "6 Aufgaben ohne Uhrzeit · 3 h")
    }

    @Test func singleEstimateStaysBesideItsDuration() {
        let task = capacity(untimed: 30, count: 1, estimated: 1)
        #expect(CapacityText.untimedHint(task) == "1 Aufgabe ohne Uhrzeit · 30 min (Standard) – passt in die freie Zeit")
        #expect(CapacityText.estimateNote(task) == nil)
    }

    @Test func estimateNote_namesTheEstimatedTasks() {
        #expect(CapacityText.estimateNote(reportedDay()) == "6 mit Standarddauer berechnet")
        #expect(CapacityText.estimateNote(capacity(untimed: 60, count: 2)) == nil)
    }

    // MARK: Compact form for week, preview and month

    @Test func untimedCompact_fits() {
        #expect(CapacityText.untimedCompact(reportedDay()) == "3 h ohne Uhrzeit")
    }

    @Test func untimedCompact_exceeds() {
        let tooMuch = capacity(busy: [720..<840], untimed: 450, count: 15)
        #expect(CapacityText.untimedCompact(tooMuch) == "7 h 30 ohne Uhrzeit (50 min zu viel)")
    }

    @Test func untimedCompact_withoutTasks_isNil() {
        #expect(CapacityText.untimedCompact(capacity(busy: [720..<840])) == nil)
    }

    @Test func dayAndPeriodShowASecondDurationOnlyWhenThereAreBlocks() {
        #expect(CapacityText.remaining(reportedDay()) == "6 h 40 frei")
        let withBlock = capacity(blocks: [600..<645])
        #expect(CapacityText.remaining(withBlock) == "7 h 15 frei von 8 h")
        #expect(CapacityText.summaryWithUntimed(withBlock) == "7 h 15 frei von 8 h")
        #expect(CapacityText.remaining(capacity(lunch: false, dayOff: true)) == "kein Arbeitstag")
        #expect(CapacityText.summaryWithUntimed(capacity(busy: [530..<1080], lunch: false)) == "0 min frei")
    }

    @Test func summaryWithUntimed_joinsBoth() {
        #expect(CapacityText.summaryWithUntimed(reportedDay()) == "6 h 40 frei · 3 h ohne Uhrzeit")
        #expect(CapacityText.summaryWithUntimed(capacity(busy: [720..<840])) == "6 h 40 frei")
    }

    @Test func summaryWithUntimed_dayOff_keepsTheEffort() {
        #expect(CapacityText.summaryWithUntimed(capacity(untimed: 90, count: 3, dayOff: true)) == "kein Arbeitstag · 1 h 30 ohne Uhrzeit")
    }
}
