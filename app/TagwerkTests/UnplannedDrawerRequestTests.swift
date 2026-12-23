import Foundation
import HealthBridge
import Testing
import TagwerkCore
@testable import Tagwerk

/// The link `plan/unplanned` and the widget "Ungeplant" ask "Planen" for the week of today with the drawer pulled up (#363).
@MainActor
struct UnplannedDrawerRequestTests {
    private func planning() throws -> PlanningModel {
        let container = try ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: FakeHealthStore(),
                                             snapshotWriter: WidgetSnapshotWriter(directory: nil, reload: {}))
        return environment.planning
    }

    @Test func requests_areCounted_andStayOpenUntilServed() throws {
        let planning = try planning()
        #expect(planning.unplannedDrawerRequests == 0)
        #expect(!planning.unplannedDrawerRequestIsOpen)
        planning.requestUnplannedDrawer()
        planning.requestUnplannedDrawer()
        #expect(planning.unplannedDrawerRequests == 2)
        #expect(planning.unplannedDrawerRequestIsOpen)
        planning.unplannedDrawerRequestServed()
        #expect(!planning.unplannedDrawerRequestIsOpen)
        #expect(planning.unplannedDrawerRequests == 2)
    }

    @Test func showUnplanned_showsTheWeekOfToday_andRequestsTheDrawer() throws {
        let planning = try planning()
        planning.scope = .month
        planning.anchor = planning.today.adding(days: 40, calendar: planning.calendar)
        planning.showUnplanned()
        #expect(planning.scope == .week)
        #expect(planning.anchor == planning.today)
        #expect(planning.unplannedDrawerRequests == 1)
        #expect(planning.unplannedDrawerRequestIsOpen)
    }

    @Test func showUnplanned_repeatedWhileTheWeekIsShown_requestsAgain() throws {
        let planning = try planning()
        planning.showUnplanned()
        planning.unplannedDrawerRequestServed()
        planning.showUnplanned()
        #expect(planning.unplannedDrawerRequests == 2)
        #expect(planning.unplannedDrawerRequestIsOpen)
    }

    @Test func openRequest_isDropped_whenAnotherDayIsOpened() throws {
        let planning = try planning()
        planning.showUnplanned()
        planning.jump(to: planning.today)
        #expect(!planning.unplannedDrawerRequestIsOpen)
    }

    @Test func openRequest_survivesTheTabLeavingTheScreen() throws {
        let planning = try planning()
        planning.showUnplanned()
        // The link of a widget arrives while the app comes back from the background; the visibility of the tab changes
        // around the same time and must not swallow the request.
        planning.planBecameHidden(at: .now)
        #expect(planning.unplannedDrawerRequestIsOpen)
    }

    @Test func drawerFitsViewportAndReservesSpaceForLargeLabels() {
        for available: CGFloat in [155, 290, 420, 890] {
            for handle: CGFloat in [58, 112, 165] {
                let heights = UnplannedDrawer.Height.allCases.map { $0.points(available: available, handle: handle) }
                #expect(heights == heights.sorted())
                #expect(heights.first == min(handle, available))
                #expect(heights.allSatisfy { $0 <= available })
            }
        }
    }

    @Test func drawerHeight_opensACollapsedDrawer_andLeavesAnOpenOneAlone() {
        #expect(UnplannedDrawer.Height.collapsed.afterRequest == .medium)
        #expect(UnplannedDrawer.Height.medium.afterRequest == .medium)
        #expect(UnplannedDrawer.Height.large.afterRequest == .large)
    }
}
