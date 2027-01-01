import Foundation
import SwiftData

@MainActor
struct CounterStore {
    let context: ModelContext

    func persist(_ change: () -> Void) throws {
        if context.hasChanges { try context.save() }
        change()
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    func tap(_ counter: CounterRecord, at date: Date = .now) throws {
        let row = CounterRow(.tap, owner: counter.id, amount: counter.amount, now: date)
        try persist { context.insert(row.makeRecord()) }
    }

    func reset(_ counter: CounterRecord) throws {
        try persist { context.insert(CounterRow(.reset, owner: counter.id, amount: "0").makeRecord()) }
    }

    func delete(_ counter: CounterRecord) throws {
        let id = counter.id
        let owned = try context.fetch(FetchDescriptor<CounterRecord>(predicate: #Predicate { $0.owner == id }))
        try persist { for row in owned { context.delete(row) } }
    }

    func undo(_ counter: CounterRecord) throws {
        let id = counter.id
        let rows = try context.fetch(FetchDescriptor<CounterRecord>(
            predicate: #Predicate { $0.owner == id },
            sortBy: [SortDescriptor(\.created, order: .reverse)]))
        if let latest = rows.prefix(while: { $0.kind != "reset" }).first(where: { $0.kind == "tap" }) {
            try persist { context.delete(latest) }
        }
    }
}

struct CounterYear {
    let steps: [CounterRow]
    let months: [String]
    var total: String { CounterRow.sum(steps) }

    init(events: [CounterRow], year: Int) {
        let prefix = String(format: "%04d-", year)
        let selected = events.filter { $0.kind == .tap && $0.day.hasPrefix(prefix) }
        steps = selected
        months = (1...12).map { month in
            CounterRow.sum(selected.filter { Int($0.day.dropFirst(5).prefix(2)) == month })
        }
    }

    func csv(name: String) -> String { CounterRow.csv(name: name, steps: steps) }
}
