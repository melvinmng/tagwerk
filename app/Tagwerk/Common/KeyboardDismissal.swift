import SwiftUI
import UIKit

// App-wide keyboard dismissal (#184, #177).
//
// Building blocks for every screen with text input:
// - A window-wide tap recognizer (installed once through `KeyboardDismissalInstaller`) closes the keyboard on a tap
//   outside of any text input. Sheets live in the same window, so they are covered without extra work. The keyboard closes one
//   run loop turn after the tap, so a control that the tap hit (button, segment, row) performs its action first.
// - `.keepsKeyboardOnTap()` marks an input bar at the screen edge: a tap on it (for example "send") keeps the keyboard open.
// - `.keyboardDoneButton()` adds a keyboard symbol button ("Tastatur ausblenden") above the keyboard for fields without a
//   closing Return key (multi-line fields, number pads). Single-line fields close with the Return key, which reads "Fertig"
//   because the root view sets `.submitLabel(.done)` (#188 TA1a, TA2a).
// - Scrolling closes the keyboard through `.scrollDismissesKeyboard(.interactively)` on each Form, List and ScrollView
//   that contains inputs or sits above an input bar.

/// Decides whether a tap closes the keyboard. Pure, so the rules are testable without UIKit.
enum KeyboardTapPolicy {
    /// - Parameters:
    ///   - isKeyboardVisible: Whether the keyboard is currently on screen.
    ///   - touchIsInTextInput: Whether the tap landed on a text input (or a view inside one); the focus then moves there.
    ///   - point: The tap location in window coordinates.
    ///   - keepZones: Frames in window coordinates where a tap must keep the keyboard open.
    static func shouldDismiss(isKeyboardVisible: Bool, touchIsInTextInput: Bool, point: CGPoint, keepZones: [CGRect]) -> Bool {
        guard isKeyboardVisible, !touchIsInTextInput else { return false }
        return !keepZones.contains { $0.contains(point) }
    }
}

/// Registry of the views marked with `.keepsKeyboardOnTap()`. It keeps weak references to UIKit anchors and
/// converts their bounds into window coordinates at tap time, so the frames match `UITouch.location(in: nil)`
/// in sheets as well (SwiftUI's `.global` space is not guaranteed to be the window space there).
@MainActor
final class KeyboardKeepZones {
    static let shared = KeyboardKeepZones()

    private let anchors = NSHashTable<UIView>.weakObjects()

    /// Frames in window coordinates of all anchors that are currently in a window.
    var frames: [CGRect] {
        anchors.allObjects.compactMap { view in
            guard view.window != nil else { return nil }
            return view.convert(view.bounds, to: nil)
        }
    }

    func add(_ view: UIView) { anchors.add(view) }

    func remove(_ view: UIView) { anchors.remove(view) }
}

