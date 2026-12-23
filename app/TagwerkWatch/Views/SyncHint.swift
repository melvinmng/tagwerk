import SwiftUI
import TagwerkCore

/// Pending and dropped actions are separate from the age of the snapshot.
struct SyncHint: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if store.pendingCount > 0 {
                Label("Wird übertragen, sobald das iPhone erreichbar ist (\(store.pendingCount))", systemImage: "arrow.triangle.2.circlepath")
            }
            if store.droppedCount > 0 {
                Label("Nicht übertragen (\(store.droppedCount))", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text("Kein automatischer neuer Versuch.")
                Button("Hinweis ausblenden") { store.clearDroppedNotice() }
                    .buttonStyle(.bordered)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

struct SnapshotHint: View {
    let snapshot: WatchSnapshot?

    var body: some View {
        if let snapshot {
            Text("Stand vom \(snapshot.day.startDate(in: .watch).formatted(date: .abbreviated, time: .omitted))")
                .font(.headline).foregroundStyle(.orange)
        }
        Label("Öffne Tagwerk auf dem iPhone", systemImage: "iphone").font(.footnote)
    }
}

/// "Rückgängig" for five seconds after a tap.
struct UndoRow: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        if let offer = store.undoOffer() {
            Button {
                store.undoLast()
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text("Rückgängig")
                        Text(summary(of: offer.subject)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                } icon: {
                    Image(systemName: "arrow.uturn.backward")
                }
            }
            .tint(.orange)
        }
    }

    private func summary(of subject: WatchState.UndoOffer.Subject) -> String {
        switch subject {
        case .task(let title): title
        case .habit(let name, _): name
        case .water(let milliliters): "+\(milliliters) ml"
        }
    }
}
