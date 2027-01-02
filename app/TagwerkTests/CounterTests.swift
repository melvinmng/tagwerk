import Foundation
import SwiftData
import Testing
@testable import Tagwerk

struct CounterTests {
    @Test func exactStepsAndReset() throws {
        let digits = String(repeating: "9", count: 1000)
        #expect(CounterNumber.add(digits, "1") == "1" + String(repeating: "0", count: 1000))
        #expect(CounterNumber.positive("00042") == "42")
        for value in ["", "0", "-2", "0.5", "1e2"] { #expect(CounterNumber.positive(value) == nil) }
        let root = CounterRow(.counter, label: "Example")
        let first = CounterRow(.tap, owner: root.id, amount: digits)
        let second = CounterRow(.tap, owner: root.id, amount: "3")
        let rows = [first, CounterRow(.reset, owner: root.id, amount: "0"), second,
                    CounterRow(.snapshot, owner: root.id, label: "Example", amount: "3")]
        try CounterRow.validate([root] + rows)
        #expect(CounterRow.sum(CounterRow.active(rows)) == "3")
        #expect(CounterRow.csv(name: "=A;B", steps: [first]).contains("\"'=A;B\""))
        #expect(throws: CloudFailure.invalidData) { try CounterRow.validate(rows) }
    }

    @Test func parallelCountingAndReset() throws {
        let root = CounterRow(.counter, label: "Example")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func rows(_ event: CounterRow? = nil) throws -> CloudRows {
            var result: CloudRows = [:]
            for row in [root, event].compactMap({ $0 }) {
                result[CounterCloud.prefix + row.id.uuidString] = try encoder.encode(row)
            }
            return result
        }
        let base = try rows().mapValues(CloudSnapshot.digest)
        let a = try rows(CounterRow(.tap, owner: root.id))
        let b = try rows(CounterRow(.tap, owner: root.id))
        #expect(try CounterCloud.conflicts(a, b, base).isEmpty)
        let reset = try rows(CounterRow(.reset, owner: root.id, amount: "0"))
        #expect(try CounterCloud.conflicts(a, reset, base).count == 2)
        #expect(try CounterCloud.conflicts(a, [:], base).count == 2)
        let snapshot = CloudSnapshot.forSync(rows: a, tracksPlaybooks: false, tracksProfiles: false)
        #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(snapshot)) == snapshot)
    }
}

extension CounterTests {
    @MainActor @Test func namedCountersSurviveStoreReopeningAndStayIndependent() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Counters.store")
        let home = CounterRow(.counter, label: "Home", amount: "3")
        let office = CounterRow(.counter, label: "Office", amount: "7")
        try autoreleasepool {
            let container = try ModelContainerFactory.make(url: url)
            let store = CounterStore(context: container.mainContext)
            let first = home.makeRecord(), second = office.makeRecord()
            try store.persist {
                store.context.insert(first)
                store.context.insert(second)
            }
            try store.tap(first)
            try store.tap(second)
        }
        try autoreleasepool {
            let container = try ModelContainerFactory.make(url: url)
            let store = CounterStore(context: container.mainContext)
            @MainActor func records() throws -> [CounterRecord] {
                try store.context.fetch(FetchDescriptor<CounterRecord>(sortBy: [SortDescriptor(\.created)]))
            }
            @MainActor func value(_ id: UUID) throws -> String {
                let rows = try records().filter { $0.owner == id }.map(CounterRow.init)
                return CounterRow.sum(CounterRow.active(rows))
            }
            let rows = try records()
            let first = try #require(rows.first { $0.id == home.id })
            let second = try #require(rows.first { $0.id == office.id })
            #expect(first.label == "Home" && first.amount == "3")
            #expect(second.label == "Office" && second.amount == "7")
            #expect(try value(home.id) == "3")
            try store.persist { first.amount = "10" }
            try store.undo(first)
            #expect(try value(home.id) == "0")
            try store.tap(first)
            #expect(try value(home.id) == "10")
            try store.reset(first)
            try store.undo(first)
            #expect(try value(home.id) == "0")
            #expect(try value(office.id) == "7")
            try store.delete(first)
            #expect(try records().allSatisfy { $0.owner == office.id })
            #expect(try value(office.id) == "7")
        }
    }

    @Test func historyPreservesStoredDaysAcrossBackdatedCorrections() throws {
        func event(_ day: String, kind: CounterRow.Kind = .tap) -> CounterRow {
            var row = CounterRow(kind, label: "Example", now: Date(timeIntervalSince1970: 0))
            row.day = day
            row.time = "23:59:58"
            return row
        }
        let first = event("2027-01-02")
        var corrected = event("2026-12-31")
        corrected.corrected = true
        let latest = [event("2027-01-02", kind: .reset), event("2027-01-02", kind: .snapshot)]
        let chronological = [first, corrected] + latest
        let groups = CounterHistoryGroup.newestFirst(chronological)
        #expect(CounterHistoryGroup.newestFirst([]).isEmpty)
        #expect(groups.map(\.day) == ["2027-01-02", "2026-12-31", "2027-01-02"])
        #expect(groups.flatMap(\.rows) == Array(chronological.reversed()))
        #expect(Set(groups.map(\.id)).count == 3)
        let group = try #require(groups.first)
        #expect(group.title(locale: Locale(identifier: "de_DE")) == "2. Januar 2027")
        #expect(group.title(locale: Locale(identifier: "en_US")) == "January 2, 2027")
    }

    @Test func annualCSVAndLocalCalendarDatesAgree() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let root = CounterRow(.counter, label: "Example")
        let last = CounterRow(.tap, owner: root.id, amount: "3", now: date.addingTimeInterval(-1))
        var first = CounterRow(.tap, owner: root.id, amount: "10", now: date)
        first.corrected = true
        let events = [last, first, CounterRow(.reset, owner: root.id, amount: "0", now: date),
                      CounterRow(.snapshot, owner: root.id, label: "Example", amount: "13", now: date)]
        let past = CounterYear(events: events, year: 2026)
        let next = CounterYear(events: events, year: 2027)
        #expect(past.months[11] == "3" && past.total == "3")
        #expect(next.months[0] == "10" && next.total == "10")
        #expect(past.csv(name: root.label).contains("2026-12-31"))
        #expect(!past.csv(name: root.label).contains("2027-01-01"))
        #expect(next.csv(name: root.label).contains("2027-01-01"))
        #expect(!next.csv(name: root.label).contains("2026-12-31"))
        #expect(next.steps == [first])
    }
}
