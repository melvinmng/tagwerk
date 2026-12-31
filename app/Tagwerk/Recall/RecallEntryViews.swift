import Combine
import SwiftUI
import TagwerkCore

/// Available in module settings even if the library cannot be opened.
struct RecallWidgetSetting: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let widget = environment.recallWidget
        VStack(alignment: .leading, spacing: 6) {
            WrappingToggle("Anzahl fälliger Lernkarten im Widget zeigen", isOn: Binding(
                get: { widget.isAllowed },
                set: { widget.setEnabled($0) }
            ))
            .disabled(!widget.isAvailable)
            .accessibilityIdentifier("recall.widget")
            if widget.isAvailable {
                WrappingTextLabel.footnote("Das Widget zählt neue und fällige Karten auf diesem Gerät. Texte und Karten aus privaten oder gesperrten Notizen bleiben ausgeblendet.")
            } else {
                WrappingTextLabel.footnote("Das Widget ist auf diesem Gerät nicht verfügbar.")
            }
        }
    }
}

/// Keep the sheet on the morning stack. Its row can disappear during the last review.
struct RecallMorningSection: View {
    let day: PlanDay
    let start: () -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var clockRevision = 0

    var body: some View {
        let _ = clockRevision
        if scenePhase == .active, environment.modules.isEnabled(.recall), day == environment.recallDay,
           let count = try? environment.recall.dueCards(on: day).count, count > 0 {
            Section("Lernkarten") {
                Button {
                    guard day == environment.recallDay, (try? environment.recall.dueCards(on: day).isEmpty) == false else { return }
                    start()
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        WrappingTextLabel(text: String(localized: "Heute fällig oder neu: \(count)"), style: .headline)
                        WrappingTextLabel(text: String(localized: "Zwei Minuten üben"), color: UIColor(Color.accentColor))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .privacySensitive()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Lernkarten, zwei Minuten üben")
                .accessibilityValue(Text("Heute fällig oder neu: \(count)"))
                .accessibilityIdentifier("recall.morning")
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                clockRevision &+= 1
            }
        }
    }
}
