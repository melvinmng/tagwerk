import SwiftUI
import TagwerkCore
import Speech
import AVFoundation
import CoreMotion

extension WakeChallenge {
    var symbol: String {
        switch self {
        // The system menu reads square.grid.3x3.fill as "Small Grid" in place of the action title.
        case .colors: "square.grid.3x3.middle.filled"
        case .typing: "keyboard"
        case .math: "plus.forwardslash.minus"
        case .symbol: "questionmark.square"
        case .memory: "square.grid.2x2"
        case .steps: "figure.walk"
        case .code: "barcode.viewfinder"
        case .shake: "iphone.radiowaves.left.and.right"
        case .photo: "camera"
        case .squat: "figure.strengthtraining.traditional"
        case .hunt: "viewfinder"
        case .beat: "waveform"
        }
    }
}

enum WakeFireText {
    static func day(_ fire: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: fire)).day
        if let days, (0...3).contains(days) {
            return days == 0 ? String(localized: "heute") : String(localized: "in \(days) Tagen")
        }
        return fire.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }

    static func remaining(_ fire: Date, now: Date) -> String {
        let minutes = max(1, Int(ceil(fire.timeIntervalSince(now) / 60)))
        let duration = Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
        return String(localized: "Noch \(duration)")
    }

    static func detail(_ fire: Date, now: Date) -> String {
        day(fire, now: now) + " · " + fire.formatted(date: .omitted, time: .shortened)
    }
}

