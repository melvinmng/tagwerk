import SwiftUI

struct LocalHelperButton: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showing = false
    let source: LocalHelperSource

    private var title: LocalizedStringKey {
        switch source.tool {
        case .brainDump: "Brain Dump lokal gliedern"
        case .mail: "Lokal zusammenfassen"
        case .day: "Tagesübersicht lokal erklären"
        }
    }

    var body: some View {
        if environment.ai.allowsLocalHelper(source.tool), source.input() != nil {
            Button { showing = true } label: {
                Label(title, systemImage: "cpu")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Erstellt auf diesem Gerät eine Vorschau. Speichert nichts automatisch.")
            .accessibilityIdentifier("local.\(source.tool.rawValue)")
            .sheet(isPresented: $showing) { LocalPreviewSheet(source: source) }
        }
    }
}

private struct LocalPreviewSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var helper: LocalHelper?
    @State private var error: String?
    private enum Focus: Hashable { case result, error }
    @AccessibilityFocusState private var focus: Focus?
    let source: LocalHelperSource

    var body: some View {
        NavigationStack {
            List {
                if let helper, let preview = helper.preview {
                    Section {
                        Text(verbatim: preview.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityFocused($focus, equals: .result)
                        switch source {
                        case .brainDump:
                            if helper.savedNote {
                                Label("Notiz gesichert", systemImage: "checkmark")
                            } else {
                                Button("Als neue Notiz sichern") {
                                    do {
                                        try helper.confirmNote(in: environment.notes)
                                        error = nil
                                    } catch {
                                        showError(error)
                                    }
                                }
                            }
                        case .mail(let mail):
                            Button {
                                do {
                                    try helper.confirmMail()
                                    dismiss()
                                } catch {
                                    showError(error)
                                }
                            } label: {
                                if mail.notes.isEmpty { Text("Als Aufgabennotiz übernehmen") }
                                else { Text("Aufgabennotiz ersetzen") }
                            }
                        case .day:
                            EmptyView()
                        }
                    } header: {
                        if source.tool == .brainDump { Text("Notiz").foregroundStyle(.secondaryText) }
                        if let capacity = source.dayCapacity, capacity.remainingMinutes != nil {
                            Text(verbatim: CapacityText.remaining(capacity))
                        }
                    } footer: {
                        Text("Auf diesem Gerät erstellt. Prüfe den Inhalt vor der Übernahme.")
                            .foregroundStyle(.secondaryText)
                    }
                    if !preview.tasks.isEmpty {
                        Section {
                            ForEach(preview.tasks, id: \.self) { title in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(verbatim: title)
                                    if helper.savedTasks.contains(title) {
                                        Label("Aufgabe angelegt", systemImage: "checkmark")
                                    } else {
                                        Button("Lokale Aufgabe anlegen") {
                                            Task {
                                                do {
                                                    try await helper.confirmTask(title, in: environment.taskList)
                                                    error = nil
                                                } catch {
                                                    showError(error)
                                                }
                                            }
                                        }
                                        .buttonStyle(.borderless)
                                        .frame(minHeight: 44)
                                        .accessibilityLabel("Lokale Aufgabe anlegen: \(title)")
                                    }
                                }
                            }
                        } header: {
                            Text("Aufgaben").foregroundStyle(.secondaryText)
                        }
                    }
                } else if error == nil {
                    if helper?.isCurrent == false {
                        Text("Lokale Vorschau nicht mehr verfügbar.")
                    } else {
                        ProgressView("Lokale Vorschau wird erstellt …")
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.redText).accessibilityFocused($focus, equals: .error)
                }
            }
            .disabled(helper?.saving == true)
            .interactiveDismissDisabled(helper?.saving == true)
            .navigationTitle("Lokale Vorschau")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.close) {
                        helper?.cancel()
                        dismiss()
                    }
                    .disabled(helper?.saving == true)
                }
            }
            .task {
                do {
                    let request = try LocalHelper(source: source, ai: environment.ai)
                    helper = request
                    try await request.generate()
                    focus = .result
                } catch {
                    if !Task.isCancelled { showError(error) }
                }
            }
            .onDisappear { helper?.cancel() }
        }
    }

    private func showError(_ failure: Error) {
        switch failure as? LocalHelperError {
        case .contextExceeded: error = String(localized: "Das lokale Modell hat zu wenig Platz für Text und Antwort. Versuche es mit einem kürzeren Abschnitt.")
        case .saveFailed: error = String(localized: "Speichern fehlgeschlagen.")
        case .unavailable: error = String(localized: "Lokale Vorschau nicht mehr verfügbar.")
        default: error = String(localized: "Keine gültige lokale Vorschau. Es wurde nichts gesendet.")
        }
        focus = .error
    }
}
