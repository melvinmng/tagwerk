import Testing
@testable import TagwerkCore

/// How much the plan widgets show at each text size: fewer rows instead of cut-off text.
struct WidgetLayoutTests {
    @Test func dayPlanRows_shrinkWithTheTextSize() {
        #expect(DayPlanLayout.rows(for: .standard) == 7)
        #expect(DayPlanLayout.rows(for: .accessibility1) == 5)
        #expect(DayPlanLayout.rows(for: .accessibility2) == 5)
        #expect(DayPlanLayout.rows(for: .accessibility3) == 4)
        #expect(DayPlanLayout.rows(for: .accessibility4) == 4)
        #expect(DayPlanLayout.rows(for: .accessibility5) == 4)
    }

    @Test func dayPlanRows_neverGrowWithALargerTextSize() {
        let rows = WidgetTextSize.allCases.map { DayPlanLayout.rows(for: $0) }
        #expect(rows == rows.sorted(by: >))
        #expect(rows.allSatisfy { $0 >= 1 })
    }

    @Test func unplannedTitles_areShownUpToTheLargestStandardSize_only() {
        #expect(UnplannedWidgetLayout.showsTitles(for: .standard))
        #expect(!UnplannedWidgetLayout.showsTitles(for: .accessibility1))
        #expect(!UnplannedWidgetLayout.showsTitles(for: .accessibility5))
    }

    @Test func adviceWidget_dropsTitleAndPracticeAndShortensTheHeaderAtAccessibilitySizes() {
        #expect(AdviceWidgetLayout.showsTitle(for: .standard))
        #expect(AdviceWidgetLayout.showsPractice(for: .standard))
        #expect(!AdviceWidgetLayout.usesShortHeader(for: .standard))
        for size in WidgetTextSize.allCases where size >= .accessibility1 {
            #expect(!AdviceWidgetLayout.showsTitle(for: size))
            #expect(!AdviceWidgetLayout.showsPractice(for: size))
            #expect(AdviceWidgetLayout.usesShortHeader(for: size))
        }
    }

    @Test func textSizes_areOrderedFromSmallToLarge() {
        #expect(WidgetTextSize.allCases == [.standard, .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5])
        #expect(WidgetTextSize.standard < .accessibility1)
        #expect(WidgetTextSize.accessibility4 < .accessibility5)
    }
}
