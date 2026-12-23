import SwiftUI
import TagwerkCore

/// Today's water as a progress bar, buttons for the quick amounts and the Digital Crown for any amount in steps of 50 ml.
struct WaterView: View {
    @Environment(WatchStore.self) private var store
    @State private var crownAmount = 250.0

    var body: some View {
        let snapshot = store.display()
        let water = snapshot?.water
        ScrollView {
            VStack(spacing: 8) {
                if store.isStale() { SnapshotHint(snapshot: snapshot) }
                if let water {
                    if !store.isStale() {
                        Text("\(WatchComplicationText.liters(milliliters: water.milliliters)) von \(WatchComplicationText.liters(milliliters: water.goalMilliliters))")
                            .font(.footnote).monospacedDigit()
                        ProgressView(value: WatchComplicationText.fraction(done: water.milliliters, goal: water.goalMilliliters))
                            .tint(.blue)
                            .accessibilityLabel("Wasser heute")
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { quickButtons(water) }.fixedSize(horizontal: true, vertical: false)
                        VStack { quickButtons(water) }
                    }
                    Text("Krone für andere Menge drehen").font(.footnote).foregroundStyle(.secondary)
                    Button {
                        store.logWater(milliliters: Int(crownAmount))
                    } label: {
                        Text("+\(Int(crownAmount)) ml erfassen")
                    }
                    .focusable()
                    .digitalCrownRotation($crownAmount, from: 50, through: 1000, by: 50, sensitivity: .medium,
                                          isContinuous: false, isHapticFeedbackEnabled: true)
                }
                SyncHint()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { UndoRow().background(.black) }
        .navigationTitle("Wasser")
    }

    private func quickButtons(_ water: WatchWater) -> some View {
        ForEach(water.quickAmounts, id: \.self) { amount in
            Button("+\(amount) ml") { store.logWater(milliliters: amount) }
        }
    }
}
