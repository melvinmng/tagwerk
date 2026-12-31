import Foundation

/// Present the same localized label in the picker and when reviewing a pending transaction.
/// People who still sound identical within a circle cannot be approved by name alone.
struct MeetingFollowUpContacts {
    struct Person {
        let id: UUID
        let name: String
        let circle: String
        let paused: Bool

        var label: String { name + " · " + circle }
        var comparisonKey: String {
            label.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        }
    }

    let choices: [Person]
    let hasAmbiguity: Bool

    init(_ people: [Person]) {
        let ids = Dictionary(grouping: people, by: \.id)
        let active = people.filter { !$0.paused && !$0.name.precomposedStringWithCompatibilityMapping.contains("@") }
        let labels = Dictionary(grouping: active, by: \.comparisonKey)
        choices = active.filter { ids[$0.id]?.count == 1 && labels[$0.comparisonKey]?.count == 1 }
        hasAmbiguity = choices.count != active.count
    }

    func label(for id: UUID) -> String? { choices.first { $0.id == id }?.label }
}
