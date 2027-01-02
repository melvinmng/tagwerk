import SwiftUI
import TagwerkCore

/// Only a presentation directly over the plan can hand off to the root timer sheets.
struct PlanEntryPresentation: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    @Binding var entry: DayEntry?
    let model: PlanningModel
    let onShowTask: (TaskID) -> Void
    @State private var selection: StudyBlockFocus?

    func body(content: Content) -> some View {
        content.sheet(item: $entry, onDismiss: startSelection) { item in
            EntrySheet(entry: item, model: model, onShowTask: onShowTask, onStudyFocus: { selection = $0 })
        }
    }

    private func startSelection() {
        guard let selection else { return }
        self.selection = nil
        Task { await selection.start(using: environment.deadlineCapacity, focus: environment.focus) }
    }
}

struct StudyBlockFocusSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @State private var selection: StudyBlockFocus?
    @State private var failed = false
    let event: CalendarEvent
    let onStart: (StudyBlockFocus) -> Void

    var body: some View {
        if phase == .active, StudyBlockFocus.canOffer(event, in: environment.planning), environment.focus.canStartStudy {
            Section {
                VStack(alignment: .leading) {
                    action
                }
                .task(id: event) {
                    guard selection?.event != event else { return }
                    failed = false
                    let result = try? await StudyBlockFocus.resolve(event, using: environment.deadlineCapacity)
                    guard !Task.isCancelled else { return }
                    selection = result
                    failed = result == nil
                }
            }
        }
    }

    @ViewBuilder private var action: some View {
        if let selection, selection.event == event {
            Button { onStart(selection) } label: {
                FormActionLabel("Lernfokus starten", systemImage: "timer")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Lernfokus starten")
            .accessibilityHint(selection.session.allocation.cards == nil
                ? Text("Nach dem Fokus kannst du den Abruf für diese Lerneinheit bewerten.")
                : Text("Öffnet die Lernkarten für diesen Block."))
            .accessibilityIdentifier("study.block.startFocus")
        } else if failed {
            Text("Bitte prüfe den Lernplan erneut.")
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ProgressView("Lernplan wird berechnet …")
        }
    }
}