struct WakeCard: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            card(at: context.date)
        }
    }

    private func card(at now: Date) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "alarm.fill")
                .font(.title2)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.orangeText)
                .frame(width: 48, height: 48)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Wecker").font(.headline)
                let next = WakeStore.shared.next()
                let follow = WakeStore.shared.nextFollowUp(after: now)
                if WakeStore.shared.warning != nil {
                    Label("Wecker prüfen", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orangeText)
                } else if let follow, follow.date < (next?.1 ?? .distantFuture) {
                    Text(follow.date, style: .time).font(.title.bold()).monospacedDigit()
                    Text(follow.title).font(.subheadline).foregroundStyle(.secondaryText)
                } else if let (plan, fire) = next {
                    Text(fire, style: .time).font(.title.bold()).monospacedDigit()
                    Text(WakeFireText.day(fire, now: now) + " · " + plan.title)
                        .font(.subheadline).foregroundStyle(.secondaryText)
                } else {
                    Text(WakeStore.shared.plans.isEmpty ? String(localized: "Ersten Wecker einrichten") : String(localized: "Kein Alarm geplant"))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

struct WakeList: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @State private var draft: WakePlan?
    @State private var query = ""
    @State private var selecting = false
    @State private var tomorrowDraft: WakePlan?
    @State private var selection: [UUID: Date] = [:]
    @State private var skipping = false
    @State private var alarmFailure: String?
    @State private var switching: UUID?
    private let store = WakeStore.shared

    var body: some View {
        TimelineView(.everyMinute) { context in
            alarmList(at: context.date)
        }
    }

    /// Keep a pending follow-up cancellable even when another alarm rings first.
    static func header(regular: Date?, follow: WakeStore.FollowUp?, hasWarning: Bool)
        -> (regular: Date?, follow: WakeStore.FollowUp?) {
        let earlier = regular.flatMap { $0 <= (follow?.date ?? .distantFuture) ? $0 : nil }
        return (hasWarning ? nil : earlier, follow)
    }

    private func alarmList(at now: Date) -> some View {
        let entries = WakeListEntry.ordered(store.plans, after: now)
        let results = WakeListSearch(entries, query: query)
        let visibleSelection = results.visibleSelection(selection)
        let hiddenIDs = Set(selection.keys).subtracting(visibleSelection.keys)
        let (regular, follow) = Self.header(regular: entries.first?.fire, follow: store.nextFollowUp(after: now),
                                            hasWarning: store.warning != nil)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let tomorrowPlan = store.next(on: tomorrow)?.0
        return List {
            if let warning = store.warning {
                Section {
                    Label {
                        WrappingTextLabel(text: warning.localizedDescription, color: UIColor(Color.orangeText), bold: true)
                    } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orangeText) }
                    if warning == .permission {
                        Button("Einstellungen öffnen") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    } else {
                        Button("Erneut prüfen") { Task { await store.restoreSeries() } }
                            .disabled(store.busy)
                    }
                }
            }
            if !selecting, regular != nil || follow != nil {
                Section {
                    if let regular {
                        DaylightHeader(title: String(localized: "Nächster Alarm"), detail: WakeFireText.remaining(regular, now: now))
                    }
                    if let follow {
                        DaylightHeader(title: follow.title, detail: WakeFireText.detail(follow.date, now: now))
                        cancelFollowUpButton(follow)
                    }
                } footer: {
                    if store.warning == nil, let checked = store.lastVerified {
                        let time = checked.formatted(date: Calendar.current.isDate(checked, inSameDayAs: now) ? .omitted : .abbreviated,
                                                     time: .shortened)
                        Label {
                            WrappingTextLabel(text: String(localized: "Weckzeiten mit iOS abgeglichen · \(time)"),
                                              style: .footnote, color: UIColor(Color.secondaryText), identifier: "wake.verified")
                        } icon: { Image(systemName: "checkmark.circle").accessibilityHidden(true) }
                        .foregroundStyle(.secondaryText)
                    }
                }
            }
            ForEach(results.entries) { entry in
                Section {
                    let plan = entry.plan
                    let fire = entry.fire
                    if selecting {
                        alarmRow(plan, fire: fire, now: now)
                            .disabled(fire == nil && selection[plan.id] == nil)
                    } else {
                        alarmRow(plan, fire: fire, now: now)
                            .contextMenu {
                                Button("Duplizieren", systemImage: "plus.square.on.square") {
                                    draft = plan.duplicate()
                                }
                                if let fire {
                                    Button("Nächsten Alarm überspringen", systemImage: "forward.end") {
                                        skip([plan.id: fire])
                                    }
                                    .disabled(store.busy)
                                }
                                if tomorrowPlan?.id == plan.id {
                                    Button("Nur morgen ändern", systemImage: "calendar.badge.clock") {
                                        tomorrowDraft = plan.editingOccurrence(on: tomorrow)
                                    }
                                }
                                deleteAlarm(plan)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) { deleteAlarm(plan) }
                    }
                }
            }
            if results.hasNoMatches {
                ContentUnavailableView("Keine passenden Wecker", systemImage: "magnifyingglass")
                    .listRowBackground(Color.clear)
            } else if entries.isEmpty {
                Section {
                    Button { draft = WakePlan() } label: {
                        DaylightHeader(title: String(localized: "Neuer Wecker"),
                                       detail: String(localized: "Uhrzeit, Wiederholung und Challenges"))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Neuer Wecker")
                    .accessibilityHint("Uhrzeit, Wiederholung und Challenges")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            if selecting {
                Section {
                    Text("Pro Wecker wird nur der nächste Alarm übersprungen. Einmalige Wecker werden ausgeschaltet.")
                        .foregroundStyle(.secondaryText)
                }
            }
            if !selecting {
                NavigationLink { SleepView() } label: {
                    Label {
                        WrappingTextLabel(text: String(localized: "Schlaf & Geräusche"))
                    } icon: { Image(systemName: "moon.stars.fill") }
                }
                .accessibilityLabel("Schlaf & Geräusche")
                DisclosureGroup {
                    WrappingTextLabel.footnote("Prüfe in den iOS-Einstellungen unter „Töne & Haptik“ den Regler „Klingelton und Hinweise“. In der Challenge gilt die Medienlautstärke.")
                    WrappingTextLabel.footnote("Wenn Tagwerk ausgeblendet oder durch eine eigene iOS-App-Sperre geschützt ist, kann der Wecker trotz bestätigter Weckzeit ausbleiben. Die normale Bildschirmsperre ist davon unabhängig.")
                    WrappingTextLabel.footnote("Stelle einen zweiten Wecker mit ein paar Minuten Abstand. Bei gleichzeitigem Start entscheidet iOS, welcher Wecker klingelt.")
                } label: {
                    FormActionLabel("Wenn der Wecker stumm bleibt", systemImage: "speaker.badge.exclamationmark")
                }
                .accessibilityIdentifier("wake.soundHelp")
            }
            if let error = store.error, error != store.warning?.localizedDescription {
                Text(error).foregroundStyle(.redText)
            }
        }
        .navigationTitle("Wecker")
        .adaptiveListSearch(text: $query, prompt: Text("Name oder Uhrzeit"))
        .onChange(of: hiddenIDs) {
            guard !hiddenIDs.isEmpty else { return }
            selection = visibleSelection
            if !skipping, !hiddenIDs.isSubset(of: entries.map(\.id)) {
                alarmFailure = String(localized: "Veraltete Weckzeiten wurden abgewählt. Bitte prüfe die Auswahl.")
            }
        }
        .toolbar {
            if selecting {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { selection.removeAll(); selecting = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Überspringen") { skip(visibleSelection) }
                        .disabled(visibleSelection.isEmpty || store.busy)
                }
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if results.entries.first?.fire != nil {
                        Button("Auswählen") { selecting = true }
                    }
                    Menu {
                        Button {
                            tomorrowDraft = tomorrowPlan?.editingOccurrence(on: tomorrow) ?? WakePlan(date: tomorrow)
                        } label: {
                            Label(tomorrowPlan == nil ? "Wecker für morgen" : "Nur morgen ändern", systemImage: "calendar.badge.clock")
                        }
                    } label: {
                        Label("Neuer Wecker", systemImage: "plus")
                    } primaryAction: {
                        draft = WakePlan()
                    }
                    .accessibilityIdentifier("wake.add")
                }
            }
        }
        .disabled(skipping || switching != nil)
        .alert("Wecker konnte nicht geändert werden", isPresented: Binding(
            get: { alarmFailure != nil }, set: { if !$0 { alarmFailure = nil } }
        )) { Button("OK") {} } message: { Text(alarmFailure ?? "") }
        .sheet(item: $draft) { WakeEditor(plan: $0).modifier(UITestAppearance()) }
        .sheet(item: $tomorrowDraft) { WakeEditor(plan: $0, once: true).modifier(UITestAppearance()) }
    }

    private func cancelFollowUpButton(_ follow: WakeStore.FollowUp) -> some View {
        let title = switch follow.snoozed {
        case true?: String(localized: "Schlummern beenden")
        case false?: String(localized: "Wach-Prüfung abbrechen")
        case nil: String(localized: "Abbrechen")
        }
        return Button(role: .destructive) {
            Task {
                if !(await store.cancelFollowUp(follow.id)) {
                    alarmFailure = store.error ?? String(localized: "Unbekannter Fehler")
                }
            }
        } label: {
            FormActionLabel(verbatim: title, systemImage: "xmark.circle", destructive: true)
        }
        .disabled(store.busy)
        .accessibilityIdentifier(AccessibilityID.Wake.cancelFollowUp)
    }

    private func alarmRow(_ plan: WakePlan, fire: Date?, now: Date) -> some View {
        let selected = fire != nil && selection[plan.id] == fire
        let stale = !skipping && selection[plan.id] != nil && !selected
        let regular = WakePlan.at(plan.time, on: plan.date)
        let options = fire.map { plan.editingOccurrence(on: $0).options } ?? plan.options
        return HStack(alignment: .top, spacing: 12) {
            Button {
                if !selecting { draft = plan }
                else if selected || stale { selection[plan.id] = nil }
                else { selection[plan.id] = fire }
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(fire ?? regular, style: .time)
                            .font(.largeTitle.weight(.semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                        if selecting {
                            Spacer(minLength: 0)
                            let mark = selected ? "checkmark.circle.fill" : "circle"
                            Image(systemName: stale ? "exclamationmark.triangle" : mark)
                                .font(.title2).foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    if stale {
                        Text("Weckzeit nicht mehr aktuell. Zum Abwählen tippen.")
                            .font(.subheadline).foregroundStyle(.orangeText)
                    }
                    if let fire {
                        Text(WakeFireText.day(fire, now: now)).font(.subheadline.weight(.medium))
                        if fire == plan.exception?.date, fire != WakePlan.at(plan.time, on: fire) {
                            Text("Regulär um \(regular.formatted(date: .omitted, time: .shortened))")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    } else {
                        Text("Aus").font(.footnote).foregroundStyle(.secondaryText)
                    }
                    if let title = plan.customTitle { Text(title).font(.headline) }
                    if plan.weekdays.isEmpty {
                        Text("Einmalig").font(.caption).foregroundStyle(.secondaryText)
                    } else {
                        WeekdayStrip(calendar: .tagwerk, selected: plan.weekdays)
                        let skipped = plan.skippedOccurrences(after: now)
                        if fire != nil && !skipped.isEmpty {
                            Label("\(skipped.count) Weckzeiten übersprungen", systemImage: "forward.end")
                                .font(.subheadline).foregroundStyle(.secondaryText)
                        }
                    }
                    if !options.steps.isEmpty {
                        let names = options.steps.map { step in
                            step.repetitions > 1 ? "\(step.repetitions)× \(step.kind.name)" : step.kind.name
                        }
                        if options.random && names.count > 1 {
                            Label("Zufällig eine von \(names.count) Challenges", systemImage: "shuffle").font(.caption.bold())
                        }
                        Text(names.joined(separator: options.random ? " / " : " → "))
                            .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(fire == nil ? 0.65 : 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if !selecting {
                Toggle(isOn: Binding(get: { fire != nil }, set: { toggle(plan, enabled: $0) })) {
                    Text(plan.title)
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color.accentColor)
                .disabled(store.busy)
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 6)
    }

    private func toggle(_ plan: WakePlan, enabled: Bool) {
        guard switching == nil, !store.busy else { return }
        AppTelemetry.client.record(.alarmToggle)
        switching = plan.id
        Task {
            defer { switching = nil }
            let updated = plan.settingEnabled(enabled, now: .now)
            if enabled, let issue = await WakeRequirements.problem(for: updated.requiredSteps) {
                alarmFailure = issue
                return
            }
            guard await store.save(updated) else { alarmFailure = store.error; return }
        }
    }

    private func skip(_ dates: [UUID: Date]) {
        guard !skipping else { return }
        skipping = true
        Task {
            defer { skipping = false }
            let result = await WakeSkipSelection.apply(dates, plans: { store.plans }) { await store.save($0) }
            if selecting { selection = result.remaining }
            guard let failure = result.failure else {
                selecting = false
                return
            }
            let reason: String
            switch failure {
            case .stale:
                reason = selecting
                    ? String(localized: "Veraltete Weckzeiten wurden abgewählt. Bitte prüfe die Auswahl.")
                    : String(localized: "Der Alarm hat sich geändert. Bitte prüfe die Auswahl.")
            case let .save(title, fire):
                let error = store.error ?? String(localized: "Bitte erneut versuchen.")
                let alarm = dates.count > 1 ? title + " · " + fire.formatted(date: .abbreviated, time: .shortened) : title
                reason = alarm + " · " + error
            }
            if dates.count > 1 {
                let progress = String(localized: "Übersprungen: \(result.skippedCount) von \(dates.count). Noch ausgewählt: \(result.remaining.count).")
                alarmFailure = progress + "\n" + reason
            } else {
                alarmFailure = reason
            }
        }
    }

    private func deleteAlarm(_ plan: WakePlan) -> some View {
        Button("Löschen", systemImage: "trash", role: .destructive) {
            AppTelemetry.client.record(.alarmDelete)
            Task { _ = await store.delete(plan.id, undo: environment.undo) }
        }
        .disabled(store.busy)
    }
}

struct TomorrowAlarm: View {
    let day: Date
    @State private var draft: WakePlan?
    var body: some View {
        let next = WakeStore.shared.next(on: day)
        Section {
            Button {
                draft = next?.0.editingOccurrence(on: day) ?? WakePlan(date: day)
            } label: {
                if let (plan, fire) = next {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fire, style: .time).font(.title2.bold().monospacedDigit())
                            if let title = plan.customTitle { Text(title).foregroundStyle(.primary) }
                            Text(WakeFireText.day(fire, now: .now)).font(.caption).foregroundStyle(.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "pencil").accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                } else {
                    let date = WakeFireText.day(day, now: .now)
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            WrappingTextLabel(text: String(localized: "Wecker für morgen"), color: UIColor(Color.accentColor), bold: true)
                            WrappingTextLabel(text: String(localized: "Einmalig · \(date)"), style: .subheadline,
                                              color: UIColor(Color.secondaryText))
                        }
                        .padding(.vertical, 4)
                    } icon: { Image(systemName: "sunrise.fill") }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Wecker für morgen")
                    .accessibilityValue(Text("Einmalig · \(date)"))
                }
            }
            .accessibilityIdentifier("wake.tomorrow")
        } header: {
            if next != nil { Text("Wecker für morgen").foregroundStyle(.secondaryText) }
        }
        .sheet(item: $draft) { WakeEditor(plan: $0, once: true).modifier(UITestAppearance()) }
    }
}

struct WakeEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var plan: WakePlan
    @State private var openingDraft: WakePlan
    @State private var confirmsDiscard = false
    @State private var activationBaseline: WakePlan
    let once: Bool
    @State private var preview: WakeRun?
    @State private var deleting = false
    @State private var stepUndoID: UUID?
    @State private var checking = false
    @State private var editingSteps = false
    @State private var selectedStep: UUID?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.locale) private var locale
    @State private var issue: String?
    private let store = WakeStore.shared
    private static let workweekDays = Set(2...6)

    init(plan: WakePlan, once: Bool = false) {
        let draft = once ? plan : plan.editingDraft(now: .now)
        _plan = State(initialValue: draft)
        _openingDraft = State(initialValue: draft)
        _activationBaseline = State(initialValue: draft)
        self.once = once
    }

    private var hasChanges: Bool { editedPlan.hasEditorChanges(from: openingDraft) }

    private var isSaved: Bool { store.plans.contains { $0.id == plan.id } }

    /// Keep the switch, preview and saved value in sync for existing alarms, new alarms and copies.
    private var editedPlan: WakePlan {
        plan.activatingEdits(since: activationBaseline, now: .now)
    }

    private var time: Binding<Date> {
        Binding(get: { WakePlan.at(plan.time, on: editedPlan.date) }, set: {
            plan.time = Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                schedule
                if !once { skippedAlarms }
                missions
                check
                sound
                if !once && isSaved {
                    Button("Wecker löschen", role: .destructive) { deleting = true }
                        .confirmationDialog("Wecker löschen?", isPresented: $deleting) {
                            Button("Löschen", role: .destructive) {
                                Task {
                                    if await store.delete(plan.id, undo: environment.undo) { dismiss() }
                                    else { issue = store.error }
                                }
                            }
                        }
                }
            }
            .alert("Wecker konnte nicht geändert werden", isPresented: Binding(
                get: { issue != nil }, set: { if !$0 { issue = nil } }
            )) {
                if issue == WakeScheduleError.permission.localizedDescription {
                    Button("Einstellungen öffnen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { Text(issue ?? "") }
            .navigationTitle(once ? Text("Nur morgen") : isSaved ? Text("Wecker") : Text("Neuer Wecker"))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if hasChanges { confirmsDiscard = true }
                        else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) { Task { await save() } }
                        .disabled(!plan.options.ready || store.busy || checking)
                }
            }
            .navigationDestination(item: $selectedStep) { id in
                if let index = plan.options.steps.firstIndex(where: { $0.id == id }) {
                    WakeStepEditor(step: $plan.options.steps[index])
                }
            }
            .navigationDestination(isPresented: $editingSteps) { stepList }
            .onChange(of: plan.options.steps.count) { _, count in
                if count < 2 { plan.options.random = false }
                if count == 0 { editingSteps = false }
            }
            .fullScreenCover(item: $preview) { WakeMission(run: $0).modifier(UITestAppearance()) }
        }
        .interactiveDismissDisabled(hasChanges)
        .alert("Änderungen verwerfen?", isPresented: $confirmsDiscard) {
            Button("Weiterbearbeiten", role: .cancel) {}
            Button("Verwerfen", role: .destructive) { dismiss() }
        }
        .undoCapsuleHost(.sheet)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if !once {
                let now = Date.now
                plan = plan.editingDraft(now: now)
                openingDraft = openingDraft.editingDraft(now: now)
                activationBaseline = activationBaseline.editingDraft(now: now)
            }
        }
        .onDisappear {
            if let stepUndoID { environment.undo.dismiss(stepUndoID) }
        }
    }

    private var schedule: some View {
        Section {
            if !once {
                TextField(form: "Titel", text: $plan.title)
                Toggle("Aktiv", isOn: Binding(
                    get: { editedPlan.enabled },
                    set: { enabled in
                        let updated = editedPlan.settingEnabled(enabled, now: .now)
                        plan = updated
                        activationBaseline = updated
                    }
                ))
            }
            DatePicker("Uhrzeit", selection: time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel)
            if !once {
                VStack(alignment: .leading, spacing: 4) {
                    let layout = textSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout())
                    layout {
                        Text(repeatSummary).font(.subheadline).foregroundStyle(.secondaryText)
                        if textSize < .xxLarge { Spacer(minLength: 0) }
                        Button {
                            setWeekdays(plan.weekdays.count == 7 ? [] : Set(1...7))
                        } label: {
                            Label("Täglich", systemImage: plan.weekdays.count == 7 ? "checkmark.square.fill" : "square")
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("wake.daily")
                        .accessibilityAddTraits(plan.weekdays.count == 7 ? [.isToggle, .isSelected] : .isToggle)
                    }
                    WeekdayStrip(calendar: .tagwerk, selected: plan.weekdays) { day in
                        setWeekdays(plan.weekdays.symmetricDifference([day]))
                    }
                    let presetLayout = textSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                        : AnyLayout(HStackLayout(spacing: 20))
                    presetLayout {
                        weekdayPreset(Text("Mo–Fr"), spokenTitle: Text("Montag bis Freitag"),
                                      days: Self.workweekDays, id: "wake.preset.workweek")
                        weekdayPreset(Text("Sa–So"), spokenTitle: Text("Samstag und Sonntag"),
                                      days: [7, 1], id: "wake.preset.weekend")
                    }
                }
                if plan.weekdays.isEmpty {
                    DatePicker("Tag", selection: Binding(get: { editedPlan.date }, set: { plan.date = $0 }),
                               in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                }
                if let special = plan.exception {
                    TimelineView(.everyMinute) { context in
                        Text(WakeFireText.detail(special.date, now: context.date))
                    }
                    Button("Einzeländerung entfernen") { plan.exception = nil }
                }
            }
        } footer: {
            let plans = store.plans
            TimelineView(.everyMinute) { context in
                scheduleFooter(at: context.date, plans: plans)
            }
        }
    }

    private func scheduleFooter(at now: Date, plans: [WakePlan]) -> some View {
        let draft = editedPlan
        let original = plans.first { $0.id == draft.id }
        let result = planForSaving(draft, original: original)
        let upcoming = WakeSchedulePreview(plan: result, on: once ? draft.date : nil, after: now, among: plans)
        return VStack(alignment: .leading, spacing: 6) {
            if once && !draft.weekdays.isEmpty {
                Text("Nur diese Ausführung wird geändert. Die Serie bleibt erhalten.").foregroundStyle(.secondaryText)
            } else if let upcoming {
                Text(WakeFireText.detail(upcoming.fire, now: now)).foregroundStyle(.secondaryText)
            }
            if let upcoming, !upcoming.matchingAlarms.isEmpty {
                let titles = upcoming.matchingAlarms.map { $0.customTitle ?? String(localized: "Wecker") }
                    .formatted(.list(type: .and).locale(locale))
                Label {
                    Text("Gleiche Weckzeit · \(titles)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                }
                .foregroundStyle(.orangeText)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wake.collisionNotice")
            }
        }
    }

    private func weekdayPreset(_ title: Text, spokenTitle: Text, days: Set<Int>, id: String) -> some View {
        FormSelectionButton(isSelected: plan.weekdays == days, action: { setWeekdays(days) }) {
            title
                .foregroundStyle(.tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityLabel(spokenTitle)
        .accessibilityInputLabels([spokenTitle, title])
        .accessibilityIdentifier(id)
    }

    private var repeatSummary: String {
        if plan.weekdays.isEmpty { return String(localized: "Einmalig") }
        if plan.weekdays == Self.workweekDays { return String(localized: "Werktags") }
        if plan.weekdays.count == 7 { return String(localized: "Wiederholen") }
        let symbols = DateText.shortStandaloneWeekdaySymbols(calendar: .tagwerk)
        return [2, 3, 4, 5, 6, 7, 1].enumerated().compactMap { index, day in
            plan.weekdays.contains(day) ? symbols[index] : nil
        }.joined(separator: ", ")
    }

    private func setWeekdays(_ days: Set<Int>) {
        plan.weekdays = days
        plan.skippedDays?.removeAll { !days.contains(Calendar.current.component(.weekday, from: $0)) }
        if let special = plan.exception, !days.contains(Calendar.current.component(.weekday, from: special.date)) {
            plan.exception = nil
        }
        plan = plan.editingDraft(now: .now)
    }

    @ViewBuilder private var skippedAlarms: some View {
        let skipped = plan.skippedOccurrences(after: .now)
        if !skipped.isEmpty {
            Section("Übersprungene Termine wieder aktivieren") {
                ForEach(skipped, id: \.self) { fire in
                    let date = fire.formatted(date: .abbreviated, time: .shortened)
                    Button {
                        guard let restored = plan.restoring(fire, after: .now) else {
                            issue = String(localized: "Der Alarm hat sich geändert. Bitte prüfe die Auswahl.")
                            return
                        }
                        plan = restored
                    } label: {
                        FormActionLabel(verbatim: date, systemImage: "arrow.uturn.backward")
                    }
                    .accessibilityLabel("\(date) wieder aktivieren")
                    .accessibilityIdentifier("wake.restoreSkipped")
                }
                if skipped.count > 1 {
                    Button("Alle wieder aktivieren") { plan.skippedDays = nil }
                }
            }
        }
    }

    private var missions: some View {
        Section {
            if plan.options.steps.isEmpty {
                HStack {
                    Text("Keine Challenge").foregroundStyle(.secondaryText)
                    Spacer()
                    addChallenge
                }
            } else {
                if plan.options.steps.count <= 2 && textSize < .xxLarge {
                    HStack(spacing: 8) { challengeTiles }
                } else {
                    let columns = textSize >= .xxLarge ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 124))]
                    LazyVGrid(columns: columns, spacing: 8) {
                        challengeTiles
                    }
                }
                if plan.options.steps.count > 1 {
                    Picker("Modus", selection: $plan.options.random) {
                        Text("Alle nacheinander").tag(false)
                        Text("Eine zufällig auswählen").tag(true)
                    }
                }
                Button("Ablauf testen", systemImage: "play") { preview = WakeRun(plan: plan, preview: true) }
                    .disabled(!plan.options.ready)
            }
            if !plan.options.ready { Text("Bitte alle Challenges einrichten.") }
        } header: {
            HStack {
                Text("Challenges").foregroundStyle(.secondaryText)
                Spacer()
                if !plan.options.steps.isEmpty {
                    Button("Bearbeiten") { editingSteps = true }.textCase(nil)
                }
            }
        }
    }

    private var stepList: some View {
        List {
            ForEach(plan.options.steps) { step in
                HStack(spacing: 12) {
                    if !textSize.isAccessibilitySize {
                        Image(systemName: step.kind.symbol)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 40, height: 40)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.kind.name).font(.headline)
                        Text(step.missingSetup ?? step.challengeSummary)
                            .font(.subheadline)
                            .foregroundStyle(step.missingSetup == nil ? Color.secondaryText : Color.orangeText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("\(step.repetitions)×").font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondaryText).fixedSize()
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("wake.row.\(step.kind.rawValue)")
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    deleteChallenge(step)
                }
            }
            .onMove { plan.options.steps.move(fromOffsets: $0, toOffset: $1) }
            Button(role: .destructive) { removeSteps(plan.options.steps) } label: {
                FormActionLabel("Keine Challenge", systemImage: "minus.circle", destructive: true)
            }
        }
        .navigationTitle("Challenges")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func removeSteps(_ steps: [WakeStep]) {
        let ids = Set(steps.map(\.id))
        let removed = plan.options.steps.enumerated().filter { ids.contains($0.element.id) }
        guard !removed.isEmpty else { return }
        let wasRandom = plan.options.random
        plan.options.steps.removeAll { ids.contains($0.id) }
        environment.undo.showDeletion(steps.map { $0.kind.name }.joined(separator: ", ")) {
            for (index, step) in removed where !plan.options.steps.contains(where: { $0.id == step.id }) {
                plan.options.steps.insert(step, at: min(index, plan.options.steps.count))
            }
            if wasRandom && plan.options.steps.count > 1 { plan.options.random = true }
        }
        stepUndoID = environment.undo.notice?.id
    }

    private func deleteChallenge(_ step: WakeStep) -> some View {
        Button("Löschen", systemImage: "trash", role: .destructive) {
            removeSteps([step])
        }
    }

    @ViewBuilder private var challengeTiles: some View {
        ForEach(plan.options.steps) { step in
            // A form can promote a context menu to the entire row. Give each tile its own control.
            Menu {
                deleteChallenge(step)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: step.kind.symbol).foregroundStyle(Color.accentColor)
                        Spacer(minLength: 0)
                        Text("\(step.repetitions)×").font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondaryText)
                    }
                    Text(step.kind.name).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let missing = step.missingSetup {
                        Label(missing, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.bold()).foregroundStyle(.orangeText)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .padding(10)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            } primaryAction: {
                selectedStep = step.id
            }
            .menuStyle(.borderlessButton)
            .tint(.primary)
            .accessibilityLabel(step.kind.name)
            .accessibilityValue([ "\(step.repetitions)×", step.missingSetup ].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("wake.step.\(step.kind.rawValue)")
        }
        addChallenge
    }

    private func challengeChoices(_ kinds: [WakeChallenge]) -> some View {
        ForEach(kinds) { kind in
            Button {
                plan.options.steps.append(WakeStep(kind: kind))
            } label: {
                Label {
                    Text(kind.name)
                } icon: {
                    Image(systemName: kind.symbol).accessibilityLabel(Text(kind.name))
                }
            }
            .accessibilityLabel(Text(kind.name))
        }
    }

    private var addChallenge: some View {
        Menu {
            Section("Denken") {
                challengeChoices([.math, .symbol, .typing, .memory, .colors])
            }
            Section("Bewegung · Sensoren") {
                challengeChoices([.steps, .squat, .shake])
            }
            Section("Umgebung · Kamera") {
                challengeChoices([.hunt, .photo, .code])
            }
            Section("Sprache · Mikrofon") {
                challengeChoices([.beat])
            }
        } label: {
            Image(systemName: "plus").font(.title3.weight(.medium))
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Challenge hinzufügen")
    }

    private var check: some View {
        Section {
            Toggle("Wach-Prüfung", isOn: $plan.options.verify)
            if plan.options.verify {
                ValueStepper("Nach", value: $plan.options.delay, in: 1...30, display: ValueStepper.minutesText)
                    .accessibilityIdentifier("wake.check.delay")
                Picker("Prüfung", selection: Binding<WakeChallenge?>(get: { plan.options.verificationStep?.kind }, set: {
                    plan.options.verificationStep = $0.map { WakeStep(kind: $0) }
                })) {
                    Text("Bestätigen").tag(nil as WakeChallenge?)
                    ForEach(WakeChallenge.allCases) { Text($0.name).tag(Optional($0)) }
                }
                if let step = Binding($plan.options.verificationStep) {
                    NavigationLink { WakeStepEditor(step: step) } label: { Text(step.wrappedValue.kind.name) }
                }
            }
        } footer: {
            Text("Klingelt nach „Ich bin wach“ oder der letzten Challenge noch einmal.").foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder private var sound: some View {
        Section {
            let choices = Picker("Ton", selection: $plan.options.sound) {
                ForEach(WakeSound.allCases, id: \.rawValue) { tone in
                    Text(tone.title).tag(tone.rawValue)
                }
            }
            .accessibilityIdentifier("wake.sound")
            if textSize.isAccessibilitySize {
                choices.pickerStyle(.inline)
            } else {
                choices.pickerStyle(.menu).tint(.primary)
            }
        } footer: {
            if plan.options.tone == .system {
                Text("Die Wecklautstärke regelt iOS.").foregroundStyle(.secondaryText)
            } else {
                Text("Der Ton wird in vier Stufen schneller und kräftiger. Die Lautstärke auf dem Sperrbildschirm regelt iOS.")
                    .foregroundStyle(.secondaryText)
            }
        }
        Section {
            LabeledContent(plan.options.boost ? String(localized: "Startlautstärke") : String(localized: "Lautstärke")) {
                Text(verbatim: plan.options.volume.formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(.secondaryText)
            }
            Slider(value: $plan.options.volume, in: 0.1...1) { Text("Lautstärke") }
            Toggle(isOn: $plan.options.boost) {
                WrappingTextLabel(text: String(localized: "Lautstärke steigern"))
            }
            .accessibilityLabel("Lautstärke steigern")
        } header: {
            Text("Weckton in der App").foregroundStyle(.secondaryText)
        } footer: {
            Text("Nach „Stopp“ auf dem Sperrbildschirm bestätigst du in der App oder löst die Challenge. Leiserstellen pausiert den Ton für 5 Sekunden.")
                .foregroundStyle(.secondaryText)
        }
        Section {
            ValueStepper("Schlummern", value: $plan.options.limit, in: 0...5, display: { "\($0)×" })
            if plan.options.limit > 0 { ValueStepper("Dauer", value: $plan.options.snooze, in: 1...20, display: ValueStepper.minutesText) }
        }
    }

    private func planForSaving(_ draft: WakePlan, original: WakePlan?) -> WakePlan {
        guard once, let original else { return draft }
        return original.changingOccurrence(to: draft)
    }

    private func save() async {
        checking = true
        defer { checking = false }
        let draft = editedPlan
        let original = store.plans.first { $0.id == draft.id }
        if let original {
            let unchanged = once ? original.editingOccurrence(on: draft.date) : original.editingDraft(now: .now)
            if draft == unchanged { dismiss(); return }
        }
        let result = planForSaving(draft, original: original)
        if result.enabled && (draft.weekdays.isEmpty || once) && WakePlan.at(draft.time, on: draft.date) <= .now {
            issue = String(localized: "Bitte eine zukünftige Uhrzeit wählen.")
            return
        }
        AppTelemetry.client.record(.alarmSave)
        if result.enabled, let problem = await WakeRequirements.problem(for: result.requiredSteps) {
            issue = problem
            return
        }
        if await store.save(result) { dismiss() } else { issue = store.error }
    }
}

private extension WakePlan {
    var requiredSteps: [WakeStep] {
        var configurations = [options]
        if let exception { configurations.append(exception.options) }
        return configurations.flatMap { $0.steps + ($0.verification?.steps ?? []) }
    }
}

enum WakeRequirements {
    @MainActor static func problem(for steps: [WakeStep]) async -> String? {
        let kinds = Set(steps.map(\.kind))
        if !kinds.isDisjoint(with: [.hunt,.photo,.code]) {
            guard UIImagePickerController.isSourceTypeAvailable(.camera), await AVCaptureDevice.requestAccess(for: .video)
            else { return String(localized: "Kamera nicht verfügbar.") }
        }
        if steps.contains(where: { $0.kind == .hunt && !$0.targets.isSubset(of: WakeVision.available) }) {
            return String(localized: "Objekterkennung nicht verfügbar.")
        }
        if kinds.contains(.beat) {
            guard let module = await AppleSpeechRecognizer.module(.dictation, language: .german),
                  await AssetInventory.status(forModules: [module]) == .installed,
                  await AVAudioApplication.requestRecordPermission() else {
                return String(localized: "Deutsche Offline-Spracherkennung und Mikrofonzugriff erforderlich.")
            }
        }
        if kinds.contains(.steps) {
            guard CMPedometer.isStepCountingAvailable() else { return String(localized: "Schrittzähler nicht verfügbar.") }
            if CMPedometer.authorizationStatus() == .notDetermined {
                let meter = CMPedometer()
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    meter.queryPedometerData(from: .now.addingTimeInterval(-1), to: .now) { _, _ in
                        continuation.resume()
                    }
                }
            }
            guard CMPedometer.authorizationStatus() == .authorized else { return String(localized: "Schrittzähler nicht verfügbar.") }
        }
        if !kinds.isDisjoint(with: [.shake,.squat]) && !CMMotionManager().isDeviceMotionAvailable {
            return String(localized: "Bewegungssensor nicht verfügbar.")
        }
        return nil
    }
}

/// Tile challenges show the actual grid size and the number of targets. The positions are illustrative.
private struct WakeChallengeIllustration: View {
    let step: WakeStep

    var body: some View {
        if step.kind == .colors || step.kind == .memory {
            let count = step.difficulty + 1
            let memory = step.kind == .memory
            Canvas { context, size in
                let targets = [3, 10, 17, 9, 21, 12].prefix(count)
                let pitch = size.width / 5
                for cell in 0..<25 {
                    let center = CGPoint(x: (CGFloat(cell % 5) + 0.5) * pitch,
                                         y: (CGFloat(cell / 5) + 0.5) * pitch)
                    let bounds = CGRect(x: center.x - pitch / 2, y: center.y - pitch / 2, width: pitch, height: pitch)
                    let tile = Path(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: 1.5)
                    let active = targets.contains(cell)
                    context.fill(tile, with: .color(active ? Daylight.gold : .white.opacity(0.23)))
                    if active && memory {
                        context.fill(Path(ellipseIn: bounds.insetBy(dx: 3, dy: 3)), with: .color(Daylight.ink))
                    }
                }
            }
            .frame(width: 45, height: 45)
            .padding(7)
            .background(Daylight.night, in: RoundedRectangle(cornerRadius: 14))
        } else {
            Image(systemName: step.kind.symbol)
                .font(.title2.weight(.semibold))
                .frame(minWidth: 48, minHeight: 48)
                .foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct WakeStepEditor: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var step: WakeStep
    @State private var preview: WakeRun?
    var body: some View {
        Form {
            Section {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    WakeChallengeIllustration(step: step)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        WrappingTextLabel(text: step.challengeSummary, style: .title3,
                                          identifier: "wake.challenge.summary", bold: true)
                        if let example = step.challengeExample {
                            WrappingTextLabel(text: example, style: .subheadline, color: UIColor(Color.secondaryText),
                                              identifier: "wake.challenge.example")
                        }
                        if let missing = step.missingSetup {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.subheadline).foregroundStyle(.orangeText)
                                    .accessibilityHidden(true)
                                WrappingTextLabel(text: missing, style: .subheadline, color: UIColor(Color.orangeText))
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                difficultyPicker
            } header: {
                Text("Schwierigkeit").foregroundStyle(.secondaryText)
            }
            ValueStepper("Durchgänge", value: $step.repetitions, in: 1...20, display: { String($0) })
            switch step.kind {
            case .hunt:
                Section {
                    if WakeVision.available.isEmpty { Text("Objekterkennung nicht verfügbar.") }
                    ForEach(WakeVision.available) { target in
                        Toggle(target.name, isOn: Binding(get: { step.targets.contains(target) }, set: {
                            if $0 { step.targets.insert(target) } else { step.targets.remove(target) }
                        }))
                    }
                } header: {
                    Text("Bei mir verfügbar").foregroundStyle(.secondaryText)
                }
            case .photo:
                WakeCaptureButton(title: String(localized: "Vergleichsfoto aufnehmen")) { bytes in
                    step.reference = bytes
                    return true
                }
                if let bytes = step.reference, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .frame(maxWidth: .infinity)
                }
            case .code:
                WakeCaptureButton(title: String(localized: "Code erfassen")) { bytes in
                    guard let code = await Task.detached(operation: { try? WakeVision.barcode(bytes) }).value else { return false }
                    step.barcode = code
                    return true
                }
                if !step.barcode.isEmpty { Text("Code gespeichert") }
            default: EmptyView()
            }
            Section {
                Button {
                    var plan = WakePlan()
                    plan.options.steps = [step]
                    preview = WakeRun(plan: plan, preview: true)
                } label: {
                    WakeActionLabel(title: String(localized: "Challenge testen"), symbol: "play.fill")
                }
                .primaryFormAction()
                .controlSize(.large)
                .disabled(!step.ready)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle(step.kind.name)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $preview) { WakeMission(run: $0).modifier(UITestAppearance()) }
    }

    /// The native segmented control keeps its small type and height at accessibility sizes.
    @ViewBuilder private var difficultyPicker: some View {
        if typeSize.isAccessibilitySize {
            HStack(spacing: 5) {
                ForEach(1...5, id: \.self) { level in
                    let selected = step.difficulty == level
                    Button { step.difficulty = level } label: {
                        Text(String(level))
                            .font(.body.monospacedDigit().weight(selected ? .bold : .regular))
                            .foregroundStyle(selected ? Color(.systemBackground) : .primary)
                            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 48)
                            .padding(.vertical, 3)
                            .background(selected ? Color.primary : Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Stufe \(level)"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("wake.challenge.level.\(level)")
                }
            }
        } else {
            Picker("Schwierigkeit", selection: $step.difficulty) {
                ForEach(1...5, id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("wake.challenge.difficulty")
        }
    }
}

/// Use the full line for the action when the symbol and text would compete for space.
struct WakeActionLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    var ink: Color = Color(.systemBackground)

    var body: some View {
        let foreground = enabled ? ink : Color.primary
        HStack(spacing: 8) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol).foregroundStyle(foreground)
            }
            WrappingTextLabel(text: title, color: UIColor(foreground), compact: true, bold: true, alignment: .center)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
    }
}
