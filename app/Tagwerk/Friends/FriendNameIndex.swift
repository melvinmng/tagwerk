import Foundation
import TagwerkCore

/// Match the displayed name even when someone typed both parts into the first field.
struct FriendNameIndex {
    private var circlesByName: [String: Set<FriendCircle>] = [:]

    init(_ people: [(name: String, circle: FriendCircle)] = []) {
        for person in people {
            let key = Self.normalized(person.name)
            guard !key.isEmpty else { continue }
            circlesByName[key, default: []].insert(person.circle)
        }
    }

    func circles(givenName: String, familyName: String) -> [FriendCircle] {
        let key = Self.normalized(givenName + " " + familyName)
        guard let matches = circlesByName[key] else { return [] }
        return FriendCircle.allCases.filter { matches.contains($0) }
    }

    private static func normalized(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: .caseInsensitive, locale: nil)
    }
}
