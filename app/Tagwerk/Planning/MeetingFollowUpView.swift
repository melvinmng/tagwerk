import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

struct MeetingFollowUpView: View {
    private typealias Step = ConfirmedTaskBatch.Step

    @State private var model: MeetingFollowUpModel
    @State private var adding = false
    @State private var approval: Approval?
    @Environment(\.scenePhase) private var phase
    @AccessibilityFocusState private var statusFocused: Bool

    private enum Approval {
        case send(Step)
        case match(Step, TaskItem)
    }

    init(store: MeetingFollowUpStore) {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive {
            _model = State(initialValue: MeetingFollowUpModel(store: store, journal: Self.fixtureJournal))
            return
        }
        #endif
        _model = State(initialValue: MeetingFollowUpModel(store: store))
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Keep synthetic UI data out of Application Support and the device keychain.
    private static let fixtureJournal: DeviceTaskBatchJournal = {
        var key: String?
        return DeviceTaskBatchJournal(directory: URL.temporaryDirectory.appending(path: UUID().uuidString),
                                      readKey: { key }, storeKey: { key = $0 })
    }()
    #endif

    private var environment: AppEnvironment { model.store.environment }
    private var calendar: Calendar { model.store.model.calendar }

    var body: some View {
        Form {
            if phase == .active {
                if !model.store.available {
                    Text("Dieser Termin ist nicht mehr verfügbar.")
                } else {
                    status
                    if model.loaded {
                        if let receipt = model.receipt { results(receipt) }
                        else { editor }
                    } else if let record = model.record {
                        // A failed checkpoint may carry a newer outcome than the file.
                        ForEach(record.batch.steps) { step in
                            Section {
                                preview(step)
                                outcome(step, record: record)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Nachbereiten")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.busy)
        .interactiveDismissDisabled(model.busy)
        .privacySensitive()
        .onAppear { model.open() }
        .onChange(of: phase) { _, value in
            approval = nil
            if value == .active { model.open() }
        }
        .onChange(of: model.busy) { _, busy in if !busy { statusFocused = true } }
        .sheet(isPresented: $adding) {
            MeetingFollowUpActionSheet(store: model.store) { step, waiting in
                guard model.loaded, model.receipt == nil else { return }
                model.plan.steps.append(step)
                model.plan.local.waiting[step.id] = waiting
            }
        }
        .alert("Auswahl bestätigen", isPresented: Binding(
            get: { approval != nil }, set: { if !$0 { approval = nil } }
        ), presenting: approval) { request in
            switch request {
            case .send(let step):
                Button("Jetzt senden") { if phase == .active { model.send(step) } }
            case .match(let step, let item):
                Button("Treffer bestätigen") { if phase == .active { model.match(item, to: step) } }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { request in
            switch request {
            case .send(let step):
                Text(verbatim: description(step))
            case .match(let step, let item):
                Text(verbatim: description(step) + "\n\n" + matchDescription(item))
            }
        }
    }

    @ViewBuilder private var status: some View {
        if model.busy {
            ProgressView("Wird verarbeitet …")
        } else if model.failed {
            Section {
                if model.loaded {
                    Text("Vorgang fehlgeschlagen. Prüfe die Auswahl und den Status der einzelnen Aufgaben.")
                } else {
                    Text("Der gespeicherte Stand muss geprüft werden. Es wird nichts erneut gesendet.")
                }
                Button("Stand neu laden") { model.open() }
            }
            .accessibilityFocused($statusFocused)
        } else if let completed = model.receipt?.completedAt {
            Section {
                Label("Lokal abgeschlossen", systemImage: "checkmark.circle")
                    .accessibilityIdentifier(AccessibilityID.Meeting.completed)
                    .accessibilityFocused($statusFocused)
                Text(completed.formatted(date: .abbreviated, time: .shortened))
                if model.receipt?.noteID != nil { Text("Entscheidungen als eigene Notiz gesichert.") }
            }
        }
    }

    @ViewBuilder private var editor: some View {
        @Bindable var model = model
        let contacts = model.store.contacts
        let unavailable = model.plan.local.friendID.map { contacts.label(for: $0) == nil } ?? false
        Section {
            Text(model.store.start.formatted(date: .abbreviated, time: .shortened))
            if environment.modules.isEnabled(.notes) {
                TextField(form: "Entscheidungen", text: $model.plan.local.decisions, axis: .vertical)
                    .lineLimit(2...10)
                    .keyboardDoneButton()
                    .accessibilityLabel("Entscheidungen")
                    .accessibilityIdentifier(AccessibilityID.Meeting.decisions)
                if model.plan.containsAddress { Text("Bitte entferne E-Mail-Adressen.").foregroundStyle(.redText) }
            }
            if unavailable {
                Text("Die gewählte Person ist nicht verfügbar.")
                Button("Kontaktauswahl aufheben") { model.plan.local.friendID = nil }
            } else if !contacts.choices.isEmpty {
                FormChoiceRow(title: "Als getroffen eintragen", selection: $model.plan.local.friendID,
                              options: [nil] + contacts.choices.map { Optional($0.id) }) { id in
                    id.flatMap { contacts.label(for: $0) } ?? String(localized: "Niemand")
                }
                .accessibilityIdentifier(AccessibilityID.Meeting.contact)
            }
            if contacts.hasAmbiguity {
                Text("Gleichnamige Personen im selben Freundeskreis sind ausgeblendet. Ändere in „Freunde“ einen Namen oder den Kreis.")
            }
        } footer: {
            Text("Entscheidungen bleiben in einer eigenen Notiz. Die Einladung bleibt unverändert.")
        }
        Section("Aktionen") {
            ForEach(model.plan.steps) { step in
                preview(step, waiting: model.plan.local.waiting[step.id])
                Button(role: .destructive) {
                    model.plan.steps.removeAll { $0.id == step.id }
                    model.plan.local.waiting[step.id] = nil
                } label: {
                    Text("Aktion entfernen").frame(minHeight: 44)
                }
                .accessibilityValue(Text(verbatim: step.title))
            }
            Button { adding = true } label: {
                Label("Aktion hinzufügen", systemImage: "plus").frame(minHeight: 44)
            }
            .accessibilityIdentifier(AccessibilityID.Meeting.addAction)
        }
        Section {
            Button { model.confirm() } label: {
                Text("Lokal abschließen").frame(minHeight: 44)
            }
            .accessibilityIdentifier(AccessibilityID.Meeting.confirm)
            .accessibilityHint("Sichert die Auswahl einmalig. Externe Aufgaben gibst du danach einzeln frei.")
            .disabled(!model.plan.hasContent || model.plan.containsAddress || unavailable)
        } footer: {
            Text("Sichert die Auswahl einmalig. Externe Aufgaben gibst du danach einzeln frei.")
        }
    }

    @ViewBuilder private func results(_ receipt: MeetingFollowUpStore.Receipt) -> some View {
        if let progress = model.progress {
            if let pending = receipt.pending {
                Section {
                    Text("Der lokale Abschluss steht noch aus.")
                    if !pending.decisions.isEmpty && environment.modules.isEnabled(.notes) {
                        Text(verbatim: pending.decisions)
                    }
                    let contact = pending.friendID.flatMap { model.store.contacts.label(for: $0) }
                    if let contact {
                        Text(verbatim: contact)
                    } else if pending.friendID != nil {
                        Text("Die gewählte Person ist nicht verfügbar.")
                    }
                    if !progress.localSelection.isEmpty {
                        if let id = pending.friendID, contact == nil {
                            if model.store.isMissingContact(id) {
                                Button("Kontaktauswahl aufheben") { model.clearMissingContact(id) }
                            }
                            Button("Stand neu laden") { model.open() }
                        } else {
                            Button("Lokalen Abschluss erneut versuchen") { model.retryLocal() }
                        }
                    } else { Text("Prüfe die lokalen Aufgaben. Der Abschluss ist ungeklärt.") }
                }
            }
            ForEach(progress.record.batch.steps) { step in
                Section {
                    preview(step, waiting: receipt.pending?.waiting[step.id])
                    outcome(step, record: progress.record)
                    if progress.maySend(step) || progress.needsMatch(step) {
                        if !environment.canUseTaskBatchTarget(step) {
                            Text("Prüfe die Verbindung, das ursprüngliche Konto und das Ziel.")
                            Button("Stand neu laden") { model.open() }
                        } else if progress.maySend(step) {
                            Button { approval = .send(step) } label: {
                                if progress.record.retryableIDs.contains(step.id) {
                                    Text("Erneut freigeben").frame(minHeight: 44)
                                } else {
                                    Text("Zum Senden freigeben").frame(minHeight: 44)
                                }
                            }
                            .accessibilityValue(Text(verbatim: step.title))
                        } else {
                            reconcile(step)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func reconcile(_ step: Step) -> some View {
        Text("Prüfe Inhalt, Ziel und Erstellzeit in der Quelle. Bestätige nur einen eindeutigen Treffer. Ohne Treffer bleibt die Aufgabe ungeklärt.")
        Button("Quelle aktualisieren und vergleichen") { model.refresh(step) }
            .accessibilityValue(Text(verbatim: step.title))
        if model.checkedStep == step.id {
            if model.matches.isEmpty { Text("Kein passender Eintrag sichtbar.") }
            ForEach(model.matches) { item in
                Text(verbatim: matchDescription(item))
                Button("Diesem Eintrag zuordnen") { approval = .match(step, item) }
                    .accessibilityValue(Text(verbatim: item.jiraKey ?? item.id.rawValue))
                    .accessibilityHint("Speichert nur die Zuordnung auf diesem Gerät.")
            }
        }
    }

    private func matchDescription(_ item: TaskItem) -> String {
        var lines = [item.container.name, item.jiraKey ?? item.id.rawValue, item.title]
        if let notes = item.notes { lines.append(notes) }
        if let due = item.due { lines.append(due.startDate(in: calendar).formatted(date: .abbreviated, time: .omitted)) }
        lines.append(contentsOf: item.subContainers.map(\.name))
        return lines.joined(separator: "\n")
    }

    private func preview(_ step: Step, waiting: MeetingFollowUpPlan.Waiting? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: description(step))
            if let waiting {
                Text("Nachfassen am").font(.headline)
                Text(waiting.day.startDate(in: calendar), style: .date)
                if !waiting.person.isEmpty { Text(verbatim: waiting.person) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func description(_ step: Step) -> String {
        let draft = step.draft
        var lines = [draft.title]
        switch step.target {
        case .local: lines.append(String(localized: "Lokal"))
        case .reminders(let id):
            let list = environment.reminderStore.accessState == .fullAccess
                ? environment.reminderStore.lists().first { $0.id == id && $0.sourceID == step.sourceAccountID } : nil
            let account = step.sourceAccountID.map { model.store.reminderAccount($0) }
            lines.append([String(localized: "Erinnerungen"), list?.title, id, account].compactMap { $0 }.joined(separator: " · "))
        case .github(let login, let repo, let projects):
            lines.append("GitHub · " + login + " · " + repo)
            for id in projects {
                let project = environment.gitHub.projects.first { $0.id == id }
                lines.append([project?.title, id].compactMap { $0 }.joined(separator: " · "))
            }
        case .jira(let account, let project, let type, let priority, let parent, let fields):
            let source = environment.activeJiraInboxSource
            if let source, source.account.accountID == account,
               let name = source.catalog.projects.first(where: { $0.id == project })?.title {
                lines.append([source.account.site.name, source.account.displayName, name].joined(separator: " · "))
            }
            lines.append("Jira · " + account + " · " + project)
            lines.append(String(localized: "Vorgangstyp") + " · " + type)
            if let priority { lines.append(String(localized: "Priorität") + " · " + priority) }
            if let parent { lines.append(String(localized: "Übergeordnet") + " · " + parent) }
            for key in fields.keys.sorted() { lines.append(key + " · " + (fields[key] ?? "")) }
        }
        if let notes = draft.notes { lines.append(notes) }
        if let date = draft.due {
            lines.append(String(localized: "Fällig am") + " · " + date.startDate(in: calendar).formatted(date: .abbreviated, time: .omitted))
        }
        if let minutes = draft.estimateMinutes { lines.append(EstimateHours.text(minutes: minutes)) }
        if let load = step.load { lines.append(String(localized: "Anspruch (lokal)") + " · " + TaskLoadText.choiceName(load)) }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private func outcome(_ step: Step, record: TaskBatchRecord) -> some View {
        if model.active.contains(step.id) {
            ProgressView("Wird verarbeitet …")
        } else {
            switch record.outcomes[step.id] {
            case .pending: Text("Noch nicht angelegt")
            case .notCreated: Text("Nicht angelegt").foregroundStyle(.redText)
            case .unconfirmed: Text("Ergebnis ungeklärt").foregroundStyle(.orangeText)
            case .jiraCreated(let key): Text(verbatim: String(localized: "In Jira angelegt") + " · " + key)
            case .created(let id, _, let warnings):
                Text("Angelegt")
                if !warnings.isEmpty {
                    Text("Prüfe die Felder und den lokalen Anspruch der angelegten Aufgabe.")
                    Text(verbatim: id.rawValue)
                }
            case .undone: Text("Rückgängig gemacht")
            case nil: Text("Ergebnis ungeklärt")
            }
        }
    }
}
