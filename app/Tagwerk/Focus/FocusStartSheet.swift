import SwiftUI
import TagwerkCore

private extension ExperimentArm {
    var focusMinutes: Int { self == .a ? 25 : 50 }
}

/// The start sheet (FO7b): pick the duration before the focus session begins. Siri, the control and shortcuts never show
/// it; they start with the settings (`FocusTimerModel.start`).
struct FocusStartSheet: View {
    /// One value replaces all profile-dependent choices, including any previous manual duration.
    struct Draft {
        enum Selection: Hashable {
            case preset(Int), blockEnd, other
        }

        let profile: FocusProfile?
        var taskID: TaskID?
        var selection: Selection
        var customMinutes: Int
        var usesPomodoro: Bool

        init(request: FocusTimerModel.StartRequest, base: FocusTimerSettings, lastMinutes: Int?,
             suggestion: ExperimentArm?, profile: FocusProfile? = nil) {
            self.profile = profile
            if let task = request.task, profile?.matches(task) != false { taskID = task.id }
            let initial = profile?.choice ?? FocusStartSheet.initialChoice(base: base, lastMinutes: lastMinutes,
                                                                           hasBlock: request.block != nil, suggestion: suggestion)
            usesPomodoro = initial == .pomodoro
            if case .minutes(let minutes) = initial {
                customMinutes = minutes
            } else {
                customMinutes = profile?.timer.workMinutes ?? base.workMinutes
            }
            if initial == .untilBlockEnd {
                selection = .blockEnd
            } else {
                selection = FocusStart.presets.contains(customMinutes) ? .preset(customMinutes) : .other
            }
        }

