import SwiftUI
import TagwerkCore

struct MeetingPreparationView: View {
    let event: CalendarEvent
    let model: PlanningModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @State private var editor: MeetingNotes.Editor?
    @State private var failed = false

    var body: some View {
        let preparation = MeetingPreparation(environment: environment, model: model)
        List {
            if phase == .active, let briefing = preparation.briefing(for: event) {
                Section {
                    Text(verbatim: MeetingMatcher.displayText(event.title)).font(.headline).accessibilityAddTraits(.isHeader)
                    if environment.modules.isEnabled(.notes) {
                        Button {
                            editor = preparation.openNote(for: event)
                            failed = editor == nil
                        } label: {
                            FormActionLabel("Meeting-Notiz öffnen", systemImage: "square.and.pencil")
                        }
                        .accessibilityIdentifier(AccessibilityID.Meeting.note)
                        .accessibilityHint("Startet eine neue Notiz mit Agenda, Entscheidungen und offenen Punkten oder öffnet die vorhandene.")
                    }
                }
                if let linked = briefing.linked {
                    Section {
                        WrappingTextLabel(text: MeetingMatcher.displayText(linked.title))
                    } header: {
                        sectionTitle("Verknüpfte Aufgabe")
                    }
                }
                if !briefing.waiting.isEmpty {
                    Section {
                        ForEach(briefing.waiting) { row in detail(row.title, row.note) }
                    } header: {
                        sectionTitle("Jetzt nachfragen")
                    }
                }
                if let previous = briefing.previous {
                    Section("Letzte Seriennotiz") {
                        Text(verbatim: MeetingMatcher.displayText(MarkdownText.plainText(previous.text)))
                    }
                }
                if !briefing.contacts.isEmpty {
                    Section("Letzte Kontaktnotiz") {
                        ForEach(briefing.contacts) { row in detail(row.name, row.note) }
                    }
                }
                if briefing.linked == nil && briefing.waiting.isEmpty && briefing.previous == nil && briefing.contacts.isEmpty {
                    Text("Keine passenden Aufgaben oder Notizen.").foregroundStyle(.secondaryText)
                }
            } else if phase == .active {
                Text("Dieser Termin ist nicht mehr verfügbar.")
            }
        }
        .navigationTitle("Vorbereiten")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $editor) { target in
            if environment.modules.isEnabled(.notes) {
                NoteEditorView(noteID: target.id, store: environment.notes, showsAssistant: false, initialEditingLine: target.line)
            }
        }
        .alert("Die Meeting-Notiz ist nicht verfügbar.", isPresented: $failed) {
            Button("OK") {}
        }
    }

    private func sectionTitle(_ title: LocalizedStringResource) -> some View {
        WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WrappingTextLabel(text: MeetingMatcher.displayText(title), style: .headline)
            if !text.isEmpty { WrappingTextLabel(text: MeetingMatcher.displayText(text)) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// A foreground-only reminder. It needs no notifications, timer persistence or background access.
struct MeetingPreparationCard: View {
    let events: [CalendarEvent]
    let model: PlanningModel
    let open: (CalendarEvent) -> Void
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let preparation = MeetingPreparation(environment: environment, model: model)
            if let event = MeetingMatcher.upcoming(in: events.filter { preparation.canPrepare($0) }, now: model.now()) {
                Button { open(event) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Vorbereiten", systemImage: "list.bullet.clipboard").font(.headline)
                        Text(verbatim: MeetingMatcher.displayText(event.title))
                        Text(event.start, style: .time)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(AccessibilityID.Meeting.upcoming)
            }
        }
    }
}
