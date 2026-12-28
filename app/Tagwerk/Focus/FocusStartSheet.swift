import SwiftUI
import TagwerkCore

/// The start sheet (FO7b): pick the duration before the focus session begins. Siri, the control and shortcuts never show
/// it; they start with the settings (`FocusTimerModel.start`).
struct FocusStartSheet: View {
    private enum Selection: Hashable {
        case preset(Int), blockEnd, other
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let request: FocusTimerModel.StartRequest
    @State private var selection: Selection
    @State private var customMinutes: Int
    @State private var usesPomodoro: Bool

    init(request: FocusTimerModel.StartRequest, base: FocusTimerSettings, lastMinutes: Int?) {
        self.request = request
        let preselected = FocusStart.preselected(base: base, lastMinutes: lastMinutes, hasBlock: request.block != nil)
        var selection = Selection.preset(FocusStart.presets.contains(base.workMinutes) ? base.workMinutes : 25)
        var custom = base.workMinutes
        switch preselected {
        case .untilBlockEnd: selection = .blockEnd
        case .minutes(let minutes):
            custom = minutes
            selection = FocusStart.presets.contains(minutes) ? .preset(minutes) : .other
        case .pomodoro: break
        }
        _selection = State(initialValue: selection)
        _customMinutes = State(initialValue: custom)
        _usesPomodoro = State(initialValue: preselected == .pomodoro)
    }

    private var base: FocusTimerSettings { environment.settings.focusTimerSettings }

    private var choice: FocusStartChoice {
        if usesPomodoro { return .pomodoro }
        switch selection {
        case .preset(let minutes): return .minutes(minutes)
        case .blockEnd: return .untilBlockEnd
        case .other: return .minutes(customMinutes)
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(previewSchedule) { _ in
                let preview = FocusStartPreview(base: base, choice: choice, block: request.block, now: environment.focus.now(),
                                                calendar: environment.planning.calendar)
                form(blockLabel: preview.blockLabel)
                    .safeAreaInset(edge: .bottom, spacing: 0) { startBar(endTime: preview.endTime) }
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
        .formSheetPresentation()
    }

    private var previewSchedule: PeriodicTimelineSchedule {
        let now = Date.now
        let minute = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
        // A block ending between whole minutes can change the rounded duration partway through a minute.
        let offset = request.block?.end.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) ?? 0
        return .periodic(from: minute, by: offset == 0 ? 60 : 1)
    }

    private func form(blockLabel: String?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Toggle("Pomodoro", isOn: $usesPomodoro)
                    .accessibilityIdentifier(AccessibilityID.Focus.pomodoro)
                if usesPomodoro {
                    rounds
                } else {
                    duration(blockLabel: blockLabel)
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

    private func startBar(endTime: String?) -> some View {
        VStack(spacing: 4) {
            if let endTime {
                Text("Geplantes Ende · \(endTime)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
            }
            Button(action: start) {
                Label("Starten", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .primaryFormAction()
            .controlSize(.large)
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

    private func duration(blockLabel: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ActionGridLayout {
                ForEach(FocusStart.presets, id: \.self) { minutes in
                    capsule(String(localized: "\(minutes) min"), isSelected: selection == .preset(minutes)) { selection = .preset(minutes) }
                        .accessibilityIdentifier(AccessibilityID.Focus.presetDuration(minutes))
                }
            }
            ActionGridLayout {
                if let blockLabel {
                    capsule(blockLabel, isSelected: selection == .blockEnd) { selection = .blockEnd }
                }
                capsule(String(localized: "Andere …"), isSelected: selection == .other) { selection = .other }
                    .accessibilityIdentifier(AccessibilityID.Focus.customDuration)
            }
            if selection == .other {
                ValueStepper("Dauer", value: $customMinutes, in: FocusTimerSettings.workRange, step: 5, kind: .durationMinutes,
                             unit: "min", display: ValueStepper.minutesText)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.task?.title ?? request.block?.title ?? String(localized: "Fokus"))
                .font(.title3.weight(.semibold))
            if let block = request.block {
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

    /// Remembers a choice in minutes, closes the sheet and starts after it is gone (no sheet over a sheet).
    private func start() {
        let choice = choice
        if case .minutes(let minutes) = choice { environment.settings.focusLastStartMinutes = minutes }
        let focus = environment.focus
        let request = request
        focus.pendingStart = nil
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            await focus.start(task: request.task, block: request.block, choice: choice)
        }
    }
}

struct FocusStartPreview {
    let blockLabel: String?
    let endTime: String?

    init(base: FocusTimerSettings, choice: FocusStartChoice, block: CalendarEvent?, now: Date,
         calendar: Calendar, locale: Locale = .current) {
        let remaining = block.map { FocusStart.remainingMinutes(blockStart: $0.start, blockEnd: $0.end, now: now) }
        if let block, let remaining {
            let minutes = FocusStart.settings(base: base, choice: .untilBlockEnd, blockRemainingMinutes: remaining).workMinutes
            // A future block or a duration outside the timer limits can end at a different time.
            let end = now.addingTimeInterval(TimeInterval(minutes * 60))
            blockLabel = calendar.isDate(end, equalTo: block.end, toGranularity: .minute)
                ? String(localized: "Bis Blockende · \(minutes) min")
                : String(localized: "Zeitblock · \(minutes) min")
        } else {
            blockLabel = nil
        }
        let settings = FocusStart.settings(base: base, choice: choice, blockRemainingMinutes: remaining)
        let state = FocusTimerState(start: now, settings: settings)
        endTime = FocusTimerRules.sessionEnd(of: state).map { end in
            let sameDay = calendar.isDate(now, inSameDayAs: end)
            return end.formatted(Date.FormatStyle(date: sameDay ? .omitted : .abbreviated, time: .shortened, locale: locale,
                                                  calendar: calendar, timeZone: calendar.timeZone))
        }
    }
}
