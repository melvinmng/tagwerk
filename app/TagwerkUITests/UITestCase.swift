import XCTest

/// Base class of all UI tests: starts the app in the UI test mode (in-memory store, demo data, offline,
/// German) and waits until the demo data exists. Tests wait only with `waitForExistence`, never with `sleep`;
/// `waitUntilScreenIsStable()` waits for a condition too (two identical snapshots of the screen in a row).
/// The simulator needs calendar and reminder access before the run (`app/test-all.sh` grants it with `simctl privacy`).
@MainActor
class UITestCase: XCTestCase {
    func assertChatGPTPlanNotice() {
        let notice = app.staticTexts["chatGPT.planNotice"].firstMatch
        guard notice.fastWaitForExistence(timeout: Self.timeout) else { return XCTFail("Missing plan notice") }
        for phrase in ["Plus", "Pro", "ChatGPT Free", "Kalender", "ohne ChatGPT"] {
            XCTAssertTrue(notice.label.contains(phrase), "Missing information: \(phrase)")
        }
        let login = app.buttons["Mit ChatGPT anmelden"].firstMatch
        XCTAssertTrue(login.fastWaitForExistence(timeout: Self.timeout))
        XCTAssertLessThanOrEqual(notice.frame.maxY, login.frame.minY)
    }

    private(set) var app: XCUIApplication!

