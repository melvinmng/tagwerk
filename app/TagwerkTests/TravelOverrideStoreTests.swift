import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct TravelOverrideStoreTests {
    private enum Failure: Error { case save }
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: [false, true])
    func failedInsertUpdateAndRemovalLeaveThePreviousRulesIntact(series: Bool) throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let store = TravelOverrideStore(context: context)
        let failing = TravelOverrideStore(context: context) { _ in throw Failure.save }
        let fixed = TravelChoice(mode: .fixed(minutes: 35))
        let automatic = TravelChoice(transport: .walking, start: .home)
        try store.set(.none, eventID: "other", seriesID: "other", start: start, series: false)

        for choice in [fixed, automatic, TravelChoice()] {
            let before = Set(try store.load())
            #expect(throws: Failure.self) {
                try failing.set(choice, eventID: "s|1800000000", seriesID: "s", start: start, series: series)
            }
            #expect(!context.hasChanges)
            #expect(Set(try store.load()) == before)
            let reader = TravelOverrideStore(context: ModelContext(container))
            #expect(Set(try reader.load()) == before)

            try store.set(choice, eventID: "s|1800000000", seriesID: "s", start: start, series: series)
            // An identical submission must not even call the failing save closure.
            try failing.set(choice, eventID: "s|1800000000", seriesID: "s", start: start, series: series)
            let after = try store.load()
            #expect(after.count == (choice.isDefault ? 1 : 2))
            #expect(after.contains { $0.eventKey == "other" && $0.mode == .none })
            if !choice.isDefault {
                let rule = try #require(after.first { $0.eventKey != "other" })
                #expect(rule.choice == choice)
                #expect(rule.eventKey == (series ? "s" : "s|1800000000"))
                #expect(rule.seriesFrom == (series ? start : nil))
            }
        }
    }

    @Test func failedExceptionPreservesSeriesAndUnrelatedEdits() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let store = TravelOverrideStore(context: context)
        try store.set(.none, eventID: "s|1800000000", seriesID: "s", start: start, series: true)
        let settings = try AppSettings.current(in: context)
        settings.bufferMinutes = 17
        let failing = TravelOverrideStore(context: context) { _ in throw Failure.save }
        #expect(throws: Failure.self) {
            try failing.set(.automatic, eventID: "s|1800000000", seriesID: "s", start: start, series: false)
        }
        #expect(settings.bufferMinutes == 17)
        #expect(try store.load() == [TravelOverride(eventKey: "s", seriesFrom: start, mode: .none)])
        try store.set(.automatic, eventID: "s|1800000000", seriesID: "s", start: start, series: false)
        let rules = try store.load()
        #expect(rules.count == 2)
        #expect(TravelOverrideRules.mode(eventID: "s|1800000000", seriesID: "s", start: start, overrides: rules) == .automatic)
        #expect(TravelOverrideRules.mode(eventID: "s|1800604800", seriesID: "s", start: start.addingTimeInterval(604800),
                                         overrides: rules) == .none)
    }
}
