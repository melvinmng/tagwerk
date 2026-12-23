import SwiftUI
import UIKit

/// A sheet or an editor already presented by a tab must neither hide an alarm
/// nor lose its unsaved draft. Only the alarm's own window goes away on completion.
@MainActor
final class WakeWindow {
    static let shared = WakeWindow()
    private var window: UIWindow?
    private weak var previous: UIWindow?
    private var displayed: UUID?

    func closePreview(_ id: UUID) -> Bool {
        guard displayed == id else { return false }
        show(nil)
        return true
    }

    func show(_ run: WakeRun?) {
        guard let run else {
            let restoreKey = window?.isKeyWindow == true
            window?.isHidden = true
            window?.rootViewController = nil
            window = nil
            displayed = nil
            if restoreKey, let previous, !previous.isHidden { previous.makeKey() }
            previous = nil
            return
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        if displayed == run.id, window?.windowScene === scene { return }
        if window?.windowScene !== scene {
            window?.isHidden = true
            previous = scene.keyWindow
            previous?.endEditing(true)
            let overlay = UIWindow(windowScene: scene)
            overlay.windowLevel = .normal + 1
            overlay.overrideUserInterfaceStyle = .dark
            window = overlay
        }
        displayed = run.id
        window?.rootViewController = UIHostingController(rootView: WakeMission(run: run).modifier(UITestAppearance()))
        window?.makeKeyAndVisible()
    }
}

struct WakePresentation: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content
            .onChange(of: WakeStore.shared.active?.id, initial: true) { _, _ in
                presentWakeAlarm()
            }
            .task(id: scenePhase) {
                if scenePhase == .active {
                    presentWakeAlarm()
                    await WakeStore.shared.observeSchedule()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                presentWakeAlarm()
                Task { await WakeStore.shared.setBackgrounded(false) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                if !UITestMode.isActive { Task { await WakeStore.shared.restoreSeries() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                guard scenePhase == .active, !UITestMode.isActive else { return }
                Task { await WakeStore.shared.restoreSeries() }
            }
    }

    private func presentWakeAlarm() {
        let run = WakeStore.shared.active
        if run != nil && environment.voiceMode.isRunning { environment.voiceMode.end() }
        WakeWindow.shared.show(run)
    }
}
