import SwiftUI
import TagwerkCore

/// One line above the tab bar while a focus session runs: progress ring, title, remaining time and the pause button
/// (FO5b). A tap opens the timer sheet. Green with the name of the break during a break. In the small placement of the tab
/// bar (the bar is minimised) only the ring and the remaining time are shown.
struct FocusAccessoryBar: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    private var focus: FocusTimerModel { environment.focus }

    var body: some View {
        if let session = focus.session {
            // One update per second, only for the bar.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let snapshot = focus.snapshot(at: context.date) {
                    bar(session: session, snapshot: snapshot)
                }
            }
        }
    }

    static func openTimer(_ focus: FocusTimerModel) {
        focus.isPresented = true
    }

    private func bar(session: FocusTimerModel.Session, snapshot: FocusTimerSnapshot) -> some View {
        let timer = FocusTimerPresentation(title: session.title, snapshot: snapshot)
        let isBreak = snapshot.phase.isBreak
        let tint: Color = isBreak ? .greenText : .accentColor
        let isCompact = placement == .inline
        let title = isBreak ? FocusTimerText.phaseName(snapshot.phase) : (session.title.isEmpty ? String(localized: "Fokus") : session.title)
        let fraction = snapshot.phaseSeconds > 0 ? min(1, max(0, Double(snapshot.remainingSeconds) / Double(snapshot.phaseSeconds))) : 0
        return HStack(spacing: 10) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                Circle().trim(from: 0, to: fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 26, height: 26)
            if !isCompact {
                // The system accessory has a fixed height. Keep the clock and action
                // visible when only the accessibility label can fit the full title.
                ViewThatFits(in: .horizontal) {
                    Text(title).font(.subheadline.weight(.semibold)).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                Spacer(minLength: 8)
            }
            Text(verbatim: timer.clock ?? FocusTimerText.phaseName(.finished))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            if !isCompact, let action = timer.barAction {
                Button { Task { await action.perform(on: focus) } } label: {
                    Image(systemName: action == .resume ? "play.fill" : "pause.fill")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
        .onTapGesture { Self.openTimer(focus) }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.Focus.bar)
        .accessibilityLabel(Text(verbatim: timer.title))
        .accessibilityValue(Text(verbatim: timer.accessibilityValue))
        .accessibilityHint(Text(verbatim: timer.barHint))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { Self.openTimer(focus) }
        .accessibilityActions {
            if let action = timer.barAction {
                Button(action.title) { Task { await action.perform(on: focus) } }
            }
        }
        .onChange(of: snapshot.phase == .finished) { _, finished in
            if finished && !focus.isPresented {
                AccessibilityNotification.Announcement(String(localized: "Fokuszeit vorbei")).post()
            }
        }
    }
}

extension FocusTimerPresentation.BarAction {
    @MainActor
    func perform(on focus: FocusTimerModel) async {
        switch self {
        case .pause:
            AppTelemetry.client.record(.focusPause)
            await focus.pause()
        case .resume:
            AppTelemetry.client.record(.focusResume)
            await focus.resume()
        }
    }
}
