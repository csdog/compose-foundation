import XCTest

final class CommandUITests: XCTestCase {
    @MainActor
    func testSearchAndTouchActivation() {
        let app = launchFixture()
        let field = app.textFields["Search commands"]
        let calculator = app.buttons["Calculator"]
        let billing = app.buttons["Billing"]
        let result = app.staticTexts["command-result"]

        XCTAssertTrue(calculator.waitForExistence(timeout: 5))
        XCTAssertFalse(calculator.isEnabled)
        field.tap()
        field.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No matching commands"].waitForExistence(timeout: 5))
        XCTAssertFalse(billing.exists)
        XCTAssertEqual(result.label, "No action")

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "bi")
        XCTAssertTrue(billing.waitForExistence(timeout: 5))
        XCTAssertFalse(calculator.exists)
        billing.tap()
        XCTAssertEqual(result.label, "Billing")
    }

    @MainActor
    func testKeyboardSkipsDisabledAndCrossesGroup() {
        let app = launchFixture()
        let field = app.textFields["Search commands"]
        field.tap()
        let submit = app.keyboards.buttons.matching(NSPredicate(format: "label =[c] %@", "Search")).firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        field.typeKey(.downArrow, modifierFlags: [])
        field.typeKey(.downArrow, modifierFlags: [])
        submit.tap()
        XCTAssertEqual(app.staticTexts["command-result"].label, "Profile")
    }

    @MainActor
    func testDialogFocusesSearchAndClearsItBetweenPresentations() {
        let app = launchFixture("--command-dialog-interaction")
        let trigger = app.buttons["Open command palette"]
        let field = app.textFields["Search commands"]
        let search = app.keyboards.buttons.matching(NSPredicate(format: "label =[c] %@", "Search")).firstMatch
        let result = app.staticTexts["command-dialog-result"]

        trigger.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let opened = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        opened.name = "Command Dialog with search focused"
        opened.lifetime = .keepAlways
        add(opened)
        field.typeText("bi")
        XCTAssertFalse(app.buttons["Calendar"].exists)
        app.buttons["Billing"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Billing")

        trigger.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Calendar"].exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Billing")
    }

    @MainActor
    func testReversedDialogRestoresSearchFocusAndDismissesOnce() throws {
        let app = launchFixture("--command-dialog-interaction", options: ["--command-dialog-reopen"])
        let trigger = app.buttons["Open command palette"]
        let field = app.textFields["Search commands"]
        captureMotionFrame("Command Dialog before opening")

        trigger.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("bi")
        app.buttons["Billing"].tap()

        let calendar = app.buttons["Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("cal")
        XCTAssertTrue(calendar.exists)
        XCTAssertFalse(app.buttons["Billing"].exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(trigger.isHittable)

        let result = try XCTUnwrap(trigger.value as? String)
        let counters = result.split(separator: ",").compactMap { Int($0) }
        XCTAssertEqual(counters.count, 3)
        XCTAssertEqual(Array(counters.prefix(2)), [1, 1])
        let delay = try XCTUnwrap(counters.last)
        XCTAssertTrue((55...90).contains(delay), "The dialog must reopen during its 100 ms exit, got \(delay) ms")
        captureMotionFrame("Command Dialog after final close")
    }

    @MainActor
    func testDialogWithSearchAutofocusDisabledKeepsKeyboardHidden() {
        let app = launchFixture("--command-dialog-interaction", options: ["--command-dialog-focus-close"])
        app.buttons["Open command palette"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Search commands"].exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    @MainActor
    func testFooterRemainsAvailableDuringLoadingAndWhenSearchIsEmpty() {
        let app = launchFixture("--command-states-interaction")
        let help = app.buttons["Command help"]
        let state = app.staticTexts["command-state-result"]
        let loading = app.staticTexts["Loading commands"]
        let field = app.textFields["Search commands"]

        XCTAssertTrue(loading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["No matching commands"].exists)
        help.tap()
        XCTAssertEqual(state.label, "Help selected")

        app.buttons["Finish loading"].tap()
        XCTAssertTrue(loading.waitForNonExistence(timeout: 5))
        field.tap()
        field.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No matching commands"].waitForExistence(timeout: 5))
        XCTAssertTrue(help.isHittable)
    }

    @MainActor
    func testActionShortcutWhileSearchIsFocused() {
        let app = launchFixture("--command-states-interaction")
        app.buttons["Finish loading"].tap()
        let field = app.textFields["Search commands"]
        field.tap()
        field.typeKey("p", modifierFlags: .command)
        XCTAssertEqual(app.staticTexts["command-state-result"].label, "Profile")
    }

    @MainActor
    private func captureMotionFrame(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchFixture(_ mode: String = "--command-interaction", options: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [mode, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + options
        app.launch()
        return app
    }
}
