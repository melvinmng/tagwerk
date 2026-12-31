import SwiftUI
import TagwerkCore

/// The focus timer sheet (FO1b, FO2b, FO6b): the task on top, the remaining time in a ring with its end, three round
/// buttons, and below them what comes next today.
struct FocusTimerView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var askingToStop = false
    @State private var schedule = FocusSchedule()

    private var focus: FocusTimerModel { environment.focus }

    var body: some View {
        if let target = focus.studyReview {
            StudyReview(target: target, store: StudyGoalStore(context: environment.modelContainer.mainContext,
                                                             settings: environment.settings), fromFocus: true)
                .id(target.id)
        } else {
            timer
        }
    }

    private var timer: some View {
        NavigationStack {
            Group {
                if let session = focus.session {
                    // One update per second, only while this sheet is on screen.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let snapshot = focus.snapshot(at: context.date) {
                            content(session: session, snapshot: snapshot, date: context.date)
                        }
                    }
                } else {
                    ContentUnavailableView("Kein Fokus läuft", systemImage: "timer")
                }
            }
            .navigationTitle("Fokus-Timer")
            .opaqueNavigationBar(Color(.systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SheetToolbarButton(.close) { focus.isPresented = false } }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { FocusSettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(Text("Fokus-Einstellungen"))
                }
            }
            .confirmationDialog("Fokus beenden?", isPresented: $askingToStop, titleVisibility: .visible) {
                Button("Beenden", role: .destructive) { AppTelemetry.client.record(.focusFinish); Task { await focus.stop() } }
                Button("Weitermachen", role: .cancel) {}
            } message: {
                Text(FocusTimerText.stopMessage(focusedSeconds: focus.snapshot(at: focus.now())?.focusedSeconds ?? 0,
                                                title: focus.session?.title ?? ""))
            }
        }
    }

    // MARK: Content

    private func content(session: FocusTimerModel.Session, snapshot: FocusTimerSnapshot, date: Date) -> some View {
        let planning = environment.planning
        // Every planning reload advances this token, including EventKit changes and new travel times.
        let request = FocusSchedule.Request(sessionID: session.id, date: date, calendar: planning.calendar,
                                            planRevision: planning.pendingClearToken, isActive: scenePhase == .active)
        let upcoming = schedule.rows(for: request, blockEventID: session.blockEventID, at: date)
        let departure = upcoming.first(where: isDeparture)
        return ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text(session.title.isEmpty ? String(localized: "Fokus") : session.title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    if let profile = session.profile, !profile.name.isEmpty {
                        VStack(spacing: 2) {
                            Text(verbatim: profile.name)
                            if let load = profile.load { Text("Anspruch · \(TaskLoadText.choiceName(load))") }
                        }
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("focus.profile.running")
                    }
                    Text(FocusTimerText.phaseLine(phase: snapshot.phase, settings: session.state.settings))
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                }
                if let dayStart = request?.dayStart, let departure {
                    let layout = typeSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        Text(dayStart.addingTimeInterval(Double(departure.startMinutes) * 60), style: .time)
                            .monospacedDigit()
                        rowText(departure, dayStart: dayStart, calendar: environment.planning.calendar)
                    }
                    .font(.headline).padding(12)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .combine)
                }
                if snapshot.phase == .finished {
                    Text(FocusTimerText.focusedText(seconds: snapshot.focusedSeconds))
                        .font(.largeTitle.weight(.semibold))
                    if session.study != nil { finishStudy(session) }
                    finishedChoices(session: session)
                } else {
                    FocusRing(remainingSeconds: snapshot.remainingSeconds, phaseSeconds: snapshot.phaseSeconds,
                              isBreak: snapshot.phase.isBreak, isPaused: snapshot.isPaused,
                              endsAt: FocusTimerText.endsAt(snapshot.phaseEnd, calendar: environment.planning.calendar),
                              diameter: typeSize.isAccessibilitySize ? 170 : 240)
                    buttons(session: session, snapshot: snapshot)
                    if session.study != nil { finishStudy(session) }
                    FocusShieldStatus(shield: focus.shield, date: date)
                    if snapshot.phase.isBreak {
                        Button { Task { await focus.skipBreak() } } label: {
                            Label("Pause überspringen", systemImage: "forward.fill")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let dayStart = request?.dayStart {
                    upNextSection(rows: upcoming.filter { $0 != departure }, dayStart: dayStart)
                }
            }
            .padding()
        }
        .task(id: request) {
            await schedule.refresh(request) { day in
                guard let plan = await planning.dayPlans(in: day...day, withDeadlines: false).first else { return [] }
                return planning.timeline(for: plan)
            }
        }
    }

    /// Beenden, Pausieren/Fortsetzen and Erledigt; "Erledigt" only for a session with a task (nothing to tick off otherwise).
    private func buttons(session: FocusTimerModel.Session, snapshot: FocusTimerSnapshot) -> some View {
        let stop = FocusRoundButton(title: "Beenden", systemImage: "stop.fill", identifier: AccessibilityID.Focus.stop) { askToStop(snapshot) }
        let pause = FocusRoundButton(title: snapshot.isPaused ? "Fortsetzen" : "Pausieren",
                                     systemImage: snapshot.isPaused ? "play.fill" : "pause.fill", isProminent: true,
                                     identifier: AccessibilityID.Focus.pause) {
            AppTelemetry.client.record(snapshot.isPaused ? .focusResume : .focusPause)
            Task { await snapshot.isPaused ? focus.resume() : focus.pause() }
        }
        let done = FocusRoundButton(title: "Erledigt", systemImage: "checkmark", identifier: AccessibilityID.Focus.done) {
            AppTelemetry.client.record(.focusFinish); Task { await focus.finish(.complete) }
        }
        let hasTask = session.taskKey != nil
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            stop
            pause
            if hasTask { done }
        }
    }

    private func finishStudy(_ session: FocusTimerModel.Session) -> some View {
        Button {
            AppTelemetry.client.record(.focusFinish)
            Task { await focus.finishStudy(sessionID: session.id) }
        } label: {
            Text("Lernen abschließen und bewerten")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("study.finish")
    }

    /// After the whole session: the four choices of before.
    @ViewBuilder
    private func finishedChoices(session: FocusTimerModel.Session) -> some View {
        VStack(spacing: 12) {
            if session.taskKey != nil {
                Button { AppTelemetry.client.record(.focusFinish); Task { await focus.finish(.complete) } } label: {
                    Label("Aufgabe abschließen", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            Button { AppTelemetry.client.record(.focusStart); Task { await focus.finish(.keepGoing) } } label: {
                Label("Neue Fokusrunde starten", systemImage: "forward.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            if session.taskKey != nil {
                Button { AppTelemetry.client.record(.focusFinish); Task { await focus.finish(.postpone) } } label: {
                    Label("Aufgabe verschieben", systemImage: "calendar").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Button("Nur Timer schließen") { AppTelemetry.client.record(.focusFinish); Task { await focus.stop() } }
                .buttonStyle(.borderless)
        }
    }

    // MARK: Danach

    private nonisolated func isDeparture(_ row: FocusUpNextRow) -> Bool {
        if case .departure = row.kind { return true }
        return false
    }

    @ViewBuilder
    private func upNextSection(rows: [FocusUpNextRow], dayStart: Date) -> some View {
        let calendar = environment.planning.calendar
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Danach").font(.headline)
                ForEach(rows) { row in
                    let startDate = dayStart.addingTimeInterval(TimeInterval(row.startMinutes * 60))
                    let layout = typeSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                    layout {
                        Text(DateText.time(startDate, calendar: calendar)).font(.subheadline.weight(.semibold))
                            .monospacedDigit().foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: true, vertical: false)
                        rowText(row, dayStart: dayStart, calendar: calendar)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func rowText(_ row: FocusUpNextRow, dayStart: Date, calendar: Calendar) -> some View {
        switch row.kind {
        case .blockEnd(let title):
            VStack(alignment: .leading, spacing: 2) {
                Text("Blockende")
                Text(title).font(.caption).foregroundStyle(.secondaryText)
            }
        case .departure(let minutes):
            Label("Losfahren · \(minutes) min", systemImage: "car.fill")
        case .entry(let title, let endMinutes):
            let endDate = dayStart.addingTimeInterval(TimeInterval(endMinutes * 60))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text("bis \(DateText.time(endDate, calendar: calendar))")
                    .font(.caption).foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Stopping

    /// Within the first minute nothing is left of the session, so no question is needed.
    private func askToStop(_ snapshot: FocusTimerSnapshot) {
        if snapshot.focusedSeconds < FocusReward.discardSeconds {
            AppTelemetry.client.record(.focusFinish); Task { await focus.stop() }
        } else {
            askingToStop = true
        }
    }
}

/// The remaining time of the phase as a ring, with the time of its end inside.
struct FocusRing: View {
    let remainingSeconds: Int
    let phaseSeconds: Int
    let isBreak: Bool
    let isPaused: Bool
    let endsAt: String?
    let diameter: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder private var status: some View {
        if isPaused {
            Text("Pausiert").font(.subheadline).foregroundStyle(.secondaryText)
        } else if let endsAt {
            Text(endsAt).font(.subheadline).foregroundStyle(.secondaryText)
        }
    }

    private var fraction: Double {
        guard phaseSeconds > 0 else { return 0 }
        return min(1, max(0, Double(remainingSeconds) / Double(phaseSeconds)))
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(isBreak ? Color.green : Color.accentColor, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 4) {
                    Text(FocusTimerText.clock(remainingSeconds))
                        .font(.system(size: diameter * 0.26, weight: .semibold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    if !typeSize.isAccessibilitySize { status }
                }
                .padding(.horizontal, 24)
            }
            .frame(width: diameter, height: diameter)
            .padding(7)
            if typeSize.isAccessibilitySize { status }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(FocusTimerText.spoken(remainingSeconds)))
        .accessibilityValue(Text(isPaused ? String(localized: "Pausiert") : endsAt ?? ""))
    }
}

/// Captions move beside the symbol when they no longer fit below three round controls.
private struct FocusRoundButton: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: LocalizedStringKey
    let systemImage: String
    var isProminent = false
    let identifier: String
    let action: () -> Void

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 6))
        let diameter: CGFloat = stacked ? 48 : 64
        Button(action: action) {
            layout {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                    .font(.title2.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: diameter, height: diameter)
                    .background(Circle().fill(isProminent ? Color.accentColor : Color(.secondarySystemFill)))
                    .foregroundStyle(isProminent ? Color(.systemBackground) : Color.primary)
                Text(title)
                    .font(stacked ? .body : .caption)
                    .multilineTextAlignment(stacked ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.primary)
            }
            .frame(minWidth: 72, maxWidth: stacked ? .infinity : nil, alignment: stacked ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(identifier)
    }
}
