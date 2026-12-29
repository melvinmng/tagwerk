import Foundation
import Testing
@testable import TagwerkCore

struct AppRouteTests {
    @Test func route_parsesKnownPaths() {
        #expect(AppRoute(url: URL(string: "tagwerk://plan/today")!) == .planToday)
        #expect(AppRoute(url: URL(string: "tagwerk://capture")!) == .capture)
        #expect(AppRoute(url: URL(string: "tagwerk://capture/meal")!) == .captureMeal)
        #expect(AppRoute(url: URL(string: "tagwerk://capture/workout")!) == .captureWorkout)
        #expect(AppRoute(url: URL(string: "tagwerk://review")!) == .review)
    }

    @Test func route_rejectsUnknownSchemeHostAndPath() {
        #expect(AppRoute(url: URL(string: "https://plan/today")!) == nil)
        #expect(AppRoute(url: URL(string: "tagwerk://settings")!) == nil)
        #expect(AppRoute(url: URL(string: "tagwerk://capture/water")!) == nil)
        #expect(AppRoute(url: URL(string: "tagwerk://plan")!) == nil)
    }

    @Test func route_ignoresQueryParameters() {
        #expect(AppRoute(url: URL(string: "tagwerk://capture/meal?text=Pizza&estimate=1")!) == .captureMeal)
    }

    @Test func route_roundTripsURL() {
        for route in AppRoute.allCases {
            #expect(AppRoute(url: route.url) == route)
        }
    }

    @Test func route_parsesShopping_andIgnoresParameters() {
        #expect(AppRoute(url: URL(string: "tagwerk://shopping")!) == .shopping)
        #expect(AppRoute(url: URL(string: "tagwerk://shopping?add=Bier")!) == .shopping)
        #expect(AppRoute.shopping.url.absoluteString == "tagwerk://shopping")
        #expect(AppRoute(url: URL(string: "tagwerk://shopping/add")!) == nil)
    }

    @Test func appRoute_routineWeek_roundTrips() {
        #expect(AppRoute(url: URL(string: "tagwerk://routine/week")!) == .routineWeek)
        #expect(AppRoute.routineWeek.url.absoluteString == "tagwerk://routine/week")
        #expect(AppRoute(url: AppRoute.routineWeek.url) == .routineWeek)
    }

    @Test func route_parsesRoutinePaths() {
        #expect(AppRoute(url: URL(string: "tagwerk://routine/start")!) == .routineStart)
        #expect(AppRoute(url: URL(string: "tagwerk://routine/evening")!) == .routineEvening)
        #expect(AppRoute(url: URL(string: "tagwerk://routine/abend")!) == nil)
    }

    @Test func parses_notesDictate() {
        #expect(AppRoute(url: URL(string: "tagwerk://notes/dictate")!) == .notesDictate)
        #expect(AppRoute.notesDictate.url.absoluteString == "tagwerk://notes/dictate")
        #expect(AppRoute(url: URL(string: "tagwerk://notes")!) == nil)
    }

    @Test func parses_bibleStudyStart() {
        #expect(AppRoute(url: URL(string: "tagwerk://bible/start")!) == .bibleStudyStart)
        #expect(AppRoute.bibleStudyStart.url.absoluteString == "tagwerk://bible/start")
        #expect(AppRoute(url: URL(string: "tagwerk://bible")!) == nil)
    }

    @Test func parses_routineNow() {
        #expect(AppRoute(url: URL(string: "tagwerk://routine/now")!) == .routineNow)
        #expect(AppRoute.routineNow.url.absoluteString == "tagwerk://routine/now")
    }

    @Test func parses_planUnplanned() {
        #expect(AppRoute(url: URL(string: "tagwerk://plan/unplanned")!) == .planUnplanned)
        #expect(AppRoute.planUnplanned.url.absoluteString == "tagwerk://plan/unplanned")
        #expect(AppRoute(url: URL(string: "tagwerk://plan/Unplanned?week=1")!) == .planUnplanned)
        #expect(AppRoute(url: AppRoute.planUnplanned.url) == .planUnplanned)
    }

    @Test func parses_adviceToday() {
        #expect(AppRoute(url: URL(string: "tagwerk://advice/today")!) == .adviceToday)
        #expect(AppRoute.adviceToday.url.absoluteString == "tagwerk://advice/today")
        #expect(AppRoute(url: URL(string: "tagwerk://ADVICE/Today?card=7")!) == .adviceToday)
        #expect(AppRoute(url: URL(string: "tagwerk://advice")!) == nil)
        #expect(AppRoute(url: AppRoute.adviceToday.url) == .adviceToday)
    }

    @Test func parses_friends() {
        #expect(AppRoute(url: URL(string: "tagwerk://friends")!) == .friends)
        #expect(AppRoute.friends.url.absoluteString == "tagwerk://friends")
        #expect(AppRoute(url: URL(string: "tagwerk://friends?name=Jonas")!) == .friends)
        #expect(AppRoute(url: URL(string: "tagwerk://friends/list")!) == nil)
    }

    @Test func parses_focus() {
        #expect(AppRoute(url: URL(string: "tagwerk://focus")!) == .focus)
        #expect(AppRoute.focus.url.absoluteString == "tagwerk://focus")
        #expect(AppRoute(url: URL(string: "tagwerk://FOCUS?round=2")!) == .focus)
        #expect(AppRoute(url: URL(string: "tagwerk://focus/start")!) == nil)
    }

    @Test func allCases_roundTripURL() {
        for route in AppRoute.allCases {
            #expect(AppRoute(url: route.url) == route)
        }
        #expect(Set(AppRoute.allCases.map(\.rawValue)).count == AppRoute.allCases.count)
    }
}