        var choice: FocusStartChoice {
            if usesPomodoro { return .pomodoro }
            switch selection {
            case .preset(let minutes): return .minutes(minutes)
            case .blockEnd: return .untilBlockEnd
            case .other: return .minutes(customMinutes)
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let request: FocusTimerModel.StartRequest
    @State private var draft: Draft
    @State private var suggestion: ExperimentArm?

    nonisolated static func initialChoice(base: FocusTimerSettings, lastMinutes: Int?, hasBlock: Bool,
                                          suggestion: ExperimentArm?) -> FocusStartChoice {
        if let suggestion { return .minutes(suggestion.focusMinutes) }
        return FocusStart.preselected(base: base, lastMinutes: lastMinutes, hasBlock: hasBlock)
    }

    init(request: FocusTimerModel.StartRequest, base: FocusTimerSettings, lastMinutes: Int?, suggestion: ExperimentArm?) {
        self.request = request
        _suggestion = State(initialValue: suggestion)
        _draft = State(initialValue: Draft(request: request, base: base, lastMinutes: lastMinutes,
                                           suggestion: suggestion, profile: request.initialProfile))
    }

    private var profileChanged: Bool {
        guard let profile = draft.profile else { return false }
        return !environment.focus.profiles.catalog.profiles.contains(profile)
    }

    private var base: FocusTimerSettings { draft.profile?.timer ?? environment.settings.focusTimerSettings }

    private var task: TaskItem? {
        guard let profile = draft.profile else { return request.task }
        guard let id = draft.taskID else { return nil }
        return environment.taskList.items.first { $0.id == id && profile.matches($0) }
    }

    private var block: CalendarEvent? { task?.id == request.task?.id ? request.block : nil }

    private func select(_ profile: FocusProfile?) {
        let settings = environment.settings
        var next = Draft(request: request, base: settings.focusTimerSettings, lastMinutes: settings.focusLastStartMinutes,
                         suggestion: suggestion, profile: profile)
        if let profile, profile.id == draft.profile?.id, let task, profile.matches(task) {
            next.taskID = task.id
        }
        draft = next
    }

    var body: some View {
        NavigationStack {
            TimelineView(.explicit(FocusStartPreview.updates(for: block, from: .now))) { _ in
                let preview = FocusStartPreview(base: base, choice: draft.choice, block: block, now: environment.focus.now(),
                                                calendar: environment.planning.calendar)
                form(blockPreview: preview.blockPreview)
                    .safeAreaInset(edge: .bottom, spacing: 0) { startBar(preview: preview) }
            }
            .navigationTitle("Fokus starten")
            .opaqueNavigationBar(Color(.systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SheetToolbarButton(.close) { environment.focus.pendingStart = nil }
                }
            }
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    private func form(blockPreview: BlockDurationPreview?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                FocusProfileControls(profile: draft.profile, task: task, originalTask: request.task,
                                     allowsTaskSelection: request.study == nil, select: select, chooseTask: chooseTask)
                if draft.profile == nil, let suggestion {
                    Text("Für Variante \(suggestion.rawValue.uppercased()) sind heute \(suggestion.focusMinutes) Minuten vorgesehen. Du kannst die Dauer ändern.")
                        .font(.subheadline).foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("experiment.focusSuggestion")
                }
                Toggle("Pomodoro", isOn: $draft.usesPomodoro)
                    .accessibilityIdentifier(AccessibilityID.Focus.pomodoro)
                if draft.usesPomodoro {
                    rounds
                } else {
                    duration(blockPreview: blockPreview)
                }
                NavigationLink { FocusSettingsView() } label: {
                    HStack(spacing: 8) {
                        FormActionLabel("Fokus-Einstellungen", systemImage: "slider.horizontal.3")
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
            }
            .padding()
        }
    }

    private func startBar(preview: FocusStartPreview) -> some View {
        VStack(spacing: 4) {
            if let endTime = preview.endTime {
                Text("Geplantes Ende · \(endTime)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if let minutes = preview.overrunMinutes {
                Text("\(minutes) min über das Blockende hinaus")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: start) {
                Label("Starten", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .primaryFormAction()
            .controlSize(.large)
            .disabled(profileChanged)
            .accessibilityIdentifier(AccessibilityID.Focus.startSheetStart)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var rounds: some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: typeSize >= .xxLarge ? 1 : 2)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            metric("Runden", base.rounds.formatted())
            metric("Fokus", String(localized: "\(base.workMinutes) min"))
            if base.rounds > 1 {
                metric("Kurze Pause", String(localized: "\(base.shortBreakMinutes) min"))
            }
            metric("Lange Pause", String(localized: "\(base.longBreakMinutes) min"))
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func metric(_ title: LocalizedStringResource, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondaryText)
            Text(value).font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func duration(blockPreview: BlockDurationPreview?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ActionGridLayout {
                ForEach(FocusStart.presets, id: \.self) { minutes in
                    capsule(String(localized: "\(minutes) min"), isSelected: draft.selection == .preset(minutes)) { draft.selection = .preset(minutes) }
                        .accessibilityIdentifier(AccessibilityID.Focus.presetDuration(minutes))
                }
            }
            durationOptions(blockPreview: blockPreview)
            if draft.selection == .other {
                ValueStepper("Dauer", value: $draft.customMinutes, in: FocusTimerSettings.workRange, step: 5, kind: .durationMinutes,
                             unit: "min", display: ValueStepper.minutesText)
            }
        }
    }

    private func durationOptions(blockPreview: BlockDurationPreview?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ActionGridLayout {
                if let blockPreview {
                    capsule(String(localized: blockPreview.title), isSelected: draft.selection == .blockEnd) { draft.selection = .blockEnd }
                }
                capsule(String(localized: "Andere …"), isSelected: draft.selection == .other) { draft.selection = .other }
                    .accessibilityIdentifier(AccessibilityID.Focus.customDuration)
            }
            if draft.selection == .blockEnd, let note = blockPreview?.note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if request.study != nil {
                Text("Lernfokus").font(.title3.weight(.semibold))
            } else {
                Text(task?.title ?? block?.title ?? String(localized: "Fokus"))
                    .font(.title3.weight(.semibold))
            }
            if let block {
                let from = block.start.formatted(date: .omitted, time: .shortened)
                let to = block.end.formatted(date: .omitted, time: .shortened)
                Text("Zeitblock \(from)–\(to)").font(.subheadline).foregroundStyle(.secondaryText)
            }
        }
    }

    private func capsule(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(.primary)
                .background(isSelected ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    if isSelected { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func chooseTask(_ item: TaskItem?) {
        draft.taskID = item?.id
        if block == nil, draft.selection == .blockEnd {
            draft.selection = FocusStart.presets.contains(draft.customMinutes) ? .preset(draft.customMinutes) : .other
        }
    }

    private func start() {
        guard !profileChanged else { return }
        AppTelemetry.client.record(.focusStart)
        if draft.profile == nil, case .minutes(let minutes) = draft.choice, minutes != suggestion?.focusMinutes {
            environment.settings.focusLastStartMinutes = minutes
        }
        environment.focus.submit(request, task: task, choice: draft.choice, profile: draft.profile)
    }

    struct BlockDurationPreview {
        let remainingMinutes: Int
        let timerMinutes: Int
        private let isBeforeBlock: Bool
        private let matchesEndMinute: Bool

        /// The rounded duration changes at whole minutes counted back from the end, even for blocks with seconds.
        static func updates(for block: CalendarEvent, from now: Date) -> some Sequence<Date> {
            sequence(first: now) { nextChange(for: block, after: $0) }
        }

        static func nextChange(for block: CalendarEvent, after date: Date) -> Date? {
            if date < block.start { return block.start }
            guard date < block.end else { return nil }
            let minutes = FocusStart.remainingMinutes(blockStart: block.start, blockEnd: block.end, now: date)
            return block.end.addingTimeInterval(-TimeInterval(minutes - 1) * 60)
        }

        init(block: CalendarEvent, now: Date, base: FocusTimerSettings, calendar: Calendar = .current) {
            let remainingMinutes = FocusStart.remainingMinutes(blockStart: block.start, blockEnd: block.end, now: now)
            self.remainingMinutes = remainingMinutes
            timerMinutes = FocusStart.settings(base: base, choice: .untilBlockEnd,
                                               blockRemainingMinutes: remainingMinutes).workMinutes
            isBeforeBlock = now < block.start
            let timerEnd = now.addingTimeInterval(TimeInterval(timerMinutes * 60))
            matchesEndMinute = calendar.isDate(timerEnd, equalTo: block.end, toGranularity: .minute)
        }

        var title: LocalizedStringResource {
            if timerMinutes != remainingMinutes { return "Fokusdauer · \(timerMinutes) min" }
            if isBeforeBlock { return "Blockdauer · \(timerMinutes) min" }
            if !matchesEndMinute { return "Zeitblock · \(timerMinutes) min" }
            return "Bis Blockende · \(timerMinutes) min"
        }

        var note: LocalizedStringResource? {
            if timerMinutes > remainingMinutes {
                return "Im Zeitblock bleiben \(remainingMinutes) min. Die Mindestdauer beträgt \(timerMinutes) min."
            }
            if timerMinutes < remainingMinutes {
                return "Im Zeitblock bleiben \(remainingMinutes) min. Die Höchstdauer beträgt \(timerMinutes) min."
            }
            return nil
        }
    }
}

struct FocusStartPreview {
    let blockPreview: FocusStartSheet.BlockDurationPreview?
    let endTime: String?
    let overrunMinutes: Int?

    /// Refresh the end time on the clock minute and the block duration at its own rounding boundaries.
    static func updates(for block: CalendarEvent?, from now: Date) -> some Sequence<Date> {
        sequence(first: now) { date in
            let nextMinute = Date(timeIntervalSinceReferenceDate: (floor(date.timeIntervalSinceReferenceDate / 60) + 1) * 60)
            guard let block, let boundary = FocusStartSheet.BlockDurationPreview.nextChange(for: block, after: date),
                  boundary > date else { return nextMinute }
            return min(boundary, nextMinute)
        }
    }

    init(base: FocusTimerSettings, choice: FocusStartChoice, block: CalendarEvent?, now: Date,
         calendar: Calendar, locale: Locale = .current) {
        blockPreview = block.map { FocusStartSheet.BlockDurationPreview(block: $0, now: now, base: base, calendar: calendar) }
        let settings = FocusStart.settings(base: base, choice: choice, blockRemainingMinutes: blockPreview?.remainingMinutes)
        let state = FocusTimerState(start: now, settings: settings)
        let sessionEnd = FocusTimerRules.sessionEnd(of: state)
        // Compare the displayed minutes so seconds within the same minute never trigger a warning.
        if let block, let sessionEnd,
           let blockMinute = calendar.dateInterval(of: .minute, for: block.end)?.start,
           let endMinute = calendar.dateInterval(of: .minute, for: sessionEnd)?.start,
           endMinute > blockMinute {
            overrunMinutes = calendar.dateComponents([.minute], from: blockMinute, to: endMinute).minute
        } else {
            overrunMinutes = nil
        }
        endTime = sessionEnd.map { end in
            let sameDay = calendar.isDate(now, inSameDayAs: end)
            return end.formatted(Date.FormatStyle(date: sameDay ? .omitted : .abbreviated, time: .shortened, locale: locale,
                                                  calendar: calendar, timeZone: calendar.timeZone))
        }
    }
}
