import SwiftUI

/// The page of one friend. Task 2.4 fills it (history, note, circle, rhythm, birthday); for now it names the person and offers the two
/// ways to write an entry.
struct FriendDetailPage: View {
    let friendID: UUID
    @Environment(AppEnvironment.self) private var environment
    @State private var contactTarget: FriendContactTarget?

    var body: some View {
        let friend = environment.friendsStore.friend(friendID)
        List {
            Text(friend?.displayName ?? "")
            Section {
                Button { environment.friends.markSeenToday(friendID) } label: {
                    Label("Heute gesehen", systemImage: "checkmark.circle")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailSeenToday)
                Button { contactTarget = FriendContactTarget(id: friendID) } label: {
                    Label("Kontakt festhalten …", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier(AccessibilityID.Friends.detailLogContact)
            }
        }
        .navigationTitle(friend?.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $contactTarget) { target in
            FriendContactSheet(friendID: target.id, today: environment.friends.today)
        }
    }
}