    /// Optional manual CI artifact. Never capture a live account, another app or system UI.
    static func exportLayout(_ app: XCUIApplication, screen: String) throws {
        guard let path = ProcessInfo.processInfo.environment["TAGWERK_LAYOUT_DIR"], !path.isEmpty,
              app.launchArguments.contains("-TagwerkUITest"), app.state == .runningForeground else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let name = screen.components(separatedBy: allowed.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let file = directory.appendingPathComponent("\(name.prefix(72))-\(UUID().uuidString.prefix(8)).png")
        try app.screenshot().pngRepresentation.write(to: file, options: .atomic)
    }

    /// Default wait for an element that the app shows after some work.
    static let timeout: TimeInterval = 10

    /// Snapshot coordinates can subtract to 43.99999999999997 for an exact 44-point target.
    /// Only tolerate floating-point noise, far less than a single physical pixel.
    static let minimumTapTarget: CGFloat = 44 - 0.001

    /// Pins the time of day of the app to the morning (the date stays today's; see `UITestMode.now`). Tests that depend on the
    /// time (the hour grid scrolls to "now", a new time block starts at the next full hour) use it, so they give the same result
    /// at every hour of the day, also shortly before midnight, when the next full hour is already the next day.
    static let morningClockArguments = ["-TagwerkUITestNow", "09:30"]

    /// Switches the daily advice on and pins it to card 1, so its screens and accepted audit findings are the same on every day
    /// (the card follows the real date otherwise; the clock arguments pin only the time of day and the weekday).
    static let adviceArguments = ["-TagwerkUITestAdvice", "-TagwerkUITestAdviceCard", "1"]

    /// The demo data holds a running Bible reading plan: Romans, 3 of 16 sections read, one reading day behind, the next section 4,1–25.
    static let readingPlanArguments = ["-TagwerkUITestReadingPlan"]

    /// The morning clock with the weekday pinned to Sunday, the day on which the wrap-up offers "Wochenplanung starten": the accessibility
    /// audits use it, so their screens contain the same elements on every day of the run (the audit of "Tagesabschluss" used to find
    /// other texts on a Sunday than on the other days).
    static let morningSundayClockArguments = morningClockArguments + sundayArguments

    /// Pins the time of day to the evening, after the end of work (18:00): "heute ist vorbei", so "Planen" and "Tagesabschluss" show the
    /// leftover row ("Unerledigtes verschieben"). With `-TagwerkUITest` today is a working day on every weekday (see
    /// `DemoData.uiTestWorkdayOverrides`), so only the clock decides, not the weekday.
    /// The weekday is pinned to Sunday as in `morningSundayClockArguments`; only the accessibility audits use this clock.
    static let eveningClockArguments = ["-TagwerkUITestNow", "19:30"] + sundayArguments

    /// Pins the weekday of the app to Sunday (1): the day is the latest Sunday up to and including today (see `UITestMode.pinnedNow`).
    static let sundayArguments = ["-TagwerkUITestWeekday", "1"]

    /// Extra launch arguments of a test class (e.g. a large text size).
    var extraLaunchArguments: [String] { [] }

    /// Whether `setUp` starts the app. A test that starts the app itself with other arguments for every screen it visits (see
    /// `launchApp(extraArguments:)`) turns this off, so the launch of `setUp` is not wasted.
    var launchesInSetUp: Bool { true }

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        // Safety net for system dialogs; permissions are granted before the run, so none is expected.
        addUIInterruptionMonitor(withDescription: "System dialog") { alert in
            for title in ["Erlauben", "Allow", "Vollzugriff erlauben", "Allow Full Access", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        // Findings of a test that did not report them (a crashed earlier test) must not show up in this one.
        _ = AuditAllowlist.takeCollectedFindings()
        // A failed test prints what the app showed, so a failure in a CI log can be understood without a rerun.
        addTeardownBlock { [weak self] in
            guard let self, let run = self.testRun, !run.hasSucceeded, let app = self.app else { return }
            print("UI TEST FAILED, accessibility tree:\n\(app.debugDescription)")
        }
        // Teardown blocks run in reverse order, so this one runs first: the failures it records are already there when the block
        // above decides whether to print the tree. It runs when the test method ends, also after a failed step or a thrown error.
        addTeardownBlock { [weak self] in self?.reportCollectedAuditFindings() }
        if launchesInSetUp { launchApp() }
    }

    /// Starts a fresh app process and waits for the marker the demo data sets when it is done. `extraArguments` come after
    /// `extraLaunchArguments`, e.g. `-TagwerkUITestScreen settings.siri` to open a screen directly.
    func launchApp(extraArguments: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = ["-TagwerkUITest", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE"] + extraLaunchArguments + extraArguments
        self.app = app
        let ready = app.descendants(matching: .any)[AccessibilityID.App.demoReady]
        // A start that works shows the marker within seconds: the launch call returns when the app is idle, and the 53 launches of the
        // CI run 47694528010 (also the ones under a host load of 260) waited 3.3 s at most. A start that stalls (run 47694528010, retry
        // of the day list audit: the app stood on the setup page for 60 s and printed nothing) does not recover by waiting longer, so the
        // first attempt gives up early and the app is started once more, with a note in the log. The second attempt waits the full time.
        for attempt in 1...Self.launchAttempts {
            app.launch()
            let isLastAttempt = attempt == Self.launchAttempts
            if ready.fastWaitForExistence(timeout: isLastAttempt ? Self.demoDataTimeout : Self.demoDataStallTimeout) { return }
            if isLastAttempt { break }
            print("The demo data was not ready \(Int(Self.demoDataStallTimeout)) s after the launch (attempt \(attempt) of \(Self.launchAttempts), "
                + "\(Self.hostLoad()), setup page showing: \(Self.isShowingSetupPage(app))), starting the app again")
            app.terminate()
        }
        XCTFail("The demo data was not created (calendar/reminder access granted?). Setup page showing: \(Self.isShowingSetupPage(app))")
    }

    /// Whether the setup page ("Willkommen") is on screen, which is what an app shows whose start never reached the demo data. In German
    /// and in English: the failure of run 47694528010 showed the English page although the app was started in German.
    private static func isShowingSetupPage(_ app: XCUIApplication) -> Bool {
        app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["Willkommen", "Welcome"])).firstMatch.exists
    }

    /// How often `launchApp` starts the app before it gives up.
    private static let launchAttempts = 2
    /// How long the first attempt of `launchApp` waits for the demo data; see there.
    private static let demoDataStallTimeout: TimeInterval = 25
    /// How long the last attempt of `launchApp` waits for the demo data.
    private static let demoDataTimeout: TimeInterval = 60

    /// Reports the audit findings that `AuditAllowlist.audit` collected during the test, each as a failure of its own at the call site of
    /// the audit, followed by a compact summary. Without findings nothing happens.
    ///
    /// `continueAfterFailure` is switched on here only: with `false`, the first recorded issue ends the block, and the other findings
    /// would be lost. The test method has ended by now, so no step can run on after a failure.
    private func reportCollectedAuditFindings() {
        let collector = AuditAllowlist.takeCollectedFindings()
        guard !collector.isEmpty else { return }
        continueAfterFailure = true
        for finding in collector.findings {
            let location = XCTSourceCodeLocation(filePath: finding.file, lineNumber: finding.line)
            record(XCTIssue(type: .assertionFailure, compactDescription: finding.message,
                            sourceCodeContext: XCTSourceCodeContext(location: location)))
        }
        print(collector.summary)
    }

    // MARK: Helpers

    /// Taps a tab of the tab bar by its title.
    func tab(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.tabBars.buttons[title]
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "Tab \(title) missing", file: file, line: line)
        button.tap()
    }

