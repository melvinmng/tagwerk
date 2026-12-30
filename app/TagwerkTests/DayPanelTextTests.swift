import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// Reference: Wednesday, 18 Nov 2026; tomorrow is Thursday 19, Friday 20 is "later".
struct DayPanelTextTests {
    let calendar = Calendar.tagwerk
    let today = PlanDay(year: 2026, month: 11, day: 18)
    let tomorrow = PlanDay(year: 2026, month: 11, day: 19)
    let friday = PlanDay(year: 2026, month: 11, day: 20)

    @Test func shortViewportsKeepTheTaskPanelHeaderInReach() {
        #expect(DayPanelLayout.listHeight(viewport: 800, header: 52) == 360)
        #expect(DayPanelLayout.listHeight(viewport: 230, header: 110) == 104)
        #expect(DayPanelLayout.listHeight(viewport: 0, header: 52) == 0)
    }

    @Test func gridExcludesTheVisiblePartOfTheBottomControls() {
        #expect(DayPanelLayout.bottomInset(viewport: 800, controls: 0, hiddenBody: 0) == 0)
        #expect(DayPanelLayout.bottomInset(viewport: 800, controls: 420, hiddenBody: 0) == 420)
        #expect(DayPanelLayout.bottomInset(viewport: 800, controls: 420, hiddenBody: 360) == 60)
        #expect(DayPanelLayout.bottomInset(viewport: 800, controls: 60, hiddenBody: 360) == 0)
        #expect(DayPanelLayout.bottomInset(viewport: 200, controls: 420, hiddenBody: 0) == 199)
        #expect(DayPanelLayout.bottomInset(viewport: 0, controls: 60, hiddenBody: 0) == 0)
    }

    @Test func onlyLateOpeningsNeedSpaceAfterTheLastMinute() {
        #expect(DayPanelLayout.openingSpace(viewport: 540, remainingMinutes: 600, bottomMargin: 20) == 0)
        #expect(DayPanelLayout.openingSpace(viewport: 540, remainingMinutes: 60, bottomMargin: 20) == 440)
        let last = DayPanelLayout.openingSpace(viewport: 540, remainingMinutes: 1, bottomMargin: 20)
        #expect(abs(last + 64.0 / 60 + 20 + 16 - 540) < 0.001)
        #expect(DayPanelLayout.openingSpace(viewport: 0, remainingMinutes: 1, bottomMargin: 20) == 0)
    }

