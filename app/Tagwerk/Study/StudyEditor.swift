import RemindersKit
import SwiftUI
import TagwerkCore

struct StudyEditorTarget: Identifiable {
    let id = UUID()
    var original: StudyGoalArchive?
    var unit: StudyUnit?
    var editsUnit = false
    var initialScopes: [StudyGoalScope] = []
}

struct StudyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @State private var chosenEvent: CalendarEvent?
    @State private var useManualDate = false
    private let target: StudyEditorTarget
    private let store: StudyGoalStore
    @State private var title: String
    @State private var prompt: String
    @State private var deadline: Date
    @State private var buffer: String
    @State private var initial: String
    @State private var review: String
    @State private var scopes: [StudyGoalScope]
    @State private var firstSeconds: Int
    @State private var repeatSeconds: Int
    @State private var failed = false
    @State private var removing = false

    init(target: StudyEditorTarget, store: StudyGoalStore) {
        self.target = target
        self.store = store
        let goal = target.original?.goal
        _scopes = State(initialValue: goal?.scopes ?? target.initialScopes)
        _firstSeconds = State(initialValue: goal?.cardPace?.initialSeconds ?? 45)
        _repeatSeconds = State(initialValue: goal?.cardPace?.reviewSeconds ?? 20)
        _title = State(initialValue: target.editsUnit ? target.unit?.title ?? "" : goal?.title ?? "")
        _prompt = State(initialValue: target.unit?.prompt ?? "")
        _buffer = State(initialValue: String(goal?.bufferDays ?? 0))
        _initial = State(initialValue: String(target.unit?.initialMinutes ?? 30))
        _review = State(initialValue: String(target.unit?.reviewMinutes ?? 5))
        switch goal?.exam {
        case .manual(let day): _deadline = State(initialValue: day.startDate(in: .tagwerk))
        case .event(let event):
            _deadline = State(initialValue: StudyReadWindow.supports(event.start, calendar: .tagwerk) ? event.start : .now)
        case nil: _deadline = State(initialValue: Calendar.tagwerk.date(byAdding: .day, value: 1, to: .now) ?? .now)
        }
    }

    private var valid: Bool {
        guard title.contains(where: { !$0.isWhitespace }) else { return false }
        if target.editsUnit {
            return (Int(initial) ?? 0) > (target.unit?.preparedMinutes ?? 0) && (Int(review) ?? 0) > 0
        }
        return (Int(buffer) ?? -1) >= 0
    }

    private var canDelete: Bool { target.editsUnit ? target.unit != nil : target.original != nil }

    private var deleteConfirmation: Text {
        target.editsUnit ? Text("Einheit mit allen Bewertungen löschen?") : Text("Lernziel mit allen Einheiten und Bewertungen löschen?")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Titel", text: $title, axis: .vertical)
                        .accessibilityIdentifier("study.title")
                    if target.editsUnit {
                        TextField("Frage zum Abruf (optional)", text: $prompt, axis: .vertical)
                    }
                }
                if target.editsUnit { unitFields } else { goalFields }
                if !target.editsUnit, environment.modules.isEnabled(.recall) {
                    Section {
                        NavigationLink {
                            LearningScopePicker(selected: $scopes)
                        } label: {
                            Label("Lernstoff auswählen (\(scopes.count))", systemImage: "square.stack.3d.up")
                        }
                        .accessibilityIdentifier("study.scopes")
                        if !scopes.isEmpty {
                            Stepper("Neue Karte: \(firstSeconds) Sek.", value: $firstSeconds, in: 1...3600)
                            Stepper("Wiederholung: \(repeatSeconds) Sek.", value: $repeatSeconds, in: 1...3600)
                        }
                    } footer: {
                        Text("Jede Karte zählt nur einmal, auch wenn sie in mehreren Prüfungen vorkommt.")
                    }
                }
                if canDelete {
                    Button(role: .destructive) { removing = true } label: {
                        if target.editsUnit { Text("Einheit löschen") } else { Text("Lernziel löschen") }
                    }
                }
            }
            .navigationTitle(target.editsUnit ? Text("Lerneinheit") : Text("Lernziel"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) { save() }.disabled(!valid)
                        .accessibilityIdentifier("study.save")
                }
            }
            .confirmationDialog(deleteConfirmation, isPresented: $removing, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) { save(delete: true) }
                Button("Abbrechen", role: .cancel) {}
            }
            .alert("Änderung nicht gespeichert", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Prüfe deine Eingaben. Falls das Lernziel inzwischen geändert wurde, öffne es erneut.")
            }
        }
    }

    private var linked: Bool {
        if chosenEvent != nil { return true }
        if case .event = target.original?.goal.exam { return !useManualDate }
        return false
    }

    private var goalFields: some View {
        Section {
            NavigationLink {
                StudyDeadlinePicker(date: deadline) { event in
                    chosenEvent = event
                    useManualDate = false
                    deadline = event.start
                }
            } label: { Label("Fristtermin auswählen", systemImage: "calendar") }
            if linked {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Verknüpfter Prüfungstermin")
                    if let chosenEvent, phase == .active, environment.planning.calendarStore.calendarAccessState == .fullAccess {
                        Text(verbatim: chosenEvent.title)
                    }
                    if chosenEvent == nil, case .event(let reference) = target.original?.goal.exam,
                       !StudyReadWindow.supports(reference.start, calendar: .tagwerk) {
                        Text("Prüfungsdatum ungültig. Wähle einen neuen Termin oder ein manuelles Datum.")
                            .foregroundStyle(.orangeText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(verbatim: deadline.formatted(date: .abbreviated, time: chosenEvent?.isAllDay == false ? .shortened : .omitted))
                    }
                }
                Button("Manuelles Datum verwenden") {
                    chosenEvent = nil
                    useManualDate = true
                }
            } else {
                VStack(alignment: .leading) {
                    Text("Prüfungsdatum").accessibilityHidden(true)
                    DatePicker("Prüfungsdatum", selection: $deadline, displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.calendar, .tagwerk)
                        .accessibilityLabel("Prüfungsdatum")
                }
            }
            numberField("Puffertage vor der Prüfung", text: $buffer)
        } footer: {
            Text("Der Prüfungstag und die Puffertage bleiben lernfrei. Gib für den Puffer eine ganze Zahl ab 0 ein.")
        }
    }

    private var unitFields: some View {
        Section {
            numberField("Erstes Lernen in Minuten", text: $initial)
            numberField("Je Wiederholung in Minuten", text: $review)
        } footer: {
            Text("Gib ganze Minuten ab 1 ein. Der erste Abruf gehört zum ersten Lernen.")
        }
    }

    private func numberField(_ label: LocalizedStringKey, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).accessibilityHidden(true)
            TextField(label, text: text)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(Text(label))
        }
    }

    private func save(delete: Bool = false) {
        do {
            if target.editsUnit, let original = target.original {
                var goal = original.goal
                if delete, let unit = target.unit {
                    goal.units.removeAll { $0.id == unit.id }
                } else {
                    guard valid, let initial = Int(initial), let review = Int(review) else { return }
                    var unit = target.unit ?? StudyUnit(title: title, initialMinutes: initial, reviewMinutes: review)
                    unit.title = title
                    unit.prompt = prompt.isEmpty ? nil : prompt
                    unit.initialMinutes = initial
                    unit.reviewMinutes = review
                    if let index = goal.units.firstIndex(where: { $0.id == unit.id }) {
                        goal.units[index] = unit
                    } else {
                        goal.units.append(unit)
                    }
                }
                try store.save(goal, replacing: original)
            } else if delete, let original = target.original {
                try store.delete(original)
            } else {
                guard valid, let buffer = Int(buffer) else { return }
                let exam = StudyExam.manual(PlanDay(date: deadline, calendar: .tagwerk))
                var goal = target.original?.goal ?? StudyGoal(title: title, exam: exam, units: [])
                goal.title = title
                goal.bufferDays = buffer
                if environment.modules.isEnabled(.recall) {
                    goal.scopes = scopes.isEmpty ? nil : scopes
                    goal.cardPace = scopes.isEmpty ? nil : StudyCardPace(initialSeconds: firstSeconds, reviewSeconds: repeatSeconds)
                }
                if !linked { goal.exam = exam }
                try store.save(goal, replacing: target.original, deadline: chosenEvent) { event in
                    phase == .active && StudyDeadlines(planning: environment.planning).contains(event)
                }
            }
            dismiss()
        } catch { failed = true }
    }
}