    /// Polls until `condition` holds; fails with `message` after the timeout. Only used where an element query cannot express the wait.
    func eventually(timeout: TimeInterval = UITestCase.timeout, _ message: String, file: StaticString = #filePath, line: UInt = #line,
                    _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    /// The first element of this type with a label matching the predicate format that is on screen (waits for it).
    /// "Planen" and "Erfassen" keep the neighbouring days as page previews in the tree, and a sheet leaves the tab behind
    /// it in the tree, so a plain label query can find a copy that cannot be tapped.
    func onScreen(_ type: XCUIElement.ElementType = .button, label: String, matching: Bool = false,
                  timeout: TimeInterval = UITestCase.timeout, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let query = app.descendants(matching: type)
        let candidates = { query.matching(NSPredicate(format: matching ? "label MATCHES %@" : "label == %@", label)).allElementsBoundByIndex }
        var found: XCUIElement?
        eventually(timeout: timeout, "\(label) is not on screen", file: file, line: line) {
            found = candidates().first { $0.isHittable }
            return found != nil
        }
        return found ?? query.matching(identifier: label).firstMatch
    }

    var adaptiveListSearchField: XCUIElement {
        if app.launchArguments.contains(where: { $0.hasPrefix("accessibility") }) {
            return app.descendants(matching: .any)[AccessibilityID.Common.listSearch].firstMatch
        }
        return app.searchFields.firstMatch
    }

    /// The bottom menu row can be clipped by the preview even when UIKit reports it as hittable.
    /// Start inside the visible rows, away from the clipped edge and the due-date submenu.
    func dragTaskMenuUp(containing label: String) {
        let menu = app.collectionViews.containing(NSPredicate(format: "label == %@", label)).firstMatch
        guard menu.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("The task menu containing \(label) is missing")
            return
        }
        let visible = menu.frame.intersection(app.frame)
        let rows = menu.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            .map { $0.frame.intersection(visible) }.filter { !$0.isEmpty }
        guard let bottom = rows.map(\.maxY).max(), bottom - visible.minY > 80 else {
            XCTFail("The task menu has no usable scrolling area")
            return
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let height = bottom - visible.minY
        let start = origin.withOffset(CGVector(dx: visible.minX + visible.width * 0.3,
                                               dy: visible.minY + height * 0.70))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(250, height * 0.52))))
    }

    /// Scrolls a list or form up until the element exists and is hittable.
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8, file: StaticString = #filePath, line: UInt = #line) {
        var swipes = 0
        var reachable = element.exists && element.isHittable
        // A drag of a fixed length: a swipe keeps scrolling by inertia while the next query or tap already runs.
        while !reachable, swipes < maxSwipes {
            dragPage(towardsTop: false)
            swipes += 1
            reachable = element.exists && element.isHittable
        }
        XCTAssertTrue(reachable, "\(element) is not reachable by scrolling", file: file, line: line)
    }

    /// The day switch belongs to the pinned controls. It must work at the
    /// opening offset without scrolling past every earlier hour of the day.
    func showDayListFromControls(file: StaticString = #filePath, line: UInt = #line) {
        let list = app.buttons["Als Liste zeigen"].firstMatch
        let grid = app.buttons["Als Stundenraster zeigen"].firstMatch
        let next = app.buttons["Nächster Tag"].firstMatch
        // At AX5 a scrolled row behind the pinned controls can win the accessibility
        // hit test. Check the visible button's position and the result of a real tap.
        func isPinned(_ button: XCUIElement) -> Bool {
            guard button.exists, next.exists else { return false }
            let frame = button.frame
            return !frame.isEmpty && app.frame.contains(frame) && abs(frame.midY - next.frame.midY) < 2
        }
        if !grid.exists {
            eventually("The day list switch is not next to the day arrows", file: file, line: line) {
                isPinned(list)
            }
            list.tap()
        }
        let panel = app.buttons["planning.day.untimed"].firstMatch
        eventually("The day did not switch to the list", file: file, line: line) {
            isPinned(grid) && !list.exists && !panel.exists
        }
    }

    /// EventKit can present an empty sheet before its editor has finished launching. Wait for the
    /// native controls before checking the date pickers, independently of the app's animation state.
    func waitForSystemEventEditor(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let cancel = app.buttons["cancel-button"].firstMatch
        XCTAssertTrue(cancel.fastWaitForExistence(timeout: 30), "The system calendar editor did not load", file: file, line: line)
        return cancel
    }

    /// Waits until the caption of the shown day ("Heute", "Morgen") can be hit; the captions of the neighbouring days are not hittable.
    func waitForDayCaption(_ caption: String, file: StaticString = #filePath, line: UInt = #line) {
        let captions = app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH[c] %@", caption))
        eventually("The caption \(caption) of the day is not on screen", file: file, line: line) {
            captions.allElementsBoundByIndex.contains { $0.exists && $0.isHittable }
        }
    }

    /// Scrolls a list row until it lies completely above the floating tab bar, then returns its centre as a coordinate. An element
    /// that is only `isHittable` can still sit half behind the tab bar; XCUITest then picks a hit point in the visible part, which for a
    /// task row is the completion circle at its leading edge, so a tap meant to open the row completed the task (nightly of 30.11.).
    /// With a persistent footer, leave room above its first label for the top padding.
    func scrollClearOfTabBar(_ row: XCUIElement, above footer: XCUIElement? = nil, maxSwipes: Int = 8,
                             file: StaticString = #filePath, line: UInt = #line) -> XCUICoordinate {
        let bottom: CGFloat
        if let footer {
            XCTAssertTrue(footer.fastWaitForExistence(timeout: Self.timeout), "Missing list footer", file: file, line: line)
            bottom = footer.frame.minY - 16
        } else {
            bottom = app.tabBars.firstMatch.frame.minY
        }
        func isClear() -> Bool {
            row.exists && row.isHittable && row.frame.maxY < bottom
        }
        var swipes = 0
        var reached = isClear()
        while !reached, swipes < maxSwipes {
            dragPage(towardsTop: false, inUpperHalf: footer != nil)
            swipes += 1
            reached = isClear()
        }
        XCTAssertTrue(reached,
                      "\(row) is not reachable above the bottom controls by scrolling", file: file, line: line)
        return row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    func enableSwitchByDragging(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        setSwitchByDragging(row, to: true, file: file, line: line)
    }

    /// A tap can leave the switch unchanged. Verify both ends of a single thumb drag.
    func setSwitchByDragging(_ row: XCUIElement, to isOn: Bool, file: StaticString = #filePath, line: UInt = #line) {
        waitUntilScreenIsStable(file: file, line: line)
        let control = row.descendants(matching: .switch).firstMatch
        guard control.fastWaitForExistence(timeout: Self.timeout), control.isHittable else {
            XCTFail("The switch thumb is not reachable", file: file, line: line)
            return
        }
        XCTAssertEqual(row.value as? String, isOn ? "0" : "1", file: file, line: line)
        let start = control.coordinate(withNormalizedOffset: CGVector(dx: isOn ? 0.22 : 0.78, dy: 0.5))
        let end = control.coordinate(withNormalizedOffset: CGVector(dx: isOn ? 0.78 : 0.22, dy: 0.5))
        start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        eventually(isOn ? "The switch did not turn on" : "The switch did not turn off", file: file, line: line) {
            row.exists && row.value as? String == (isOn ? "1" : "0")
        }
    }

    /// SwiftUI exposes both the settings row and its smaller switch. Target the thumb after navigation settles.
    func tapSettingsSwitch(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard row.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("The settings switch is missing", file: file, line: line)
            return
        }
        waitUntilScreenIsStable(file: file, line: line)
        let control = row.descendants(matching: .switch).firstMatch
        let hasControl = control.exists
        let target = hasControl ? control : row
        guard target.isHittable else {
            XCTFail("The settings switch is not hittable", file: file, line: line)
            return
        }
        let isOn = (row.value as? String) == "1"
        let thumb: CGFloat = isOn ? 0.75 : 0.25
        let offset = hasControl || row.frame.width < 100 ? thumb : 0.86
        target.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
    }

    /// Taps the button with this title or identifier.
    @discardableResult
    func tapButton(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.fastWaitForExistence(timeout: Self.timeout), "Button \(title) missing", file: file, line: line)
        button.tap()
        return button
    }

    /// Selects a segment of a segmented control; one tap has to do it, also while the keyboard is open (the meal sheet focuses its
    /// text field on its own). `KeyboardDismissalUITests` covers the keyboard case.
    func selectSegment(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let segment = app.buttons[title].firstMatch
        XCTAssertTrue(segment.fastWaitForExistence(timeout: Self.timeout), "Segment \(title) missing", file: file, line: line)
        segment.tap()
        eventually("Segment \(title) did not get selected", file: file, line: line) { segment.isSelected }
    }

    /// Types into the text field or text view with this label, placeholder or identifier.
    func typeIn(_ identifier: String, text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields[identifier].firstMatch.exists ? app.textFields[identifier].firstMatch
            : app.textViews[identifier].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "Field \(identifier) missing", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    /// Replaces the text of a field. A field with a clear button (search fields) is cleared with it. Any other field gets the cursor behind
    /// the text by a tap at its right end, then the old text is deleted. The first tap goes to the middle of the field, which gives it the
    /// focus without touching the clear button at the right end; only then the right end is tapped.
    func replaceText(of field: XCUIElement, with text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "Field missing", file: file, line: line)
        let current = (field.value as? String) ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let clearButton = field.buttons.matching(NSPredicate(format: "label IN %@", ["Text löschen", "Clear text"])).firstMatch
        if clearButton.exists, clearButton.isHittable {
            clearButton.tap()
            field.typeText(text)
            return
        }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }

    /// Waits until the screen does not change any more: two snapshots of the accessibility tree in a row, 0.3 s apart, give the same
    /// signature (type, label, value and rounded frame of every element; activity indicators and scroll bars are left out). An element
    /// that exists is not an element that has finished loading, so a screen is only audited after this. It is a wait for a condition,
    /// not a `sleep`: a screen that never settles fails with the elements that kept changing, instead of an accidental audit finding.
    func waitUntilScreenIsStable(timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        do {
            if let changing = try Self.unstableElements(of: app, timeout: timeout) {
                XCTFail("The screen did not settle within \(Int(timeout)) s; elements that changed last: \(changing)", file: file, line: line)
            }
        } catch {
            XCTFail("Could not take a snapshot of the screen: \(error)", file: file, line: line)
        }
    }

    /// `nil` when the screen is stable; otherwise the description of the elements that differed between the last two snapshots.
    static func unstableElements(of app: XCUIApplication, timeout: TimeInterval = 8, interval: TimeInterval = 0.3) throws -> String? {
        var previous = try screenSignature(of: app)
        var lastDifference = ""
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(interval))
            let current = try screenSignature(of: app)
            if current == previous { return nil }
            let before = Set(previous), after = Set(current)
            lastDifference = (after.subtracting(before).sorted().prefix(4) + before.subtracting(after).sorted().prefix(4).map { "was: " + $0 })
                .joined(separator: " | ")
            previous = current
        }
        return lastDifference
    }

    /// One line per element of the tree of the app; see `waitUntilScreenIsStable`.
    private static func screenSignature(of app: XCUIApplication) throws -> [String] {
        var lines: [String] = []
        func walk(_ node: any XCUIElementSnapshot, depth: Int) {
            if node.elementType != .activityIndicator && node.elementType != .scrollBar {
                let frame = node.frame
                lines.append("\(depth) \(node.elementType.rawValue) \(node.label) = \(node.value.map { String(describing: $0) } ?? "") "
                    + "@\(Int(frame.minX.rounded())),\(Int(frame.minY.rounded())),\(Int(frame.width.rounded())),\(Int(frame.height.rounded()))")
            }
            for child in node.children { walk(child, depth: depth + 1) }
        }
        walk(try app.snapshot(), depth: 0)
        return lines
    }

    /// The load average of the machine, for log lines that explain a slow step.
    static func hostLoad() -> String {
        var loads = [Double](repeating: 0, count: 3)
        guard getloadavg(&loads, 3) == 3 else { return "load unknown" }
        return "host load " + loads.map { String(format: "%.1f", $0) }.joined(separator: " ")
    }

    /// Waits until the app hands out a snapshot of its accessibility tree quickly (under `threshold` seconds, twice in a row), at most
    /// `timeout` seconds. A snapshot needs the main thread of the app, so a slow one means that the app is still busy (an accessibility
    /// audit that ran out of time keeps working in it) or that the machine is starved. It is a wait for a condition, not a `sleep`;
    /// when the condition does not come, the test goes on and says so in the log (the next step then fails with its own message).
    static func waitUntilAppAnswersQuickly(_ app: XCUIApplication, threshold: TimeInterval = 1.5, timeout: TimeInterval = 90) {
        let deadline = Date().addingTimeInterval(timeout)
        var quickInARow = 0
        var slowest: TimeInterval = 0
        let started = Date()
        while Date() < deadline {
            let snapshotStarted = Date()
            let took: TimeInterval
            if (try? app.snapshot()) != nil {
                took = Date().timeIntervalSince(snapshotStarted)
            } else {
                took = threshold
            }
            slowest = max(slowest, took)
            quickInARow = took < threshold ? quickInARow + 1 : 0
            if quickInARow >= 2 { break }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        let waited = Date().timeIntervalSince(started)
        if quickInARow < 2 {
            print("The app did not answer quickly within \(Int(timeout)) s (slowest snapshot \(String(format: "%.1f", slowest)) s, \(hostLoad()))")
        } else if slowest >= threshold {
            print("Waited \(String(format: "%.1f", waited)) s until the app answered quickly (slowest snapshot \(String(format: "%.1f", slowest)) s, \(hostLoad()))")
        }
    }

    /// Waits until the element is gone.
    func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = UITestCase.timeout,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.fastWaitForNonExistence(timeout: timeout), "\(element) did not disappear", file: file, line: line)
    }

    /// Waits until the element is gone and stays gone for `seconds`. A notice that is replaced by the next one (the shopping list
    /// counts "1 hinzugefügt", "2 hinzugefügt") can be missing for a moment before the new one shows; a plain wait for
    /// non-existence ends in that gap, and the audit then runs while the notice is on screen.
    func waitUntilStaysGone(_ element: XCUIElement, for seconds: TimeInterval = 1.5, timeout: TimeInterval = UITestCase.timeout + 5,
                            file: StaticString = #filePath, line: UInt = #line) {
        var goneSince: Date?
        eventually(timeout: timeout, "\(element) did not stay gone", file: file, line: line) {
            if element.exists {
                goneSince = nil
                return false
            }
            let since = goneSince ?? Date()
            goneSince = since
            return Date().timeIntervalSince(since) >= seconds
        }
    }

    /// Waits for an element of any type with this label or identifier.
    @discardableResult
    func waitFor(_ text: String, timeout: TimeInterval = UITestCase.timeout,
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any)[text].firstMatch
        XCTAssertTrue(element.fastWaitForExistence(timeout: timeout), "\(text) did not appear", file: file, line: line)
        return element
    }
}

