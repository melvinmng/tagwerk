import SwiftUI
import TagwerkCore

/// The proof that the person tapped "Tag planen" or "Neu berechnen". `DayPlanner.propose` and `DayPlanner.recompute` need one, and
/// the initializer is `fileprivate`: only the code of this file can make it, so no other part of the app (a view appearing, a
/// notification, a background task, an intent, a tool of the assistant) can start the planner without the compiler saying so
/// (day planner design §6.1).
struct UserTap {
    fileprivate init() {}

    #if DEBUG
    /// For the tests, which have no finger. Debug builds only; the guard test allows no other use of it in the sources.
    static var simulatedForTests: UserTap { UserTap() }
    #endif
}
