import SwiftUI
import TagwerkCore

struct PlaybookRunSheet: View {
    private let review: PlaybookReview?
    private let run: PlaybookRun?
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var record: TaskBatchRecord?
    @State private var selection: Set<UUID> = []
    @State private var busy = false
    @State private var active: [UUID] = []
    @State private var failure: String?
    @State private var locked = false
    @State private var undo: TaskBatchUndoPreview?
    @State private var matching: ConfirmedTaskBatch.Step?
    @AccessibilityFocusState private var approvalFocus: UUID?
    @State private var requestedFocus: UUID?
    @AccessibilityFocusState private var statusFocused: Bool

    init(review: PlaybookReview) {
        self.review = review
        run = nil
    }

    init(run: PlaybookRun) {
        review = nil
        self.run = run
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                Form {
                    overview
                    if let batch = record?.batch ?? review?.batch {
                        if batch.steps.contains(where: { $0.target != .local }) {
                            Section {
                                Text("Der Anspruch bleibt lokal. Externe Aufgaben bleiben bei einer Rücknahme bestehen.")
                                if batch.steps.contains(where: { $0.target.source.isRemote }) {
                                    Text("GitHub und Jira verwenden nach Möglichkeit das gewählte Konto als zuständige Person.")
                                }
                            }
                        }
                        ForEach(batch.steps) { step in
                            Section {
                                PlaybookTaskDetails(step: step, destination: review?.names[step.id])
                                if let record {
                                    outcome(step, in: record)
                                } else if step.target != .local {
                                    WrappingToggle("Übertragung freigeben", isOn: selected([step.id]))
                                        .accessibilityLabel("Übertragung von „\(step.title)“ freigeben")
                                        .accessibilityIdentifier("playbooks.release")
                                        .accessibilityFocused($approvalFocus, equals: step.id)
                                        .id(step.id)
                                        .task(id: requestedFocus) {
                                            guard requestedFocus == step.id else { return }
                                            approvalFocus = step.id
                                            requestedFocus = nil
                                        }
                                }
                            }
                        }
                        if !busy && !locked {
                            if let record {
                                actions(record)
                            } else if let review {
                                approvals(review, reader: reader)
                                Button { start(review) } label: {
                                    FormActionLabel("Aufgaben verbindlich anlegen", systemImage: "checkmark.circle")
                                }
                                .disabled(selection != review.external)
                                .accessibilityIdentifier("playbooks.confirm")
                            }
                        }
                    }
                }
                .onChange(of: busy) {
                    reader.scrollTo("status", anchor: .top)
                    statusFocused = true
                }
                .onChange(of: failure) {
                    if failure != nil {
                        reader.scrollTo("status", anchor: .top)
                        statusFocused = true
                    }
                }
            }
            .navigationTitle(record == nil && review != nil ? Text("Aufgaben prüfen") : Text("Ausführung"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                        .disabled(busy)
                        .accessibilityIdentifier("playbooks.close")
                }
            }
            .onAppear {
                if let run, record == nil {
                    do { record = try environment.restoreTaskBatch(run.id) }
                    catch { unavailable() }
                }
            }
            .sheet(isPresented: Binding(get: { undo != nil }, set: { if !$0 { undo = nil } })) {
                if let undo {
                    PlaybookUndoSheet(preview: undo) { remove(undo) }
                }
            }
            .sheet(item: $matching) { step in
                if let record {
                    PlaybookMatchSheet(record: record, step: step) { updated in
                        self.record = updated
                        selection.removeAll()
                        failure = nil
                        matching = nil
                    }
                }
            }
        }
    }

    @ViewBuilder private func approvals(_ review: PlaybookReview, reader: ScrollViewProxy) -> some View {
        let external = review.external
        if !external.isEmpty {
            Text("\(selection.intersection(external).count) von \(external.count) Übertragungen freigegeben")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("playbooks.approvedCount")
            if let first = review.batch.steps.first(where: { external.contains($0.id) && !selection.contains($0.id) }) {
                Button {
                    requestedFocus = first.id
                    reader.scrollTo(first.id, anchor: .center)
                } label: {
                    FormActionLabel("Zur offenen Freigabe", systemImage: "arrow.up")
                }
                .accessibilityIdentifier("playbooks.findApproval")
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let day = run?.target ?? review?.target {
                Text("Zieltermin: \(Text(day.startDate(in: calendar), style: .date))")
            }
            if let failure {
                Text(verbatim: failure).foregroundStyle(.redText)
            }
            if let record {
                let completed = record.outcomes.values.filter { $0 != .pending }.count - active.count
                Text("Bearbeitet: \(completed) von \(record.batch.steps.count)")
                Text("Angelegt: \(record.playbookCreatedCount)")
                if busy {
                    ProgressView("Aufgaben werden geprüft und angelegt …")
                    ForEach(record.batch.steps.filter { active.contains($0.id) }) { step in
                        Text(verbatim: step.title)
                    }
                }
            } else if let review, !review.previous.isEmpty {
                Text("Bereits bestätigt. Eine weitere Ausführung kann doppelte Aufgaben anlegen.")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playbooks.progress")
        .id("status")
        .accessibilityFocused($statusFocused)
    }

    @ViewBuilder private func outcome(_ step: ConfirmedTaskBatch.Step, in record: TaskBatchRecord) -> some View {
        if active.contains(step.id) {
            Label("Wird angelegt …", systemImage: "hourglass")
        } else if let result = record.outcomes[step.id] {
            PlaybookOutcome(result: result)
            if !step.hasAccountBinding {
                Text("Für diesen Schritt fehlt die Kontokennung. Senden und Abgleichen sind gesperrt.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHint(Text(verbatim: step.title))
            } else if !busy && !locked {
                if step.target != .local && record.playbookSendableIDs.contains(step.id) {
                    Toggle(isOn: selected([step.id])) {
                        if result == .pending {
                            Text("Erstmals senden")
                        } else {
                            Text("Erneut senden")
                        }
                    }
                    .accessibilityHint(Text(verbatim: step.title))
                    .accessibilityIdentifier("playbooks.resume.step")
                }
                if step.target != .local {
                    switch result {
                    case .unconfirmed, .jiraCreated:
                        Button { matching = step } label: {
                            FormActionLabel("Mit Quelle abgleichen", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityHint(Text(verbatim: step.title))
                        .accessibilityIdentifier("playbooks.match")
                    default: EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ record: TaskBatchRecord) -> some View {
        if !record.playbookSendableIDs.isEmpty {
            Section {
                if !record.playbookLocalGroup.isEmpty {
                    WrappingToggle("Alle offenen lokalen Aufgaben gemeinsam anlegen", isOn: selected(record.playbookLocalGroup))
                        .accessibilityIdentifier("playbooks.resume.local")
                }
                Button { resume(record) } label: {
                    FormActionLabel("Auswahl bestätigen und fortsetzen", systemImage: "play.circle")
                }
                .disabled(!record.canContinuePlaybook(with: selection))
                .accessibilityIdentifier("playbooks.resume")
            } footer: {
                Text("Nur ausgewählte, noch nicht gesendete oder eindeutig fehlgeschlagene Schritte werden ausgeführt.")
            }
        }
        if record.batch.steps.contains(where: { step in
            if case .created = record.outcomes[step.id] { return step.target == .local }
            return false
        }) {
            Button {
                do {
                    failure = nil
                    undo = try environment.previewTaskBatchUndo(record.batch.id)
                } catch { undoFailed() }
            } label: {
                FormActionLabel("Lokale Rücknahme prüfen", systemImage: "arrow.uturn.backward")
            }
            .accessibilityIdentifier("playbooks.undo")
        }
    }

    private func selected(_ ids: Set<UUID>) -> Binding<Bool> {
        Binding(get: { ids.isSubset(of: selection) }, set: {
            if $0 { selection.formUnion(ids) } else { selection.subtract(ids) }
        })
    }

    private func start(_ review: PlaybookReview) {
        guard !busy, record == nil, !locked, selection == review.external else { return }
        guard review.batch.steps.allSatisfy({ environment.playbookAccountMatches($0) }) else {
            failure = String(localized: "Ziel nicht verfügbar. Prüfe Konto, Projekt, Liste und Berechtigungen.")
            return
        }
        do {
            let approved = try PlaybookHistory.device.confirm(review, released: selection, at: environment.taskList.now(),
                                                             journal: DeviceTaskBatchJournal())
            record = approved
            selection = approved.pendingIDs
            resume(approved)
        } catch TaskBatchError.unsafeRetry {
            locked = true
            failure = String(localized: "Ein früherer Beleg fehlt oder ist ungeklärt. Prüfe zuerst die bisherige Ausführung für diesen Zieltag.")
        } catch {
            unavailable()
        }
    }

    private func resume(_ saved: TaskBatchRecord) {
        guard !busy, !locked, saved.canContinuePlaybook(with: selection) else { return }
        let ids = selection
        busy = true
        failure = nil
        selection = []
        Task {
            defer {
                active = []
                busy = false
            }
            do {
                // The initial approval is already durable. Use the same guarded path after a restart.
                record = try await environment.resumeTaskBatch(saved.batch.id, confirmedSteps: ids, progress: { progress in
                    record = progress.record
                    active = progress.active
                })
            } catch TaskBatchError.checkpoint(let latest) {
                record = latest
                unavailable()
            } catch TaskBatchError.unavailable(let id) {
                let title = saved.batch.steps.first { $0.id == id }?.title ?? ""
                failure = String(localized: "Ziel nicht verfügbar. Prüfe Konto, Projekt, Liste und Berechtigungen.") + " " + title
            } catch {
                unavailable()
            }
        }
    }

    private func unavailable() {
        locked = true
        failure = String(localized: "Stand nicht sicher lesbar oder geändert. Öffne den Verlauf erneut und prüfe die Aufgaben. Keine Ersatzaufträge senden.")
    }

    private func remove(_ preview: TaskBatchUndoPreview) {
        guard !busy, !locked, undo != nil else { return }
        undo = nil
        selection = []
        do {
            failure = nil
            record = try environment.undoConfirmedTasks(preview)
        } catch TaskBatchError.checkpoint(let latest) {
            record = latest
            unavailable()
        } catch { undoFailed() }
    }

    private func undoFailed() {
        failure = String(localized: "Rücknahme nicht bestätigt. Schließe offene Änderungen ab und prüfe die Auswahl erneut.")
    }
}
