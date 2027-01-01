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
