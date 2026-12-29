import Foundation
import TagwerkCore

/// Searches the project catalog before the overview reads item facts and calculates progress.
struct ProjectProgressSearch {
    let text: String
    private let words: [String]
    var isEmpty: Bool { words.isEmpty }

    init(_ query: String) {
        text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        words = text.split(whereSeparator: \.isWhitespace).map { SearchText.fold(String($0)) }
    }

    func matches(_ reference: ProjectProgressReference) -> Bool {
        guard !isEmpty else { return true }
        let title = SearchText.fold(reference.title)
        if reference.kind == .gitHubRepository, reference.id != reference.title {
            let repository = SearchText.fold(reference.id)
            return words.allSatisfy { title.contains($0) || repository.contains($0) }
        }
        return words.allSatisfy { title.contains($0) }
    }
}
