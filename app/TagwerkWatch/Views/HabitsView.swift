import SwiftUI
import TagwerkCore

/// The habits of today. Habits that their source fulfils by itself are shown but cannot be tapped.
struct HabitsView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        let snapshot = store.display()
        List {
            if store.isStale() { SnapshotHint(snapshot: snapshot) }
            if let snapshot, !snapshot.habits.isEmpty {
                ForEach(snapshot.habits) { habit in
                    HabitRow(habit: habit)
                }
            } else if snapshot != nil && !store.isStale() {
                Text("Keine Gewohnheiten heute").foregroundStyle(.secondary)
            }
            SyncHint().listRowBackground(Color.clear)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { UndoRow().background(.black) }
        .navigationTitle("Gewohnheiten")
    }
}

private struct HabitRow: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let habit: WatchHabit

    var body: some View {
        Button {
            store.setHabit(habit)
        } label: {
            HStack(spacing: 8) {
                if typeSize < .xLarge {
                    Image(systemName: habit.symbol).frame(width: 24).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(habit.name).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if habit.isAutomatic { Text("automatisch").font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Image(systemName: habit.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(habit.done ? Color.green : Color.secondary)
            }
        }
        .disabled(habit.isAutomatic)
        .accessibilityValue(habit.done ? Text("erledigt") : Text("offen"))
    }
}