// MARK: Screens shared by several tests

extension UITestCase {
    /// EventKit can present an empty sheet before its date and time controls load.
    /// The controls took over 13 seconds on CI. Wait for the actual time button.
    @discardableResult
    func systemEventTimeButton(in row: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let controls = app.buttons.matching(identifier: row)
        let time = controls.element(boundBy: 1)
        XCTAssertTrue(time.fastWaitForExistence(timeout: 30), "EventKit did not load \(row)", file: file, line: line)
        XCTAssertTrue(controls.element(boundBy: 0).isHittable, file: file, line: line)
        XCTAssertTrue(time.isHittable, file: file, line: line)
        return time
    }

    /// The button with a label that starts with `prefix` and can be hit now; the page of "Erfassen" scrolls until it is there:
    /// up while the row is below the screen, then down when a drag moved it past the top (a row above the screen may not be in the
    /// tree any more, so scrolling in one direction only would never find the row again). The drags have a fixed length and no
    /// inertia (`dragPage`), so the page stands still when the next query runs.
    /// Only a hittable match counts: a row scrolled out of view can stay in the tree.
    func captureButton(_ prefix: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let query = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
        let maxSwipesUp = 12
        let maxSwipesDown = 12
        var swipesUp = 0
        var swipesDown = 0
        var isScrollingUp = true
        let window = app.windows.firstMatch.frame
        while swipesUp < maxSwipesUp || swipesDown < maxSwipesDown {
            let matches = query.allElementsBoundByIndex.filter { $0.exists }
            if let found = matches.first(where: { $0.isHittable }) { return found }
            // A match above the top edge of the window: scroll back.
            if matches.contains(where: { $0.frame.maxY <= window.minY && window.minX <= $0.frame.midX && $0.frame.midX <= window.maxX }) {
                isScrollingUp = false
            }
            if isScrollingUp && swipesUp < maxSwipesUp {
                dragPage(towardsTop: false)
                swipesUp += 1
            } else if swipesDown < maxSwipesDown {
                isScrollingUp = false
                dragPage(towardsTop: true)
                swipesDown += 1
            } else {
                break
            }
        }
        XCTFail("\(prefix) is not reachable by scrolling", file: file, line: line)
        return query.firstMatch
    }

