import SwiftUI

/// The page of one friend. Task 2.4 fills it (history, note, circle, rhythm, birthday); for now it names the person.
struct FriendDetailPage: View {
    let friendID: UUID
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let friend = environment.friendsStore.friend(friendID)
        List {
            Text(friend?.displayName ?? "")
        }
        .navigationTitle(friend?.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}
