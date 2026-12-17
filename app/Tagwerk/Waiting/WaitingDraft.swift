import Foundation
import TagwerkCore

/// What the user enters in the waiting sheet: whom and for what the task waits, and when to follow up.
struct WaitingDraft: Sendable, Hashable {
    var personName: String = ""
    /// `FriendRecord.id` when the person was picked from "Freunde".
    var friendID: UUID?
    var note: String = ""
    var followUp: PlanDay?
    var leadDays: Int?
}