/// Owns the window-wide tap recognizer. The recognizer never cancels or delays touches and recognizes
/// together with every other gesture, so rows, buttons, menus and swipe actions behave as before.
@MainActor
final class KeyboardDismissalController: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismissalController()

    private let recognizers = NSMapTable<UIWindow, UITapGestureRecognizer>.weakToStrongObjects()
    private let keepZones: KeyboardKeepZones
    private var isKeyboardVisible = false
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []
    /// Runs the closing of the keyboard after the current touch sequence; replaced in tests.
    private let schedule: (@escaping @MainActor () -> Void) -> Void
    private let endEditing: (UIWindow) -> Void

    init(keepZones: KeyboardKeepZones = .shared,
         schedule: @escaping (@escaping @MainActor () -> Void) -> Void = { work in DispatchQueue.main.async(execute: work) },
         endEditing: @escaping (UIWindow) -> Void = { $0.endEditing(true) }) {
        self.keepZones = keepZones
        self.schedule = schedule
        self.endEditing = endEditing
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isKeyboardVisible = true }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isKeyboardVisible = false }
            },
        ]
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Attaches a recognizer to `window`; calling it again for the same window does nothing.
    func install(on window: UIWindow) {
        guard recognizers.object(forKey: window) == nil else { return }
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delegate = self
        window.addGestureRecognizer(recognizer)
        recognizers.setObject(recognizer, forKey: window)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        dismissKeyboardAfterTouchSequence(in: recognizer.view as? UIWindow)
    }

    /// Closes the keyboard one run loop turn after the tap, not synchronously. The recognizer ends before the touched control gets
    /// its touch-up. Closing the keyboard right there re-lays out the sheet (it shrinks to a smaller detent and the content moves),
    /// so the control has left the touch location when the touch-up arrives and does not act: the first tap only closed the keyboard
    /// (Bible Study book search, meal sheet segment). One turn later the touch sequence is complete and the control has acted.
    func dismissKeyboardAfterTouchSequence() {
        schedule { [weak self] in
            guard let self else { return }
            let windows = (self.recognizers.keyEnumerator().allObjects as? [UIWindow]) ?? []
            for window in windows {
                self.endEditing(window)
            }
        }
    }

    private func dismissKeyboardAfterTouchSequence(in window: UIWindow?) {
        guard let window else {
            dismissKeyboardAfterTouchSequence()
            return
        }
        schedule { [weak self, weak window] in
            guard let self, let window else { return }
            self.endEditing(window)
        }
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        KeyboardTapPolicy.shouldDismiss(isKeyboardVisible: isKeyboardVisible,
                                        touchIsInTextInput: Self.isInTextInput(touch.view),
                                        point: touch.location(in: nil),
                                        keepZones: keepZones.frames)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// Walks up from the touched view: a text input, search bar or any view inside one counts.
    private static func isInTextInput(_ view: UIView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is UITextField || candidate is UITextView || candidate is UISearchBar { return true }
            current = candidate.superview
        }
        return false
    }
}

/// Zero-size anchor that installs the window-wide recognizer once its window is known.
/// Place it once in the root view; hosted unit tests do not install it.
struct KeyboardDismissalInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView { AnchorView() }

    func updateUIView(_ uiView: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
            MainActor.assumeIsolated { KeyboardDismissalController.shared.install(on: window) }
        }
    }
}

// MARK: - Modifiers

extension View {
    /// Marks an input bar (chat composer, shopping bar, quick capture): a tap on it keeps the keyboard open.
    func keepsKeyboardOnTap() -> some View { modifier(KeepsKeyboardOnTap()) }

    /// Shows a keyboard symbol button above the keyboard while this field has focus. For fields without a closing Return key
    /// (multi-line fields, number pads). Apply it directly to the field; the focus state is kept internally. The Return key of
    /// the field inserts a line, so it keeps the label "return" instead of the app-wide "Fertig".
    func keyboardDoneButton() -> some View { modifier(OwnFocusDoneButton()) }

    /// Same as `keyboardDoneButton()` for a field that already tracks its focus.
    func keyboardDoneButton(focus: FocusState<Bool>.Binding, singleInput: Bool = false) -> some View {
        modifier(KeyboardDoneButton(focus: focus, singleInput: singleInput))
    }
}

private struct KeepsKeyboardOnTap: ViewModifier {
    func body(content: Content) -> some View {
        content.background(KeepZoneAnchor())
    }
}

/// Invisible UIKit view behind a marked input bar. It never receives touches; it only gives the registry
/// a frame that UIKit can convert into window coordinates.
private struct KeepZoneAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {}

    final class AnchorView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            MainActor.assumeIsolated {
                if window != nil { KeyboardKeepZones.shared.add(self) } else { KeyboardKeepZones.shared.remove(self) }
            }
        }
    }
}

private struct KeyboardDoneButton: ViewModifier {
    let focus: FocusState<Bool>.Binding
    var singleInput = false

    func body(content: Content) -> some View {
        content.toolbar {
            // Register before autofocus in a single-input form. Multiple inputs share the toolbar by focus.
            if singleInput || focus.wrappedValue {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { focus.wrappedValue = false } label: { Image(systemName: "keyboard.chevron.compact.down") }
                        .accessibilityLabel("Tastatur ausblenden")
                        .accessibilityIdentifier(AccessibilityID.Common.hideKeyboard)
                }
            }
        }
    }
}

private struct OwnFocusDoneButton: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .submitLabel(.return)
            .modifier(KeyboardDoneButton(focus: $isFocused))
    }
}
