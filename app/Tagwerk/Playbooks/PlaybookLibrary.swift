import SwiftUI
import TagwerkCore

struct PlaybookEntry: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Label {
                WrappingTextLabel(text: String(localized: "Playbooks"), style: .headline)
            } icon: { Image(systemName: "list.bullet.clipboard").foregroundStyle(.tint) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Playbooks")
        .accessibilityIdentifier("playbooks.open")
        .sheet(isPresented: $presented) {
            let calendar = environment.planning.calendar
            PlaybookLibrary(store: PlaybookStore(container: environment.modelContainer))
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)
                .formSheetPresentation(requiresFullHeight: true)
        }
    }
}

private struct PlaybookLibrary: View {
    let store: PlaybookStore
    @Environment(\.dismiss) private var dismiss
    @State private var templates: [PlaybookTemplate] = []
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if failed {
                    Text("Vorlagen konnten nicht geladen werden.")
                    Button("Erneut versuchen", action: reload)
                } else {
                    Section {
                        NavigationLink {
                            PlaybookEditor(store: store, original: nil)
                        } label: {
                            Label("Neue Vorlage", systemImage: "plus")
                        }
                        .accessibilityIdentifier("playbooks.new")
                    } footer: {
                        Text("Plane Schritte rund um einen Zieltermin. Vorlagen sind in verschlüsselten Backups enthalten und werden bei aktivierter iCloud-Synchronisation abgeglichen.")
                    }
                    NavigationLink {
                        PlaybookHistoryView(templates: templates)
                    } label: {
                        Label("Bisherige Ausführungen", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("playbooks.history")
                    .groupedListRow()
                    ForEach(templates) { template in
                        NavigationLink {
                            PlaybookEditor(store: store, original: template)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: template.title).font(.headline)
                                Text("Schritte: \(template.steps.count)").foregroundStyle(.secondaryText)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("playbooks.template")
                        .groupedListRow()
                    }
                }
            }
            .navigationTitle("Playbooks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear(perform: reload)
        }
    }

    private func reload() {
        do {
            templates = try store.templates()
            failed = false
        } catch {
            failed = true
        }
    }
}

private struct PlaybookEditor: View {
    let store: PlaybookStore
    let original: PlaybookTemplate?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var draft: PlaybookTemplate
    @State private var editing: PlaybookStep?
    @State private var confirmsDelete = false
    @State private var failed = false

    init(store: PlaybookStore, original: PlaybookTemplate?) {
        self.store = store
        self.original = original
        _draft = State(initialValue: original ?? PlaybookTemplate())
    }

    var body: some View {
        Form {
            Section {
                TextField(form: "Vorlagentitel", text: $draft.title, axis: .vertical)
                    .accessibilityIdentifier("playbooks.title")
                NavigationLink {
                    PlaybookPreview(template: draft, planning: environment.planning)
                } label: {
                    FormActionLabel("Vorschau", systemImage: "calendar")
                }
                .disabled(!draft.isValid)
                .accessibilityIdentifier("playbooks.preview")
            } footer: {
                if !draft.isValid { Text("Gib einen Titel ein und füge mindestens einen Schritt hinzu.") }
            }
            Section("Schritte") {
                Button { editing = PlaybookStep() } label: {
                    FormActionLabel("Schritt hinzufügen", systemImage: "plus")
                }
                .accessibilityIdentifier("playbooks.add")
                ForEach(draft.steps) { step in
                    Button { editing = step } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: step.title).font(.headline).foregroundStyle(.primary)
                            Text(verbatim: step.timing).foregroundStyle(.secondaryText)
                            Text(verbatim: step.summary).font(.subheadline).foregroundStyle(.secondaryText)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("playbooks.step")
                }
                .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }
            }
            Section {
                NavigationLink {
                    PlaybookHolidays(holidays: $draft.holidays, today: environment.planning.today)
                } label: {
                    FormChoiceLabel(title: String(localized: "Feiertage"), value: String(draft.holidays.count))
                }
            } footer: {
                Text("Nur die hier eingetragenen Tage zählen für diese Vorlage als Feiertage.")
            }
            if original != nil {
                Button("Vorlage löschen", role: .destructive) { confirmsDelete = true }
                    .confirmationDialog("Vorlage löschen?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("Löschen", role: .destructive) { save(deleting: true) }
                    }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Vorlage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(draft != (original ?? PlaybookTemplate(id: draft.id)))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SheetToolbarButton(.cancel) { dismiss() }
                    .accessibilityIdentifier("playbooks.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.save) { save() }
                    .disabled(!draft.isValid || draft == original)
                    .accessibilityIdentifier("playbooks.save")
            }
        }
        .sheet(item: $editing) { step in
            PlaybookStepEditor(step: step, isNew: !draft.steps.contains { $0.id == step.id }) { result in
                if let index = draft.steps.firstIndex(where: { $0.id == step.id }) {
                    if let result { draft.steps[index] = result } else { draft.steps.remove(at: index) }
                } else if let result {
                    draft.steps.append(result)
                }
            }
            .formSheetPresentation(requiresFullHeight: true)
        }
        .alert("Vorlage konnte nicht geändert werden.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Prüfe, ob sich die Vorlage inzwischen geändert hat, und versuche es erneut.")
        }
    }

    private func save(deleting: Bool = false) {
        do {
            if deleting, let original {
                try store.delete(original)
            } else {
                try store.save(draft, replacing: original)
            }
            dismiss()
        } catch {
            failed = true
        }
    }
}

private struct PlaybookHolidays: View {
    @Binding var holidays: Set<PlanDay>
    let today: PlanDay
    @State private var selected: PlanDay?
    @Environment(\.calendar) private var calendar

    var body: some View {
        let day = selected ?? today
        Form {
            PlaybookDatePicker(title: "Feiertag", day: Binding(get: { day }, set: { selected = $0 }))
            Button("Feiertag hinzufügen") { holidays.insert(day) }
                .disabled(holidays.contains(day))
            ForEach(holidays.sorted(), id: \.self) { holiday in
                Button(role: .destructive) { holidays.remove(holiday) } label: {
                    Label {
                        Text(holiday.startDate(in: calendar), style: .date)
                    } icon: { Image(systemName: "minus.circle") }
                }
                .accessibilityHint("Feiertag entfernen")
            }
        }
        .navigationTitle("Feiertage")
        .navigationBarTitleDisplayMode(.inline)
    }
}
