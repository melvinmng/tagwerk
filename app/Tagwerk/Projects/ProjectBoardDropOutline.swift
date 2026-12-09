import Foundation
import TagwerkCore

/// Which entry of the column bar shows the dashed outline of a drop target while a card is dragged over the bar.
///
/// The outline follows `isTargeted` of the entries, and SwiftUI does not always report the end of a drag with `isTargeted(false)`: a drag
/// that is cancelled or dropped back (the context menu of the card won, the finger events were lost under load, the drop was refused)
/// can end without it. So the outline must not depend on that call alone: the bar clears it when the entry takes a drop, when the
/// drop is switched off, when the chosen column changes, when the bar disappears, and after `staleAfter` without any further report.
struct ProjectBoardDropOutline: Equatable {
    /// How long the outline stays on an entry that reports nothing more. A finger that rests on an entry longer than this still drops
    /// the card; only the outline is gone.
    static let staleAfter: Duration = .seconds(6)

    /// The entry that is targeted now.
    private(set) var key: ProjectBoardColumn.Key?

    /// An entry reports that a drag is over it or has left it. The report of an entry that left does not clear another entry that has
    /// been entered meanwhile (the reports of two neighbours arrive in either order).
    mutating func report(_ key: ProjectBoardColumn.Key, isTargeted: Bool) {
        if isTargeted {
            self.key = key
        } else if self.key == key {
            self.key = nil
        }
    }

    /// The drag is over, whatever the entries reported.
    mutating func clear() { key = nil }

    /// The entry shows the outline while it is targeted and a card may be dropped onto it.
    func isShown(for column: ProjectBoardColumn.Key, isDropTarget: Bool) -> Bool { key == column && isDropTarget }
}
