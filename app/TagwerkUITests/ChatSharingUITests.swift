import XCTest

@MainActor
final class ChatSharingUITests: AssistantCardUITestCase {
    override var extraLaunchArguments: [String] { super.extraLaunchArguments + ["-TagwerkUITestNutrition"] }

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
        XCTAssertTrue(field.waitForExistence(timeout: Self.timeout))
        field.tap()
        field.typeText(question)
        tapButton("Senden")
        for label in ["Ablehnen", "Einmal erlauben", "Immer erlauben"] {
            guard app.buttons[label].firstMatch.waitForExistence(timeout: 5) else {
                XCTFail("Missing data sharing choice: \(label)")
                return
            }
        }
        if weekly {
            for phrase in ["Ernährungsbilanz", "laut gespeichertem Plan", "höchstens 31 Tage"] {
                let match = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch
                XCTAssertTrue(match.waitForExistence(timeout: 5), "Missing disclosure: \(phrase)")
            }
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Chat-\(tabName)"
        attachment.lifetime = .keepAlways
        add(attachment)
        let startMeasure = ProcessInfo.processInfo.systemUptime
        tapButton(choice)
        waitFor(answer)
        print("TWPERF UI syntheticChatAnswer=\(Int((ProcessInfo.processInfo.systemUptime - startMeasure) * 1000))ms")
    }
}
