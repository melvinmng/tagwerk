import Foundation

/// Only a complete, fresh, unfiltered read establishes an empty inbox. Existing
/// rows stay reachable during refresh and offline, without a misleading count.
enum InboxEntry: Equatable {
    case hidden
    case check
    case populated(Int?)

    init(count: Int, confirmed: Bool, accessible: Bool = true) {
        guard accessible else { self = .hidden; return }
        if count > 0 { self = .populated(confirmed ? count : nil) }
        else { self = confirmed ? .hidden : .check }
    }
}