    func verifyShoppingPreview(count: Int, containing items: [String]) {
        tapButton("Mehr")
        let share = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Offene Artikel teilen")).firstMatch
        XCTAssertTrue(share.fastWaitForExistence(timeout: Self.timeout))
        share.tap()
        let preview = app.staticTexts["shopping.sharePreview"].firstMatch
        XCTAssertTrue(preview.fastWaitForExistence(timeout: Self.timeout))
        let rows = preview.label.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("• ") }
        XCTAssertEqual(rows.count, count)
        for item in items { XCTAssertTrue(rows.contains { $0 == "• " + item }, item) }
    }

    /// Plugins › Einkaufsliste.
    func openShoppingList(file: StaticString = #filePath, line: UInt = #line) {
        tab("Plugins", file: file, line: line)
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Einkaufsliste")).firstMatch
        scrollClearOfNotice(entry, file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.textFields["Artikel hinzufügen"].fastWaitForExistence(timeout: Self.timeout),
                      "Shopping list did not open", file: file, line: line)
    }

    /// Opens the search sheet with the magnifier of the current tab and types the text.
    func openSearch(typing text: String, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["Suchen"].firstMatch.tap()
        let field = app.textFields["Suchen"]
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout), "Search field missing", file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    /// Scrolls the settings list in small steps (a lazy list only creates the rows near the screen, and a full-page swipe can jump
    /// over a row) to the row that starts with this title and opens it. The scroll position stays when a page is left, so
    /// the search goes to the top first; a fresh launch starts at the top already (`fromTop: false`).
    func openSettingsRow(_ title: String, fromTop: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        // Only rows of the list: the tab bar has a button "Erfassen" as well.
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", title, "Routinen und Module")).firstMatch
        if fromTop {
            let topAnchor = app.buttons["Planung und Zeiten"].firstMatch
            for _ in 0..<4 {
                if topAnchor.exists && topAnchor.isHittable { break }
                app.swipeDown()
            }
        }
        let groups = ["KI": "Routinen und Module", "Tagesplaner": "Planung und Zeiten", "Einkaufsliste": "Quellen und Zugriff",
                      "Erfassen": "Routinen und Module", "Notizen": "Routinen und Module", "Routinen": "Routinen und Module",
                      "Freunde": "Routinen und Module", "Finanzen": "Routinen und Module"]
        if let group = groups[title] {
            let disclosure = app.buttons[group].firstMatch
            // At larger text sizes the form loads the module group only after scrolling to it.
            if !(row.exists && row.isHittable) && !(disclosure.exists && disclosure.value as? String == "Aufgeklappt") {
                scrollClearOfNotice(disclosure, file: file, line: line)
                disclosure.tap()
                waitUntilScreenIsStable()
            }
        }
        scrollClearOfNotice(row, file: file, line: line)
        row.tap()
    }

    /// Fixed day controls and the floating task panel can intercept taps even when the target is hittable.
    func revealInDayView(_ target: XCUIElement, english: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let nextDay = app.buttons[english ? "Next day" : "Nächster Tag"].firstMatch
        let scopes = app.buttons[english ? "Day" : "Tag"].firstMatch
        let panel = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", english ? "No time set" : "Ohne Uhrzeit")).firstMatch
        let tabBar = app.tabBars.firstMatch
        return reveal(target, file: file, line: line) {
            let top = max(nextDay.frame.maxY, scopes.frame.maxY)
            let bottom = min(tabBar.frame.minY, panel.exists ? panel.frame.minY : tabBar.frame.minY)
            return (top, bottom)
        }
    }

    /// The floating notice can survive navigation. Make the whole row visible before tapping when it is present.
    func scrollClearOfNotice(_ row: XCUIElement, inHalfSheet: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) {
        let undo = app.buttons["Rückgängig"].firstMatch
        func reachable() -> Bool {
            guard row.exists && row.isHittable else { return false }
            // A notice from the previous tab can cover the centre even if a sliver of the row is hittable.
            return !undo.exists || row.frame.maxY <= undo.frame.minY - 8
        }
        var didScroll = false
        var isReachable = reachable()
        for _ in 0..<20 {
            if isReachable { break }
            // In a medium-height sheet the upper drag starts on the navigation bar instead of the form.
            // dragPage has no inertia, so settle once after the row becomes reachable instead of snapshotting every step.
            dragPage(towardsTop: false, inUpperHalf: !inHalfSheet)
            didScroll = true
            isReachable = reachable()
        }
        if didScroll && isReachable {
            waitUntilScreenIsStable(file: file, line: line)
            isReachable = reachable()
        }
        guard isReachable else {
            return XCTFail("Row \(row) is not reachable above the undo notice", file: file, line: line)
        }
    }

    /// The accessibility frame may include text behind a fixed bar. Audit the entire control after scrolling it into view.
    func reveal(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line,
                bounds: () -> (CGFloat, CGFloat)) -> Bool {
        guard target.fastWaitForExistence(timeout: Self.timeout) else {
            XCTFail("Missing control: \(target)", file: file, line: line)
            return false
        }
        for step in 0...16 {
            let (upperEdge, lowerEdge) = bounds()
            let top = upperEdge + 8
            let bottom = lowerEdge - 8
            let frame = target.frame
            if frame.minY >= top, frame.maxY <= bottom, target.isHittable { return true }
            guard step < 16 else {
                XCTFail("Control \(frame) not reachable between \(top) and \(bottom)", file: file, line: line)
                return false
            }
            dragPageSlowly(by: (top + bottom) / 2 - frame.midY)
            waitUntilScreenIsStable()
        }
        return false
    }

    /// Plugins › Notizen.
    func openNotes(file: StaticString = #filePath, line: UInt = #line) {
        tab("Plugins", file: file, line: line)
        let entry = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notizen")).firstMatch
        scrollClearOfNotice(entry, file: file, line: line)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Notizen"].fastWaitForExistence(timeout: Self.timeout), "Notes did not open", file: file, line: line)
    }
}

extension UITestCase {
    /// Tap inside the value, accounting for the form inset and both trailing step buttons.
    func replaceStepperValue(_ row: XCUIElement, text: String, file: StaticString = #filePath, line: UInt = #line) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -137, dy: 0)).tap()
        let field = app.textFields.matching(NSPredicate(format: "value MATCHES %@", "[0-9]+")).firstMatch
        guard field.fastWaitForExistence(timeout: Self.timeout) else {
            return XCTFail("The numeric field did not open", file: file, line: line)
        }
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text)
        app.buttons[AccessibilityID.Common.hideKeyboard].firstMatch.tap()
    }
}

extension UITestCase {
    func fullSwipeLeft(_ row: XCUIElement) {
        waitUntilScreenIsStable()
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5))
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }
}
