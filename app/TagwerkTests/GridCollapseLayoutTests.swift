import SwiftUI
import Testing
import TagwerkCore
@testable import Tagwerk

/// Overlapping entries in the hour grid (BF1c): with large text the columns would be too narrow, so the entries become one block; in
/// the standard size they stay side by side. Replaces `PlanOverlapUITests.testOverlappingEntriesStaySideBySideAtStandardSize`; the
/// collapse at the largest text size is asked here as well, and the real grid keeps one UI case in the nightly run
/// (`PlanOverlapUITests.testOverlappingEntriesCollapseAtLargeText`).
///
/// The decision is `GridCollapse.collapses`; its inputs come from `TimelineGridMetrics`, the base values of the scaled metrics of
/// `TimelineCanvas`. The scaling here is `UIFontMetrics` with the text style of the scaled metric (`.caption2` for the label column,
/// `.caption` for the column minimum), which is what `@ScaledMetric(relativeTo:)` does, and the grid is as wide as the window.
struct GridCollapseLayoutTests {
    /// The three appointments of `-TagwerkDemoOverlap` (13:30–14:30, same time).
    private let demoOverlap = [810..<870, 810..<870, 810..<870]

    private func collapses(columnCount: Int, windowWidth: CGFloat, size: UIContentSizeCategory) -> Bool {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let label = UIFontMetrics(forTextStyle: .caption2).scaledValue(for: TimelineGridMetrics.hourLabelWidth, compatibleWith: traits)
        let minimum = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: TimelineGridMetrics.minimumColumnWidth, compatibleWith: traits)
        let entriesWidth = TimelineGridMetrics.entriesWidth(gridWidth: windowWidth, scaledLabelWidth: label)
        return GridCollapse.collapses(columnCount: columnCount, availableWidth: Double(entriesWidth), minimumColumnWidth: Double(minimum))
    }

    @MainActor
    @Test func narrowEntryShowsCompleteTimeValues() {
        let font = UIFont.systemFont(ofSize: 11)
        func detail(width: CGFloat, start: String? = "11:33") -> String {
            TimelineEntryFit.visibleDetail("11:33–12:03", suffix: " · Deadline", start: start, width: width, font: font)
        }
        #expect(detail(width: 200) == "11:33–12:03 · Deadline")
        #expect(detail(width: 78) == "11:33–12:03")
        #expect(detail(width: 45) == "11:33")
        #expect(detail(width: 45, start: nil) == "11:33–12:03")
    }

    @MainActor
    @Test func runningEntriesKeepTheirRemainingMinutesWhenColumnsNarrow() {
        let font = UIFont.systemFont(ofSize: 11)
        func display(width: CGFloat) -> String {
            TimelineEntryFit.visibleDetail(NowText.runningDetail(remainingMinutes: 10), suffix: "", start: nil,
                                          width: width, font: font, remainingMinutes: 10)
        }
        #expect(display(width: 200) == "läuft · noch 10 min")
        #expect(display(width: 70) == "noch 10 min")
        #expect(display(width: 45) == "10 min")
    }

    @MainActor
    @Test func longNarrowEntriesKeepBothEndsOfTheirTimeRange() {
        let font = UIFont.systemFont(ofSize: 11)
        func display(_ height: CGFloat, width: CGFloat, start: String, end: String) -> String {
            let fit = TimelineEntryFit(height: height, titleLine: 15, detailLine: 14)
            return TimelineEntryFit.visibleDetail(start + "–" + end, suffix: " · Deadline", start: start,
                                                  width: width, font: font,
                                                  canWrap: fit.fitsSecondTimeLine(height: height, titleLine: 15, detailLine: 14))
        }
        #expect(display(148, width: 48, start: "10:00", end: "12:30") == "10:00–\n12:30")
        #expect(display(148, width: 72, start: "10:00 AM", end: "12:30 PM") == "10:00 AM–\n12:30 PM")
        #expect(display(34, width: 48, start: "10:00", end: "10:30") == "10:00")
        #expect(display(148, width: 30, start: "10:00", end: "12:30") == "10:00")
    }

    @MainActor @Test func calendarNamesUseSpareLinesWithoutMovingTheTimeOutOfItsSlot() {
        func lines(_ height: CGFloat, timeLines: Int = 1) -> Int {
            let fit = TimelineEntryFit(height: height, titleLine: 15, detailLine: 14)
            return fit.sourceLines(height: height, titleLine: 15, detailLine: 14, timeLines: timeLines)
        }
        #expect(lines(22) == 0)
        #expect(lines(52) == 0)
        #expect(lines(105) == 2)
        #expect(lines(105, timeLines: 2) == 1)
        #expect(lines(148) == 3)
    }

    @Test func staggeredEntriesKeepTheSameColumnBoundariesThroughAnOverlapChain() {
        // The middle appointment overlaps the first, then two later appointments. Local counts of two
        // and three would put the end of the first appointment over the start of the middle one.
        let ranges = [540..<600, 555..<680, 610..<660, 620..<650, 700..<760]
        let slots = TimelineColumn.positions(for: ranges)
        #expect(slots[0].width(in: 300) == 100)
        #expect(slots[1].offset(in: 300) == 100)
        #expect(slots[4] == .full)
        for i in ranges.indices {
            for j in ranges.indices where i < j && ranges[i].overlaps(ranges[j]) {
                let left = min(slots[i].start, slots[j].start)
                let first = slots[i].start == left ? slots[i] : slots[j]
                let second = slots[i].start == left ? slots[j] : slots[i]
                #expect(first.count == second.count)
                #expect(first.start + first.span <= second.start)
            }
        }
    }

    @Test func unusedColumnsAreAvailableToShorterEntriesUntilTheNextOccupiedColumn() {
        let slots = TimelineColumn.positions(for: [570..<720, 600..<630, 605..<615, 630..<660, 720..<735])
        #expect(slots[3] == TimelineColumn(start: 1, span: 2, count: 3))
        #expect(slots[3].width(in: 300) == 200)
        #expect(slots[4] == .full)
        #expect(TimelineColumn.positions(for: []).isEmpty)
    }

    @Test func demoOverlap_needsThreeColumns() {
        #expect((columns(for: demoOverlap).max() ?? 0) + 1 == 3)
        #expect(overlapGroups(for: demoOverlap) == [[0, 1, 2]])
    }

    @Test(arguments: [390, 402, 440] as [CGFloat])
    func threeOverlappingEntries_stayBesideEachOtherAtTheStandardSize(windowWidth: CGFloat) {
        #expect(!collapses(columnCount: 3, windowWidth: windowWidth, size: .large))
    }

    @Test(arguments: [390, 402, 440] as [CGFloat])
    func threeOverlappingEntries_becomeOneBlockAtTheLargestTextSize(windowWidth: CGFloat) {
        #expect(collapses(columnCount: 3, windowWidth: windowWidth, size: .accessibilityExtraExtraExtraLarge))
    }

    @Test(arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
    func aSingleEntryNeverCollapses(size: UIContentSizeCategory) {
        #expect(!collapses(columnCount: 1, windowWidth: 390, size: size))
    }

    @Test(arguments: [0, 40, 82, 83, 140, CGFloat.infinity])
    func transientWidthsKeepFiniteEntryFrames(windowWidth: CGFloat) {
        let available = TimelineGridMetrics.entriesWidth(gridWidth: windowWidth, scaledLabelWidth: 76)
        #expect(available >= 0 && available.isFinite)
        for columnCount in 1...4 {
            let width = TimelineGridMetrics.blockWidth(available / CGFloat(columnCount))
            #expect(width >= 0 && width <= available)
        }
        if windowWidth == 140 { #expect(TimelineGridMetrics.blockWidth(available) == 56) }
    }

    @Test func labelColumn_isCappedSoTheEntriesKeepTheirRoom() {
        // At the largest text size the label column grows to its cap and no further.
        let uncapped = TimelineGridMetrics.entriesWidth(gridWidth: 402, scaledLabelWidth: 500)
        #expect(uncapped == 402 - TimelineGridMetrics.hourLabelWidthLimit - TimelineGridMetrics.labelGap)
    }

    @MainActor
    @Test(arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge])
    func overlappingEntriesFitTheirSlotIncludingTheHeadline(size: UIContentSizeCategory) {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        for quarters in 1...8 {
            let height = TimelineGridMetrics.quarterHourHeight * CGFloat(quarters)
            let fit = CollapsedGroupFit(height: height, caption: font)
            let header = UIFont.systemFont(ofSize: fit.pointSize, weight: .semibold)
            let used = 2 * fit.inset + ceil(header.lineHeight) + CGFloat(fit.slots) * (ceil(font.lineHeight) + 1)
            #expect(used <= height)
            #expect((0...6).contains(fit.inset))
            if quarters == 1 { #expect(fit.slots == 0) }
            if quarters >= 4 { #expect(fit.pointSize == floor(font.pointSize)) }
        }
    }

    @MainActor
    @Test func largeEventTitlesKeepTheWholeWidthWhenTheTimeFitsBelow() {
        let font = UIFont.systemFont(ofSize: 30)
        let preferred = TimelineEntryFit.detailFont(height: 124, titleLine: 40, preferred: font)
        #expect(preferred.pointSize == font.pointSize)
        let hour = TimelineGridMetrics.hourHeight - 1
        let fitted = TimelineEntryFit.detailFont(height: hour, titleLine: 40, preferred: font)
        #expect(fitted.pointSize >= 14)
        #expect(fitted.pointSize < font.pointSize)
        #expect(40 + ceil(fitted.lineHeight) + 3 <= hour)
        #expect(TimelineEntryFit(height: hour, titleLine: 40, detailLine: fitted.lineHeight).titleLines == 1)
        let short = TimelineEntryFit.detailFont(height: 32, titleLine: 40, preferred: font)
        #expect(TimelineEntryFit(height: 32, titleLine: 40, detailLine: short.lineHeight).inline)
    }

    @MainActor
    @Test func timeLineUsesItsMeasuredMinimumBeforeFallingBackToInline() {
        let minimum = UIFont.systemFont(ofSize: 14)
        let line = ceil(minimum.lineHeight)
        let title: CGFloat = 40
        let height = title + line + 3
        for size in 15...50 {
            let preferred = UIFont.systemFont(ofSize: CGFloat(size))
            let fitted = TimelineEntryFit.detailFont(height: height, titleLine: title, preferred: preferred)
            #expect(fitted.pointSize >= minimum.pointSize)
            #expect(ceil(fitted.lineHeight) <= line)
            #expect(!TimelineEntryFit(height: height, titleLine: title, detailLine: fitted.lineHeight).inline)
            let shorter = TimelineEntryFit.detailFont(height: height - 1, titleLine: title, preferred: preferred)
            #expect(TimelineEntryFit(height: height - 1, titleLine: title, detailLine: shorter.lineHeight).inline)
        }
    }

    @Test func oneQuarterOfAnHour_usesOneVisualLineAndStaysInsideItsSlot() {
        let height = TimelineGridMetrics.quarterHourHeight
        #expect(height * 4 == TimelineGridMetrics.hourHeight)
        let fit = TimelineEntryFit(height: height, titleLine: 15, detailLine: 14)
        #expect(fit.inline)
        #expect(fit.verticalInset == 0)
    }

    @MainActor
    @Test(arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityLarge, .accessibilityExtraExtraExtraLarge])
    func entryLabelsOnlyUseCompleteLines(size: UIContentSizeCategory) {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let caption = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let preferred = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traits)
        var previousLines = 0
        for quarters in 1...8 {
            let height = TimelineGridMetrics.quarterHourHeight * CGFloat(quarters)
            let font = TimelineEntryFit.titleFont(height: height, preferred: caption)
            let title = ceil(font.lineHeight)
            #expect(font.pointSize >= caption.pointSize * 0.85)
            if quarters <= 3 || quarters >= 5 { #expect(font.pointSize == caption.pointSize) }
            let detail = ceil(TimelineEntryFit.detailFont(height: height, titleLine: title, preferred: preferred).lineHeight)
            let fit = TimelineEntryFit(height: height, titleLine: title, detailLine: detail)
            if quarters == 4 { #expect(!fit.inline) }
            #expect(fit.titleLines >= previousLines)
            #expect((0...6).contains(fit.verticalInset))
            if !fit.inline {
                #expect(2 * fit.verticalInset + CGFloat(fit.titleLines) * title + 1 + detail <= height)
            }
            previousLines = fit.titleLines
        }
        #expect(previousLines >= 1)
    }
}
