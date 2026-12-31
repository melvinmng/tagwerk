import RemindersKit
import SwiftUI

/// Multiple choice of calendars, reminder lists or GitHub projects. `nil` selection means "use the default".
struct SourceSelectionView: View {
    let title: LocalizedStringKey
    let items: [ListInfo]
    let defaultSelection: Set<String>
    @Binding var selection: [String]?
    /// Entries that cannot be chosen here, with the note shown instead of the checkmark
    /// (the shopping list among the reminder lists).
    var lockedIDs: [String: LocalizedStringKey] = [:]

    enum Source {
        case calendars, reminders, projects

        var supportsBulkSelection: Bool {
            switch self {
            case .calendars, .reminders: true
            case .projects: false
            }
        }
    }
    var source: Source = .calendars
    var reloading = false
    var onReload: (() -> Void)?

    @State private var onlyActive = false
    @State private var query = ""
    @State private var pendingDeactivation: Set<String>?

    var body: some View {
        if source != .projects && !items.isEmpty {
            sourceList
                .adaptiveListSearch(text: $query, prompt: Text("Quellen suchen"))
                .autocorrectionDisabled()
        } else {
            sourceList
        }
    }

    private var sourceList: some View {
        let selected = current
        let rows = visibleRows
        return List {
            if rows.availableCount > 0 {
                Section {
                    Text("\(rows.activeCount) von \(rows.availableCount) aktiv").font(.headline)
                    AdaptiveSegments(title: "Anzeige", selection: $onlyActive, options: [false, true]) {
                        $0 ? Text("Aktiv") : Text("Alle")
                    }
                    if onlyActive && rows.activeCount == 0 && !rows.isSearching {
                        Button("Alle anzeigen") { onlyActive = false }
                    }
                }
            }
            if source.supportsBulkSelection && !rows.selectable.isEmpty {
                bulkActions(rows)
            }
            if rows.isSearching && rows.selectable.isEmpty && rows.fixed.isEmpty {
                Text("Keine Quellen gefunden.").foregroundStyle(.secondaryText)
            }
            ForEach(rows.selectable) { item in
                FormSelectionRow(title: Text(item.title), color: Color(hex: item.colorHex) ?? .accentColor,
                                 isSelected: selected.contains(item.id)) {
                    toggle(item.id)
                }
            }
            if !rows.fixed.isEmpty {
                Section {
                    ForEach(rows.fixed) { item in
                        if let note = lockedIDs[item.id] {
                            HStack(spacing: 10) {
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .accessibilityHidden(true)
                                AdaptiveValueRow {
                                    Text(item.title).fixedSize(horizontal: false, vertical: true)
                                } value: {
                                    Text(note).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(minHeight: 44)
                            .foregroundStyle(.secondaryText)
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text("Fest vorgegeben").foregroundStyle(.secondaryText)
                }
            }
        }
        .overlay {
            if items.isEmpty {
                switch source {
                case .calendars:
                    emptySource("Keine Kalender", symbol: "calendar",
                                detail: "Prüfe den Kalenderzugriff und deine Kalender in der Kalender-App.")
                case .reminders:
                    emptySource("Keine Erinnerungslisten", symbol: "checklist",
                                detail: "Prüfe den Zugriff auf Erinnerungen und deine Listen in der Erinnerungen-App.")
                case .projects:
                    emptySource("Keine GitHub-Projekte", symbol: "rectangle.3.group",
                                detail: "Prüfe die GitHub-Anmeldung und die Freigabe deiner Projekte.")
                }
            }
        }
        .navigationTitle(title)
        .alert("Sichtbare Quellen deaktivieren?", isPresented: Binding(
            get: { pendingDeactivation != nil },
            set: { if !$0 { pendingDeactivation = nil } }
        ), presenting: pendingDeactivation) { confirmedIDs in
            Button("Deaktivieren", role: .destructive) {
                if let updated = visibleRows.deactivatingVisible(confirmedIDs: confirmedIDs) {
                    selection = updated
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { confirmedIDs in
            Text("\(confirmedIDs.count) sichtbare Quellen werden in Tagwerk deaktiviert.")
        }
    }

    private func bulkActions(_ rows: SourceSelectionRows) -> some View {
        Section {
            Button {
                if let updated = visibleRows.activatingVisible(requestedIDs: rows.activatableIDs) {
                    selection = updated
                }
            } label: {
                Text("Aktivieren (\(rows.activatableIDs.count))").fixedSize(horizontal: false, vertical: true)
            }
            .disabled(rows.activatableIDs.isEmpty)
            .accessibilityIdentifier(AccessibilityID.SettingsSources.activateVisible)

            Button {
                pendingDeactivation = rows.deactivatableIDs
            } label: {
                Text("Deaktivieren (\(rows.deactivatableIDs.count))").fixedSize(horizontal: false, vertical: true)
            }
            .disabled(rows.deactivatableIDs.isEmpty)
            .accessibilityIdentifier(AccessibilityID.SettingsSources.deactivateVisible)
        } header: {
            Text("Sichtbare Quellen").foregroundStyle(.secondaryText)
        }
    }

    private func emptySource(_ title: LocalizedStringResource, symbol: String, detail: LocalizedStringResource) -> some View {
        ContentUnavailableView {
            VStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.largeTitle.weight(.medium))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                WrappingTextLabel(text: String(localized: title), style: .title2, bold: true, alignment: .center)
                    .accessibilityAddTraits(.isHeader)
            }
        } description: {
            WrappingTextLabel(text: String(localized: detail), color: UIColor(Color.secondaryText), alignment: .center)
                .frame(maxWidth: 420)
        } actions: {
            if let onReload {
                if reloading {
                    ProgressView("Projekte werden geladen …")
                } else {
                    Button(action: onReload) {
                        Label("Erneut laden", systemImage: "arrow.clockwise")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 34)
                    }
                    .secondaryFormAction()
                }
            }
        }
    }

    private var current: Set<String> {
        selection.map(Set.init) ?? defaultSelection
    }

    private var visibleRows: SourceSelectionRows {
        SourceSelectionRows(items: items, selectedIDs: current, lockedIDs: Set(lockedIDs.keys),
                            onlyActive: onlyActive, query: source == .projects ? "" : query)
    }

    private func toggle(_ id: String) {
        var updated = current
        if updated.contains(id) { updated.remove(id) } else { updated.insert(id) }
        selection = updated.sorted()
        switch source {
        case .calendars: AppTelemetry.client.record(.sourcesCalendars)
        case .reminders: AppTelemetry.client.record(.sourcesReminders)
        case .projects: AppTelemetry.client.record(.sourcesGithub)
        }
    }
}

struct SourceSelectionRows {
    let activeCount: Int
    let availableCount: Int
    let selectable: [ListInfo]
    let fixed: [ListInfo]
    let isSearching: Bool
    let activatableIDs: Set<String>
    let deactivatableIDs: Set<String>
    private let selectedIDs: Set<String>

    init(items: [ListInfo], selectedIDs: Set<String>, lockedIDs: Set<String>, onlyActive: Bool, query: String) {
        self.selectedIDs = selectedIDs
        let available = items.filter { !lockedIDs.contains($0.id) }
        let active = available.filter { selectedIDs.contains($0.id) }
        availableCount = available.count
        activeCount = active.count

        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = !name.isEmpty
        let matchesName: (ListInfo) -> Bool = { name.isEmpty || $0.title.localizedStandardContains(name) }
        selectable = (onlyActive ? active : available).filter(matchesName)
        fixed = items.filter { lockedIDs.contains($0.id) && matchesName($0) }
        let visibleIDs = Set(selectable.map(\.id))
        activatableIDs = visibleIDs.subtracting(selectedIDs)
        deactivatableIDs = visibleIDs.intersection(selectedIDs)
    }

    func activatingVisible(requestedIDs: Set<String>) -> [String]? {
        let targets = activatableIDs.intersection(requestedIDs)
        guard !targets.isEmpty else { return nil }
        return selectedIDs.union(targets).sorted()
    }

    func deactivatingVisible(confirmedIDs: Set<String>) -> [String]? {
        let targets = deactivatableIDs.intersection(confirmedIDs)
        guard !targets.isEmpty else { return nil }
        return selectedIDs.subtracting(targets).sorted()
    }
}

/// Observe access and items together, including while a deep-linked picker stays open.
struct DeviceSourcesView: View {
    enum Kind { case calendars, deadlineCalendars, reminders }

    @Environment(AppEnvironment.self) private var environment
    let kind: Kind
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    @State private var importing = false
    @State private var request: CalendarImport?

    var body: some View {
        let sources = environment.deviceSources
        let reminders = kind == .reminders
        let access = reminders ? sources.reminderAccess : sources.calendarAccess
        Group {
            if access == .fullAccess {
                picker(items: reminders ? sources.reminderLists : sources.calendars)
            } else {
                ContentUnavailableView {
                    if reminders {
                        Label("Kein Zugriff auf Erinnerungen", systemImage: "checklist")
                    } else {
                        Label("Kein Zugriff auf den Kalender", systemImage: "calendar")
                    }
                } actions: {
                    switch access {
                    case .notDetermined:
                        Button("Erlauben") {
                            Task {
                                if reminders { await environment.requestAccess(for: .reminders) }
                                else { await environment.requestCalendarAccess() }
                            }
                        }
                    case .denied, .writeOnly:
                        Button("Einstellungen öffnen") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    case .restricted: Text("Eingeschränkt")
                    case .fullAccess: EmptyView()
                    }
                }
            }
        }
        .task { await environment.refreshDeviceSources() }
    }

    @ViewBuilder private func picker(items: [ListInfo]) -> some View {
        @Bindable var settings = environment.settings
        switch kind {
        case .deadlineCalendars:
            SourceSelectionView(title: "Deadline-Kalender", items: items, defaultSelection: [],
                                selection: $settings.deadlineCalendarIDs)
        case .reminders:
            SourceSelectionView(title: "Erinnerungslisten", items: items, defaultSelection: Set(items.map(\.id)),
                                selection: $settings.selectedReminderListIDs,
                                lockedIDs: settings.shoppingListID.map { [$0: "Einkaufsliste"] } ?? [:],
                                source: .reminders)
        case .calendars:
            SourceSelectionView(title: "Kalender", items: items,
                                defaultSelection: CalendarSelection.defaultSelected(items),
                                selection: $settings.selectedCalendarIDs)
                .toolbar {
                    Menu {
                        NavigationLink("Gemeinsame Kalender") { SharedCalendarGuide() }
                        Button("Termin importieren …") { importing = true }
                    } label: { Label("Kalenderoptionen", systemImage: "ellipsis.circle") }
                    Button("Kalender hinzufügen", systemImage: "plus") { adding = true }
                }
                .fileImporter(isPresented: $importing, allowedContentTypes: [CalendarAttachment.contentType]) { result in
                    if let url = try? result.get() { request = CalendarImport(url: url) }
                }
                .sheet(item: $request) { CalendarImportSheet(request: $0) }
                .sheet(isPresented: $adding) {
                    CalendarCreationSheet { _ in Task { await environment.refreshDeviceSources() } }
                }
        }
    }
}

struct CalendarCreationSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let created: (ListInfo) -> Void

    var body: some View {
        AddCalendarSheet(accounts: environment.gateway.calendarAccounts()) { name, accountID in
            let calendar = try environment.gateway.createCalendar(named: name, accountID: accountID)
            // A nil selection follows the defaults, including newly created calendars.
            if let selected = environment.settings.selectedCalendarIDs {
                environment.settings.selectedCalendarIDs = Set(selected).union([calendar.id]).sorted()
            }
            created(calendar)
            Task { await environment.planning.reload() }
        }
    }
}

private struct AddCalendarSheet: View {
    @Environment(\.dismiss) private var dismiss
    let accounts: [EventKitGateway.CalendarAccount]
    let create: (String, String) throws -> Void
    @State private var name = ""
    @State private var accountID: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Kalendername")
                        .font(.subheadline.weight(.medium))
                        .accessibilityHidden(true)
                    TextField("Kalendername", text: $name, prompt: Text("z. B. Privat").foregroundStyle(.secondaryText))
                        .accessibilityLabel("Kalendername")
                }
                if accounts.isEmpty {
                    Text("Keine Kalenderquelle verfügbar").foregroundStyle(.secondaryText)
                } else {
                    FormChoiceRow(title: "Konto", selection: $accountID, options: accounts.map { Optional($0.id) }) { id in
                        accounts.first { $0.id == id }?.title ?? "–"
                    }
                }
                if let errorMessage { Text(errorMessage).foregroundStyle(.redText) }
            }
            .navigationTitle("Neuer Kalender")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if accountID == nil { accountID = accounts.first?.id } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.create) {
                        guard let accountID else { return }
                        AppTelemetry.client.record(.eventsCreate)
                        do {
                            try create(name, accountID)
                            dismiss()
                        } catch {
                            errorMessage = TaskListModel.message(for: error)
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || accountID == nil)
                }
            }
        }
    }
}
