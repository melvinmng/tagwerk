import XCTest

@MainActor
final class ChatSharingUITests: AssistantCardUITestCase {
    // The sample breakfast supplies the protein total only from 07:40 onwards.
    override var extraLaunchArguments: [String] {
        super.extraLaunchArguments + Self.morningClockArguments + ["-TagwerkUITestNutrition"]
    }

    func testLogDenies() { exercise(tabName: "Erfassen", choice: "Ablehnen", answer: "Ohne Daten.") }
    func testPlanAllowsOnce() { exercise(tabName: "Planen", choice: "Einmal erlauben", answer: "Tageswerte erhalten.") }

    func testWeeklyProteinGoalDisclosesLimits() {
        exercise(tabName: "Aufgaben", choice: "Einmal erlauben", answer: "Bilanz erhalten.",
                 question: "Wie oft habe ich letzte Woche mein Proteinziel erreicht?", weekly: true)
    }

    private func exercise(tabName: String, choice: String, answer: String,
                          question: String = "Vergleiche meine Nährwerte mit meinen Zielen.", weekly: Bool = false) {
        tab(tabName)
        onScreen(label: "Assistent").tap()
        let field = app.textFields["Nachricht …"].firstMatch
        XCTAssertTrue(field.fastWaitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText(question)
        tapButton("Senden")
        for label in ["Ablehnen", "Einmal erlauben", "Immer erlauben"] {
            guard app.buttons[label].firstMatch.fastWaitForExistence(timeout: 5) else {
                XCTFail("Missing data sharing choice: \(label)")
                return
            }
        }
        if weekly {
            for phrase in ["Ernährungsbilanz", "laut gespeichertem Plan", "höchstens 31 Tage"] {
                let match = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch
                XCTAssertTrue(match.fastWaitForExistence(timeout: 5), "Missing disclosure: \(phrase)")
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