    @Test func aDropStaysAtTheSameScreenPositionAcrossDayLayouts() throws {
        // A one-hour card dropped at its centre at 449 pt must start at 417 pt.
        // On the destination day the old offset put its top at 232 pt instead.
        let screenY: CGFloat = 417
        let tomorrowOffset = try #require(DayPanelLayout.dropOffset(contentY: 1535, screenY: screenY,
                                                                   viewportTop: 199, currentOffset: 1502))
        #expect(tomorrowOffset == 1317)
        #expect(1535 - tomorrowOffset + 199 == screenY)
        #expect(DayPanelLayout.dropOffset(contentY: 1535, screenY: screenY,
                                          viewportTop: 199, currentOffset: tomorrowOffset + 0.25) == nil)

        // A late summary grows the content. The return to today also removes a row from the controls.
        let taller = try #require(DayPanelLayout.dropOffset(contentY: 1600, screenY: screenY,
                                                           viewportTop: 199, currentOffset: tomorrowOffset))
        #expect(taller == tomorrowOffset + 65)
        let returned = try #require(DayPanelLayout.dropOffset(contentY: 1600, screenY: screenY,
                                                             viewportTop: 166, currentOffset: taller))
        #expect(returned == taller - 33)
        #expect(DayPanelLayout.dropOffset(contentY: 20, screenY: screenY, viewportTop: 166, currentOffset: 100) == 0)
    }

    @Test func aReturnDropChecksTheRenderedSlotEvenIfTheOffsetWasAlreadyReported() {
        let target: CGFloat = 414
        let requested: CGFloat = 1600 - (target - 166)
        #expect(DayPanelLayout.dropOffset(contentY: 1600, screenY: target, viewportTop: 166,
                                          currentOffset: requested) == nil)
        func correction(_ current: CGFloat, by displacement: CGFloat) -> CGFloat? {
            DayPanelLayout.correctedDropOffset(current: current, renderedY: target + displacement,
                                               targetY: target, minimum: -166, maximum: 1800)
        }
        #expect(correction(requested - 263, by: 263) == requested)
        #expect(correction(requested + 215, by: -215) == requested)
        #expect(correction(requested, by: -0.25) == nil)
        #expect(correction(-100, by: -215) == -166)
        #expect(correction(1720, by: 263) == 1800)
        #expect(correction(1800, by: 263) == nil)
    }

    @Test func aLateAppointmentKeepsItsDurationWhileLunchAndTaskBlocksStayOnTheDay() {
        let twoHours = 900..<1020
        #expect(TimelineGridMetrics.movedRange(twoHours, by: 480, dayLength: 1440, canSpanMidnight: true) == 1380..<1500)
        #expect(TimelineGridMetrics.movedRange(twoHours, by: 480, dayLength: 1440, canSpanMidnight: false) == 1320..<1440)
        for dayLength in [1380, 1440, 1500] {
            let last = TimelineGridMetrics.movedRange(twoHours, by: 900, dayLength: dayLength, canSpanMidnight: true)
            #expect(last.lowerBound == dayLength - 15)
            #expect(last.count == 120)
            let first = TimelineGridMetrics.movedRange(twoHours, by: -950, dayLength: dayLength, canSpanMidnight: true)
            #expect(first == 0..<120)
        }
    }

    @Test func openingAnotherDayAvoidsCuttingThroughMergeDecisions() {
        let cards = [CGRect(x: 0, y: 440, width: 360, height: 190),
                     CGRect(x: 0, y: 642, width: 360, height: 530)]
        func opening(_ ideal: CGFloat) -> CGFloat {
            DayPanelLayout.openingOffset(ideal: ideal, viewport: 600, suggestions: cards)
        }
        #expect(opening(32) == 32)
        #expect(opening(491) == 440)
        #expect(opening(599) == 630)
        #expect(opening(635) == 635)
        #expect(opening(1050) == 1172)
        #expect(opening(1320) == 1320)
    }

    @Test func commitTitle_today_tomorrow_later() {
        #expect(DayPanelText.commitTitle(day: today, today: today, calendar: calendar) == "Heute")
        #expect(DayPanelText.commitTitle(day: tomorrow, today: today, calendar: calendar) == "Morgen")
        #expect(DayPanelText.commitTitle(day: friday, today: today, calendar: calendar) == "Einplanen")
    }

    @Test func dueSectionTitle_today_tomorrow_later() {
        #expect(DayPanelText.dueSectionTitle(day: today, today: today, calendar: calendar) == "Heute offen, nicht zugeordnet")
        #expect(DayPanelText.dueSectionTitle(day: tomorrow, today: today, calendar: calendar) == "Morgen fällig, nicht zugeordnet")
        #expect(DayPanelText.dueSectionTitle(day: friday, today: today, calendar: calendar) == "An diesem Tag fällig, nicht zugeordnet")
    }

    @Test func lunchLine_namesTheShownDay() {
        let lunch = 720..<780
        #expect(DayPanelText.lunchLine(lunch, day: today, today: today, calendar: calendar) == "Pause heute 12:00–13:00")
        #expect(DayPanelText.lunchLine(lunch, day: tomorrow, today: today, calendar: calendar) == "Pause morgen 12:00–13:00")
        #expect(DayPanelText.lunchLine(lunch, day: friday, today: today, calendar: calendar) == "Pause Fr. 12:00–13:00")
        #expect(DayPanelText.lunchLine(nil, day: today, today: today, calendar: calendar) == "Heute keine Pause")
        #expect(DayPanelText.lunchLine(nil, day: tomorrow, today: today, calendar: calendar) == "Morgen keine Pause")
        #expect(DayPanelText.lunchLine(nil, day: friday, today: today, calendar: calendar) == "Fr. keine Pause")
    }

    @Test func lunchActionsUseTheEntryDayAndShowTheProposedEndTime() {
        let yesterday = today.adding(days: -1, calendar: calendar)
        #expect(DayPanelText.removeLunchTitle(day: today, today: today) == "Heute keine Pause")
        #expect(DayPanelText.removeLunchTitle(day: tomorrow, today: today) == "An diesem Tag keine Pause")
        #expect(DayPanelText.removeLunchTitle(day: yesterday, today: today) == "An diesem Tag keine Pause")
        #expect(DayPanelText.lunchLine(nil, day: yesterday, today: today, calendar: calendar) == "Di. keine Pause")
        #expect(DayPanelText.lunchDefaultTime(1425..<1440, calendar: calendar) == "Neuer Standard von 23:45 bis 00:00")
    }

    @Test func lunchBarPausesTheTimeoutForConfirmationAndRenewsItForANewOffer() {
        let proposal = LunchDefaultProposal(day: tomorrow, range: 780..<825)
        var offer = LunchBarOffer(proposal: proposal)
        let firstTimeout = offer.timeoutID
        #expect(firstTimeout != nil)
        offer.isConfirming = true
        #expect(offer.timeoutID == nil)
        #expect(offer.proposal == proposal)
        let renewed = LunchBarOffer(proposal: offer.proposal)
        #expect(renewed.timeoutID != nil)
        #expect(renewed.timeoutID != firstTimeout)
    }

    @Test func planTitle_identifiesThePlannerAndRetainsTheCarryoverCount() {
        #expect(DayPanelText.planTitle(scope: .day, day: today, today: today, leftCount: 0, calendar: calendar) == "Mit KI planen")
        #expect(DayPanelText.planTitle(scope: .day, day: tomorrow, today: today, leftCount: 0, calendar: calendar) == "Mit KI planen")
        #expect(DayPanelText.planTitle(scope: .day, day: tomorrow, today: today, leftCount: 2, calendar: calendar)
                == "Mit KI planen · 2 von heute")
        #expect(DayPanelText.planTitle(scope: .day, day: friday, today: today, leftCount: 0, calendar: calendar) == "Mit KI planen")
        #expect(DayPanelText.planTitle(scope: .week, day: tomorrow, today: today, leftCount: 0, calendar: calendar) == "Woche mit KI planen")
        #expect(DayPanelText.planTitle(scope: .month, day: tomorrow, today: today, leftCount: 2, calendar: calendar)
                == "Monat mit KI planen")
    }

    @Test func eveningEntry_titleAndDetail() {
        #expect(DayPanelText.eveningTitle(day: tomorrow, today: today, calendar: calendar) == "Morgen planen")
        #expect(DayPanelText.eveningTitle(day: PlanDay(year: 2026, month: 11, day: 23), today: today, calendar: calendar) == "Mo. planen")
        #expect(DayPanelText.eveningDetail(day: tomorrow, freeMinutes: 195, leftCount: 2, calendar: calendar)
                == "Do. 19. Nov. · 3 h 15 frei · 2 von heute übrig")
        #expect(DayPanelText.eveningDetail(day: tomorrow, freeMinutes: 195, leftCount: 0, calendar: calendar)
                == "Do. 19. Nov. · 3 h 15 frei")
    }

    @Test func moveAllTitle_and_hints() {
        #expect(DayPanelText.moveAllTitle(day: tomorrow, today: today, calendar: calendar) == "Alle auf morgen")
        #expect(DayPanelText.moveAllTitle(day: friday, today: today, calendar: calendar) == "Alle einplanen")
        #expect(DayPanelText.commitFooter(day: today, today: today, calendar: calendar)
                == "„Heute“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        #expect(DayPanelText.commitFooter(day: tomorrow, today: today, calendar: calendar)
                == "„Morgen“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        #expect(DayPanelText.commitFooter(day: friday, today: today, calendar: calendar)
                == "„Einplanen“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        #expect(DayPanelText.emptyPlannedHint(day: tomorrow, today: today, calendar: calendar)
                == "Tippe im Aufgabenmenü unter „Einplanen“ auf „Morgen“.")
    }
}
