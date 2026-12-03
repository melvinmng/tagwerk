import Foundation
import TagwerkCore

/// The payload of a card that is dragged onto the column bar (#355). A plain string with a fixed prefix, so a text from anywhere else
/// is refused. The key of a project contains ":" and the ID of a repository "/", so the parts are separated by a line break, which
/// neither of them contains.
enum ProjectBoardDrag {
    private static let prefix = "tagwerk.board-card"

    static func payload(projectKey: String, factID: String) -> String {
        [prefix, projectKey, factID].joined(separator: "\n")
    }

    static func parse(_ text: String) -> (projectKey: String, factID: String)? {
        let parts = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0] == prefix, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        return (parts[1], parts[2])
    }

    /// The card a dropped text stands for: it has to be a payload of this project and name a card that is on the board.
    static func fact(from text: String, projectKey: String, in facts: [ProjectItemFact]) -> ProjectItemFact? {
        guard let parsed = parse(text), parsed.projectKey == projectKey else { return nil }
        return facts.first { $0.id == parsed.factID }
    }
}
