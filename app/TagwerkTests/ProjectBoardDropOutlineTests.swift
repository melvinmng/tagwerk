import Testing
import TagwerkCore
@testable import Tagwerk

struct ProjectBoardDropOutlineTests {
    private let ready = ProjectBoardColumn.Key.option(id: "O_ready")
    private let progress = ProjectBoardColumn.Key.option(id: "O_progress")

    @Test func report_markstheEntryThatIsTargetedAndClearsItWhenItLeaves() {
        var outline = ProjectBoardDropOutline()
        outline.report(progress, isTargeted: true)
        #expect(outline.isShown(for: progress, isDropTarget: true))
        #expect(!outline.isShown(for: ready, isDropTarget: true))
        outline.report(progress, isTargeted: false)
        #expect(outline.key == nil)
    }

    @Test func report_theLeavingOfTheOldEntryAfterTheEnteringOfTheNewOneKeepsTheNewOne() {
        var outline = ProjectBoardDropOutline()
        outline.report(ready, isTargeted: true)
        // Two neighbours report in either order: the new entry first, the old one after it.
        outline.report(progress, isTargeted: true)
        outline.report(ready, isTargeted: false)
        #expect(outline.key == progress)
    }

    @Test func report_aMissingLeaveShowsOnlyTheLastEntry() {
        var outline = ProjectBoardDropOutline()
        outline.report(ready, isTargeted: true)
        outline.report(progress, isTargeted: true)
        #expect(!outline.isShown(for: ready, isDropTarget: true), "never two outlines at once")
    }

    @Test func clear_endsTheOutlineWithoutAReportOfTheEntry() {
        var outline = ProjectBoardDropOutline()
        outline.report(progress, isTargeted: true)
        outline.clear()
        #expect(outline.key == nil)
        #expect(!outline.isShown(for: progress, isDropTarget: true))
        // A late report of the entry that left changes nothing.
        outline.report(progress, isTargeted: false)
        #expect(outline.key == nil)
    }

    @Test func isShown_needsAnEntryThatTakesTheDrop() {
        var outline = ProjectBoardDropOutline()
        outline.report(ready, isTargeted: true)
        #expect(!outline.isShown(for: ready, isDropTarget: false), "the chosen column is no target and shows no outline")
    }
}
