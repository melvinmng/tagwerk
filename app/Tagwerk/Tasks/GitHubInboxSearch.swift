import TagwerkCore

struct GitHubInboxSearch {
    private let terms: [String]

    init(_ query: String) {
        terms = query.split(whereSeparator: \.isWhitespace).map { SearchText.fold(String($0)) }
    }

    var isEmpty: Bool { terms.isEmpty }

    func matches(_ issue: TaskItem) -> Bool {
        guard !isEmpty else { return true }
        let title = SearchText.fold(issue.title)
        let repository = SearchText.fold(issue.container.id)
        let number = issue.issueNumber
        return terms.allSatisfy { term in
            if term.first == "#", let requestedNumber = Int(term.dropFirst()) {
                return number == requestedNumber
            }
            return title.contains(term) || repository.contains(term) || number.map(String.init) == term
        }
    }
}
