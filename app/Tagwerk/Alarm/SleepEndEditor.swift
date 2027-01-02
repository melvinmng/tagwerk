import SwiftUI

struct SleepEndEditor: View {
    @Environment(\.dismiss) private var dismiss
    let night: Night
    let session: SleepSession
    let onSave: (SleepTrim) -> Void
    @State private var end: Date

    init(night: Night, session: SleepSession, onSave: @escaping (SleepTrim) -> Void) {
        self.night = night
        self.session = session
        self.onSave = onSave
        _end = State(initialValue: night.end)
    }

    var body: some View {
        let preview = night.shortened(to: end)
        NavigationStack {
            Form {
                if session.historyError { SleepHistoryErrorView(session: session) }
                Section {
                    LabeledContent("Beginn", value: night.start.formatted(date: .abbreviated, time: night.timeStyle))
                    LabeledContent("Bisheriges Ende", value: night.end.formatted(date: .abbreviated, time: night.timeStyle))
                    if night.showsSeconds {
                        Stepper(value: $end, in: night.start...night.end, step: 1) {
                            VStack(alignment: .leading) {
                                Text("Neues Ende")
                                Text(end.formatted(date: .abbreviated, time: .standard))
                                    .monospacedDigit().foregroundStyle(.secondaryText)
                            }
                        }
                    } else {
                        FormDateTimePicker(title: "Neues Ende", selection: $end, latest: night.end)
                    }
                    if let preview {
                        LabeledContent("Dauer", value: preview.formattedDuration)
                    } else if end <= night.start {
                        Text("Das Ende muss nach dem Beginn liegen.").foregroundStyle(.orangeText)
                    }
                } footer: {
                    Text("Wähle ein früheres Ende. Direkt nach dem Sichern kannst du die Kürzung rückgängig machen.")
                }
            }
            .navigationTitle("Schlafzeit kürzen")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        guard let trim = session.shorten(night, to: end) else { return }
                        dismiss()
                        onSave(trim)
                    }
                    .disabled(preview == nil || session.historyError || !session.nights.contains(night))
                }
            }
        }
    }
}
