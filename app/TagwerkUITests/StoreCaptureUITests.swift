import XCTest

@MainActor
final class StoreCaptureUITests: UITestCase {
    override var launchesInSetUp: Bool { false }

    func testStoreScreens() throws {
        for language in ["en", "de"] {
            launchApp(extraArguments: Self.morningClockArguments + (language == "en" ? ["-StoreEnglish"] : []), language: language)
            waitUntilScreenIsStable()
            try Self.exportLayout(app, screen: language + "-01-plan")
            for (name, title) in [("02-tasks", language == "de" ? "Aufgaben" : "Tasks"), ("03-plugins", "Plugins")] {
                let button = app.buttons[title].firstMatch
                guard button.waitForExistence(timeout: 4), button.isHittable else { continue }
                button.tap()
                waitUntilScreenIsStable()
                try Self.exportLayout(app, screen: language + "-" + name)
            }
            app.terminate()
        }
    }
}
