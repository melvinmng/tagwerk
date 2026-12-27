import XCTest

@MainActor
final class ChatSharingUITests: AssistantCardUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestNutrition"] }

    func testLogDenies() { exercise(tabName: "Erfassen", choice: "Ablehnen", answer: "Ohne Daten.") }
    func testPlanAllowsOnce() { exercise(tabName: "Planen", choice: "Einmal erlauben", answer: "Tageswerte erhalten.") }

    private func exercise(tabName: String, choice: String, answer: String) {
        tab(tabName)
        onScreen(label: "Assistent").tap()
        let field = app.textFields["Nachricht …"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText("Vergleiche meine Nährwerte mit meinen Zielen.")
        tapButton("Senden")
        for label in ["Ablehnen", "Einmal erlauben", "Immer erlauben"] {
            guard app.buttons[label].firstMatch.waitForExistence(timeout: 5) else {
                XCTFail("Missing data sharing choice: \(label)")
                return
            }
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Chat-\(tabName)"
        attachment.lifetime = .keepAlways
        add(attachment)
        tapButton(choice)
        waitFor(answer)
    }
}
