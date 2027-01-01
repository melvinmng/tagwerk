import SwiftUI

/// A solid surface keeps the notice legible over scrolling content. The button has a target
/// of at least 44 pt and its ring shows the time that remains.
/// The button undoes the action by default; a notice may give it another title, symbol and hint (e.g. "Auf GitHub öffnen").
struct UndoCapsuleContent: View {
    let title: String
    var titleLineLimit: Int? = 2
    var caption: LocalizedStringResource = "Erledigt"
    var symbol = "checkmark.circle.fill"
    var actionTitle: LocalizedStringResource = "Rückgängig"
    var actionSymbol = "arrow.uturn.backward"
    let actionHint: LocalizedStringResource
    /// `false` hides the button: a plain confirmation that cannot be undone.
    var showsAction = true
    /// Total time of the countdown in seconds.
    let duration: TimeInterval
    /// When the countdown ends; `nil` while no countdown runs (screen reader, UI test mode): the ring stays full.
    let expiresAt: Date?
    let onAction: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var ringSize: CGFloat = 26
    @State private var remaining: CGFloat = 1

    var body: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 10) {
                    label
                    if showsAction { actionButton }
                }
            } else {
                HStack(spacing: 12) {
                    label
                    Spacer(minLength: 8)
                    if showsAction { actionButton }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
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
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(symbol == "checkmark.circle.fill" ? Color.greenText : Color.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(caption).font(.caption).foregroundStyle(.secondaryText)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(titleLineLimit)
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
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: min(ringSize, 36), height: min(ringSize, 36))
                .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    Text(actionTitle).font(.body.weight(.semibold)).fixedSize()
                    Text(actionTitle).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .buttonStyle(UndoCapsuleButtonStyle())
        .layoutPriority(1)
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
            .padding(.vertical, 3)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.30 : 0.18), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Where the confirmation capsules that float over a tab (not those inside a safe area inset) sit (FO5b).
enum UndoCapsuleMetrics {
    /// Distance from the safe-area bottom. The floating iOS tab bar has a touch region above its visible frame.
    /// Leave an additional 44-point target clear so a capsule's action cannot switch tabs instead of undoing.
    static let baseInset: CGFloat = 104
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

/// Where the central capsule is drawn: over the tab bar of the root view, or as bottom inset of a surface's content (a sheet, or a page
/// with a bar of its own at the bottom, where the capsule sits above the bar).
enum UndoCapsulePlacement: Equatable {
    case tabLevel(accessoryVisible: Bool)
    case sheet
    /// Place the notice and a persistent action bar in the same bottom inset.
    case aboveFooter
    /// Reserve the whole footer outside a sheet's navigation stack, including at the largest text sizes.
    case belowNavigation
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
            content.safeAreaInset(edge: .bottom, spacing: 0) { insetCapsule }
        case .aboveFooter:
            VStack(spacing: 0) {
                insetCapsule
                content
            }
        case .belowNavigation:
            VStack(spacing: 0) {
                content.frame(maxHeight: .infinity)
                insetCapsule
            }
        }
    }

    private var insetCapsule: some View {
        capsule
            .padding(.top, visibleNotice == nil ? 0 : 6)
            .background(visibleNotice == nil ? Color.clear : Color(.systemGroupedBackground))
    }

    @ViewBuilder private var capsule: some View {
        let undo = environment.undo
        ZStack {
            if let notice = visibleNotice {
                UndoCapsuleContent(title: notice.title, titleLineLimit: notice.titleLineLimit,
                                   caption: notice.caption, symbol: notice.symbol,
                                   actionTitle: notice.actionTitle, actionSymbol: notice.actionSymbol, actionHint: notice.actionHint,
                                   showsAction: notice.showsAction,
                                   duration: notice.duration, expiresAt: notice.expiresAt,
                                   onAction: {
                                       if let link = notice.link { openURL(link) }
                                       undo.perform()
                                   })
                    .id(notice.id)
                    // Keep the action in its final hit area throughout presentation. A moving
                    // capsule can pass over a native tab bar or a task row during a tap.
                    .transition(.opacity)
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
