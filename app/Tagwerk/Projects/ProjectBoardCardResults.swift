import Foundation
import TagwerkCore

/// The cards to render from the selected column, in its existing order.
struct ProjectBoardCardResults {
    let cards: [ProjectItemFact]
    let hasMore: Bool
    let isFiltering: Bool

    init(column: ProjectBoardColumn, query: String, closedLimit: Int) {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !search.isEmpty
        if isFiltering {
            let digits = search.hasPrefix("#") ? search.dropFirst() : search[...]
            let number = digits.allSatisfy { $0.isASCII && $0.isNumber } ? Int(digits) : nil
            cards = (column.open + column.closed).filter { fact in
                (number != nil && fact.number == number) || fact.title.localizedStandardContains(search)
            }
            hasMore = false
        } else {
            cards = column.open + column.closed.prefix(closedLimit)
            hasMore = column.closed.count > closedLimit
        }
    }
}
