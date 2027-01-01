import SwiftUI
import TagwerkCore

/// Each kind shows its reminder lists. Time blocks have a single list and open it directly.
/// Opening the overview leaves the saved defaults unchanged.
struct ReminderDefaultsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model: ReminderDefaultsModel?

    var body: some View {
        Form {
            if let model {
                Section {
                    ForEach(ReminderKind.allCases, id: \.self) { kind in
                        NavigationLink {
                            if kind == .timeBlock {
                                ReminderSelectionPage(model: model.list(.init(kind: kind, isAllDay: false)), subject: kind.subject,
                                                      measuresUsage: true, title: "Zeitblöcke", defaultSwitchTitle: nil, calendar: .tagwerk,
                                                      footer: String(localized: "Wird beim Einplanen eines Zeitblocks übernommen, auch bei KI-Vorschlägen. Bestehende Zeitblöcke bleiben unverändert."))
                                    .persistsReminderDefaults(model)
                            } else {
                                ReminderDefaultsKindPage(model: model, kind: kind)
                            }
                        } label: {
                            if kind == .timeBlock {
                                LabeledContent(ReminderDefaultsModel.kindTitle(kind)) {
                                    Text(verbatim: model.rowSummary(for: .init(kind: kind, isAllDay: false)))
                                        .foregroundStyle(.secondaryText)
                                }
                            } else {
                                overviewRow(for: kind, model: model)
                            }
                        }
                    }
                } footer: {
                    Text("Gilt für alles ohne eigene Erinnerungen. Kalendertermine bekommen die Liste einmal; Zeitblöcke beim Einplanen in Tagwerk.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Standard-Erinnerungen")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model == nil { model = ReminderDefaultsModel(defaults: environment.settings.reminderDefaults) }
        }
        .onChange(of: model?.defaults) { old, defaults in
            // The first value, when the model is created, is not a change.
            if old != nil, let defaults {
                environment.settings.reminderDefaults = defaults
                environment.reminderDefaultsDidChange()
            }
        }
    }

    private func overviewRow(for kind: ReminderKind, model: ReminderDefaultsModel) -> some View {
        let title = ReminderDefaultsModel.kindTitle(kind)
        let slots = ReminderDefaultsModel.slots.filter { $0.kind == kind }
        let summaries = slots.map { slot in
            (id: slot.id, label: ReminderDefaultsModel.slotTitle(slot), value: model.rowSummary(for: slot))
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title)
            ForEach(summaries, id: \.id) { summary in
                AdaptiveValueRow {
                    Text(verbatim: summary.label)
                } value: {
                    Text(verbatim: summary.value)
                }
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: ([title] + summaries.flatMap { [$0.label, $0.value] }).joined(separator: ", ")))
    }
}

/// Writes the edited defaults into the settings whenever they change. Every page of the stack that edits them applies it: a page that
/// another one covers does not update, so the overview alone would write only after the user went back to it (a change made on the
/// page on top and left by a tab switch was lost).
private struct PersistsReminderDefaults: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    let model: ReminderDefaultsModel

    func body(content: Content) -> some View {
        content.onChange(of: model.defaults) { _, defaults in
            environment.settings.reminderDefaults = defaults
            environment.reminderDefaultsDidChange()
        }
    }
}

extension View {
    fileprivate func persistsReminderDefaults(_ model: ReminderDefaultsModel) -> some View {
        modifier(PersistsReminderDefaults(model: model))
    }
}

/// The two lists of one kind: with and without a time of day (all-day for events and deadlines).
struct ReminderDefaultsKindPage: View {
    let model: ReminderDefaultsModel
    let kind: ReminderKind

