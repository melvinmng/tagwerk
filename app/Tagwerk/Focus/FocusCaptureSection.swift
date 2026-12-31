import SwiftUI
import TagwerkCore

/// The section "Fokus-Timer" at the end of the "Erfassen" list: a free start, the running session and the collection.
struct FocusCaptureSection: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let focus = environment.focus
        Section {
            if let session = focus.session {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let snapshot = focus.snapshot(at: context.date) {
                        let row = FocusTimerPresentation(title: session.title, snapshot: snapshot)
                        Button { focus.isPresented = true } label: {
                            AdaptiveValueRow {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        WrappingTextLabel(text: row.title)
                                        Text(verbatim: row.status)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondaryText)
                                    }
                                } icon: {
                                    Image(systemName: row.symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                }
                            } value: {
                                if let clock = row.clock {
                                    Text(verbatim: clock).monospacedDigit().foregroundStyle(.secondaryText)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityLabel(Text(verbatim: row.title))
                        .accessibilityValue(Text(verbatim: row.accessibilityValue))
                    }
                }
            } else {
                Button { Task { await focus.requestStart(task: nil, block: nil) } } label: {
                    FormActionLabel("Frei starten", systemImage: "timer")
                }
            }
            NavigationLink {
                FocusCollectionView()
            } label: {
                LabeledContent("Sammlung") {
                    Text(verbatim: FocusTimerText.collectionSummary(summary)).foregroundStyle(.secondaryText)
                }
            }
        } header: {
            Text("Fokus-Timer").foregroundStyle(.secondaryText)
        }
    }

    private var summary: FocusCollectionSummary {
        FocusReward.summary(of: environment.focusStore.finishedSessions().compactMap(\.piece))
    }
}
