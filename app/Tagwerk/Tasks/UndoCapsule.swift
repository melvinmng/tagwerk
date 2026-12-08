import SwiftUI

/// Confirmation after an action (mockup 1A, UNDO-6 G1): the glass sits on the capsule only; the button inside is a tinted
/// button with a hit area of at least 44 pt, so it never depends on nested glass. The button's ring shows the remaining time.
/// The button undoes the action by default; a notice may give it another title, symbol and hint (e.g. "Auf GitHub öffnen").
struct UndoCapsuleContent: View {
    let title: String
    var caption: LocalizedStringResource = "Erledigt"
    var symbol = "checkmark.circle.fill"
    var actionTitle: LocalizedStringResource = "Rückgängig"
    var actionSymbol = "arrow.uturn.backward"
    var actionHint: LocalizedStringResource = "Markiert die Aufgabe wieder als offen"
    /// Total time of the countdown in seconds.
    let duration: TimeInterval
    /// When the countdown ends; `nil` while no countdown runs (screen reader, UI test mode): the ring stays full.
    let expiresAt: Date?
    let onAction: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var remaining: CGFloat = 1

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) { label; actionButton }
            } else {
                HStack(spacing: 12) { label; Spacer(minLength: 8); actionButton }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal)
        .padding(.bottom, 4)
        .onAppear(perform: startRing)
    }

    /// The ring starts at the share that is left, so a capsule that appears again (another tab or sheet) shows the real remaining time.
    private func startRing() {
        guard let expiresAt, duration > 0 else {
            remaining = 1
            return
        }
        let left = max(0, expiresAt.timeIntervalSinceNow)
        remaining = CGFloat(min(1, left / duration))
        if !reduceMotion, left > 0 {
            withAnimation(.linear(duration: left)) { remaining = 0 }
        }
    }

    private var label: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.black, .green)
            VStack(alignment: .leading, spacing: 1) {
                Text(caption).font(.caption).foregroundStyle(.secondaryText)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var actionButton: some View {
        Button(action: onAction) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(.secondary.opacity(0.3), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: remaining)
                        .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: actionSymbol).font(.caption.weight(.bold))
                }
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
                Text(actionTitle).fontWeight(.semibold)
            }
        }
        .buttonStyle(UndoCapsuleButtonStyle())
        .accessibilityHint(Text(actionHint))
    }
}