    var body: some View {
        Form {
            Section {
                ForEach([false, true], id: \.self) { isAllDay in
                    let slot = ReminderDefaultsModel.Slot(kind: kind, isAllDay: isAllDay)
                    NavigationLink {
                        ReminderSelectionPage(model: model.list(slot), subject: kind.subject, measuresUsage: true, defaultSwitchTitle: nil, calendar: .tagwerk)
                            .persistsReminderDefaults(model)
                    } label: {
                        LabeledContent(ReminderDefaultsModel.slotTitle(slot)) {
                            Text(verbatim: model.rowSummary(for: slot)).foregroundStyle(.secondaryText)
                        }
                    }
                }
            } footer: {
                Text(Self.footer(for: kind))
                    .foregroundStyle(.secondaryText)
            }
            if kind == .event { EventAlarmRestoreSection() }
        }
        .navigationTitle(ReminderDefaultsModel.kindTitle(kind))
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func footer(for kind: ReminderKind) -> LocalizedStringKey {
        switch kind {
        case .event: "Tagwerk schreibt diese Liste einmal in jeden Termin deiner Kalender, den es ändern darf, und ersetzt dabei die vorhandenen Erinnerungen. Änderst oder löschst du sie später in Apple Kalender, lässt Tagwerk sie in Ruhe. Termine in schreibgeschützten Kalendern und Einladungen bekommen stattdessen Mitteilungen von Tagwerk."
        // Time blocks open the selection page directly (see the overview); this page is never shown for them.
        case .timeBlock: "Wird beim Einplanen eines Zeitblocks übernommen, auch bei KI-Vorschlägen. Bestehende Zeitblöcke bleiben unverändert."
        case .appleReminder: "Gilt für alle Apple Erinnerungen ohne eigene Erinnerungen."
        case .jiraIssue: "Gilt für alle Jira-Vorgänge ohne eigene Erinnerungen."
        case .githubIssue: "Gilt für alle GitHub-Issues ohne eigene Erinnerungen."
        case .localTask: "Gilt für alle lokalen Aufgaben ohne eigene Erinnerungen."
        case .deadline: "Gilt für alle Deadline-Termine ohne eigene Erinnerungen."
        }
    }
}

/// "Ursprüngliche Erinnerungen wiederherstellen": undoes what the default list for calendar events did to the events of the calendar.
/// It asks first, because it writes to the calendar again, and says what it did and what it left alone.
private struct EventAlarmRestoreSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var restorableCount = 0
    @State private var isConfirming = false
    @State private var isRestoring = false
    @State private var result: EventAlarmDefaults.RestoreResult?

    var body: some View {
        Section {
            // The dialog and the alert hang on the one row of the section: inside a form a section passes its modifiers on to every row.
            VStack(alignment: .leading, spacing: 8) {
                if restorableCount == 0 {
                    Text("Keine geänderten Termine").foregroundStyle(.secondaryText)
                } else {
                    Text("Termine, die Tagwerk geändert hat: \(restorableCount)").font(.headline)
                    Button { isConfirming = true } label: {
                        WrappingTextLabel(text: String(localized: "Ursprüngliche Erinnerungen wiederherstellen …"), color: UIColor(Color.accentColor))
                            .minimumTapTarget()
                    }
                    .disabled(isRestoring)
                }
            }
            .task { restorableCount = environment.eventAlarmDefaults.restorableCount() }
            .confirmationDialog("Ursprüngliche Erinnerungen wiederherstellen?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Wiederherstellen", role: .destructive) { restore() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Termine, die Tagwerk geändert hat: \(restorableCount)")
            }
            .alert("Erinnerungen wiederhergestellt", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                if let result { Text(Self.summary(of: result)) }
            }
        } footer: {
            Text("Stellt bei allen Terminen, die Tagwerk geändert hat, die Erinnerungen von vorher wieder her. Termine, deren Erinnerungen du seitdem selbst geändert hast, bleiben unverändert. Tagwerk wendet die Liste auf die wiederhergestellten Termine danach nicht erneut an.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func restore() {
        isRestoring = true
        Task {
            result = await environment.eventAlarmDefaults.restoreOriginalAlarms()
            restorableCount = environment.eventAlarmDefaults.restorableCount()
            isRestoring = false
        }
    }

    /// One line per outcome that happened; the counts stand after a colon, so no plural forms are needed.
    private static func summary(of result: EventAlarmDefaults.RestoreResult) -> String {
        var lines = [String(localized: "Wiederhergestellt: \(result.restored)")]
        if result.changedByUser > 0 { lines.append(String(localized: "Von dir geändert, unverändert: \(result.changedByUser)")) }
        if result.missing > 0 { lines.append(String(localized: "Nicht mehr im Kalender: \(result.missing)")) }
        if result.failed > 0 { lines.append(String(localized: "Nicht geschrieben, später noch einmal versuchen: \(result.failed)")) }
        return lines.joined(separator: "\n")
    }
}
