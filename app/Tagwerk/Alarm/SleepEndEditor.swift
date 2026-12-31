import SwiftUI

struct SleepEndEditor: View {
    @Environment(\.dismiss) private var dismiss
    let night: Night
    @Binding var nights: [Night]
    @State private var end: Date

    init(night: Night, nights: Binding<[Night]>) {
        self.night = night
        _nights = nights
        _end = State(initialValue: night.end)
    }

    var body: some View {
        let preview = night.shortened(to: end)
        NavigationStack {
            Form {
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
                    Text("Wähle ein früheres Ende. Nach dem Sichern kannst du die Schlafzeit nicht wieder verlängern.")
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
                        if nights.shorten(night, to: end) { dismiss() }
                    }
                    .disabled(preview == nil || !nights.contains(night))
                }
            }
        }
    }
}
