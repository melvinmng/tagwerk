import SwiftUI
import RemindersKit
import UniformTypeIdentifiers

struct CalendarAttachment: Transferable {
    let draft: EventDraft
    static var contentType: UTType { UTType(filenameExtension: "ics") ?? .data }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: contentType) { (attachment: CalendarAttachment) in
            CalendarFile.encode(attachment.draft)
        }
        .suggestedFileName("Termin.ics")
    }
}

struct CalendarImport: Identifiable {
    let id = UUID()
    let url: URL

    func read() throws -> EventDraft {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try CalendarFile.decode(try file.read(upToCount: 1_048_577) ?? Data())
    }
}

struct CalendarImportSheet: View {
    let request: CalendarImport
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft: EventDraft?
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let draft {
                    Section {
                        Text(draft.title).font(.headline)
                        if let location = draft.location { Text(location) }
                        LabeledContent("Beginn", value: draft.start.formatted(date: .abbreviated, time: draft.isAllDay ? .omitted : .shortened))
                        let last = draft.isAllDay ? draft.end.addingTimeInterval(-1) : draft.end
                        LabeledContent("Ende", value: last.formatted(date: .abbreviated, time: draft.isAllDay ? .omitted : .shortened))
                    }
                    let calendars = environment.planning.importCalendars
                    if calendars.isEmpty {
                        Text("Erlaube den Kalenderzugriff und richte einen beschreibbaren Kalender ein.")
                    } else {
                        let available = calendars.contains { $0.id == draft.calendarID }
                        Picker("Kalender", selection: Binding(get: { draft.calendarID }, set: {
                            self.draft?.calendarID = $0
                            error = nil
                        })) {
                            if !available { Text("Kalender auswählen").tag(draft.calendarID).disabled(true) }
                            ForEach(calendars) { Text($0.title).tag($0.id) }
                        }
                        if !available {
                            Text("Du kannst diesem Kalender keine Termine mehr hinzufügen. Wähle einen anderen Kalender.")
                        } else if environment.planning.containsCopy(draft) {
                            Text("Dieser Termin ist in diesem Kalender bereits vorhanden.")
                        } else {
                            Button("Zum Kalender hinzufügen") {
                                guard !saving else { return }
                                error = nil
                                AppTelemetry.client.record(.eventsImport)
                                saving = true
                                Task {
                                    do {
                                        guard let created = try await environment.planning.importEvent(draft) else {
                                            saving = false
                                            return
                                        }
                                        environment.planning.showDay(of: created)
                                        dismiss()
                                    } catch {
                                        self.error = error.localizedDescription
                                        saving = false
                                    }
                                }
                            }
                        }
                    }
                }
                if let error { Text(error) }
            }
            .disabled(saving)
            .navigationTitle("Termin importieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .task {
                do {
                    let source = request
                    var item = try await Task.detached { try source.read() }.value
                    item.calendarID = environment.planning.importCalendars.first?.id ?? ""
                    draft = item
                } catch CalendarFile.Failure.cancelled {
                    draft = nil
                    self.error = String(localized: "Dieser Termin wurde abgesagt. Du kannst ihn nicht hinzufügen. Bestehende Termine bleiben unverändert.")
                } catch {
                    self.error = String(localized: "Datei nicht lesbar. Wähle eine .ics-Datei mit einem einzelnen Termin mit Beginn und Ende ohne Wiederholung.")
                }
            }
        }
    }
}

struct SharedCalendarGuide: View {
    @Environment(AppEnvironment.self) private var environment
    var body: some View {
        List {
            Section("iCloud-Kalender teilen") {
                Text("Öffne in Apple Kalender die Kalenderliste und tippe neben einem iCloud-Kalender auf ⓘ. Wähle „Person hinzufügen“ und lege für jede Person fest, ob sie Termine bearbeiten darf.")
                Text("Nimm Einladungen in Apple Kalender an. Aktiviere den Kalender anschließend in Tagwerk und wähle ihn beim Anlegen eines Termins aus. Änderungen synchronisiert iCloud.")
            }
            Section("Kalender auf diesem Gerät") {
                ForEach(environment.planning.eventCalendars) { item in
                    LabeledContent(item.title) { Text(item.isWritable ? "Bearbeiten" : "Nur lesen") }
                }
            }
        }
        .navigationTitle("Gemeinsame Kalender")
        .navigationBarTitleDisplayMode(.inline)
    }
}