/// The button of the capsule: a tinted capsule without glass of its own, at least 44 pt high, tappable on its whole shape.
struct UndoCapsuleButtonStyle: ButtonStyle {
    static let minimumHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: Self.minimumHeight)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.30 : 0.18), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Confirmation capsule with a timer of its own, for the parts of the app that are not on the central `UndoCenter` yet (capture,
/// weight, drinks, shopping). Showing one closes the central capsule: the younger confirmation wins.
struct UndoCapsule: View {
    let title: String
    var caption: LocalizedStringResource = "Erledigt"
    var symbol = "checkmark.circle.fill"
    let duration: TimeInterval
    var actionTitle: LocalizedStringResource = "Rückgängig"
    var actionSymbol = "arrow.uturn.backward"
    var actionHint: LocalizedStringResource = "Markiert die Aufgabe wieder als offen"
    /// Spoken on appear; `nil` keeps "<caption>: <title>. Rückgängig verfügbar."
    var announcement: String? = nil
    /// Action of the button.
    let onUndo: () -> Void
    let onExpire: () -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(AppEnvironment.self) private var environment: AppEnvironment?
    @State private var startedAt = Date()

    /// No countdown for screen-reader users and in the UI test mode: the ring stays full.
    private var expiresAt: Date? {
        voiceOverEnabled || UITestMode.isActive ? nil : startedAt.addingTimeInterval(duration)
    }

    var body: some View {
        UndoCapsuleContent(title: title, caption: caption, symbol: symbol, actionTitle: actionTitle, actionSymbol: actionSymbol,
                           actionHint: actionHint, duration: duration, expiresAt: expiresAt, onAction: onUndo)
            .onAppear {
                environment?.undo.dismissCurrent()
                let spokenCaption = String(localized: caption)
                AccessibilityNotification.Announcement(
                    announcement ?? String(localized: "\(spokenCaption): \(title). Rückgängig verfügbar.")).post()
            }
            .task {
                // Screen-reader users get no time limit; the capsule stays until the next action.
                // The UI tests need time between the action and the tap on "Rückgängig", like screen-reader users.
                guard !voiceOverEnabled, !UITestMode.isActive else { return }
                try? await Task.sleep(for: .seconds(duration))
                if !Task.isCancelled { onExpire() }
            }
    }
}

/// Where the confirmation capsules that float over a tab (not those inside a safe area inset) sit (FO5b).
enum UndoCapsuleMetrics {
    /// Distance of a capsule from the bottom edge without an accessory above the tab bar.
    static let baseInset: CGFloat = 60
    /// Height the accessory above the tab bar takes: the bar of a running focus session or of a running Bible study session.
    static let accessoryHeight: CGFloat = 52

    /// The tab bar has one accessory (see `RootView`): the focus bar, or else the bar of the open Bible study session.
    static func isAccessoryVisible(focusRunning: Bool, bibleSessionOpen: Bool) -> Bool {
        focusRunning || bibleSessionOpen
    }

    /// Distance of an undo capsule from the bottom edge; larger while an accessory is shown above the tab bar.
    static func bottomInset(accessoryVisible: Bool) -> CGFloat {
        baseInset + (accessoryVisible ? accessoryHeight : 0)
    }
}

/// Where the central capsule is drawn: over the tab bar of the root view, or inside a sheet (as bottom inset of its content).
enum UndoCapsulePlacement: Equatable {
    case tabLevel(accessoryVisible: Bool)
    case sheet
}

/// Draws the notice of the `UndoCenter` if this surface is the topmost host. A sheet that stays open after "Erledigt" hangs it on
/// its content; the root view hangs it on the tab view. A host registers while it is on screen and the newest one shows the capsule.
private struct UndoCapsuleHost: ViewModifier {
    let placement: UndoCapsulePlacement
    @Environment(AppEnvironment.self) private var environment
    @State private var hostID = UUID()

    private var visibleNotice: UndoCenter.Notice? {
        environment.undo.topHost == hostID ? environment.undo.notice : nil
    }

    func body(content: Content) -> some View {
        placed(content)
            .onAppear { environment.undo.register(host: hostID) }
            .onDisappear { environment.undo.unregister(host: hostID) }
    }

    @ViewBuilder private func placed(_ content: Content) -> some View {
        switch placement {
        case .tabLevel(let accessoryVisible):
            content.overlay(alignment: .bottom) {
                capsule.padding(.bottom, UndoCapsuleMetrics.bottomInset(accessoryVisible: accessoryVisible))
            }
        case .sheet:
            content.safeAreaInset(edge: .bottom, spacing: 0) { capsule }
        }
    }

    @ViewBuilder private var capsule: some View {
        let undo = environment.undo
        ZStack {
            if let notice = visibleNotice {
                UndoCapsuleContent(title: notice.title, caption: notice.caption, symbol: notice.symbol,
                                   actionTitle: notice.actionTitle, actionSymbol: notice.actionSymbol, actionHint: notice.actionHint,
                                   duration: notice.duration, expiresAt: notice.expiresAt,
                                   onAction: {
                                       if let link = notice.link { openURL(link) }
                                       undo.perform()
                                   })
                    .id(notice.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: visibleNotice?.id)
    }

    @Environment(\.openURL) private var openURL
}

extension View {
    /// Makes this surface a place the central confirmation capsule can appear on (see `UndoCenter`).
    func undoCapsuleHost(_ placement: UndoCapsulePlacement) -> some View {
        modifier(UndoCapsuleHost(placement: placement))
    }
}
