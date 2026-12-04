import XCTest

@MainActor
private func expectActionCount(
    _ expected: Int, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
) {
    let witness = app.staticTexts["menu-audit-actions"]
    XCTAssertTrue(witness.waitForExistence(timeout: 5), file: file, line: line)
    XCTAssertEqual(witness.label, "Actions: \(expected)", file: file, line: line)
}

final class ContextMenuUITests: XCTestCase {
    @MainActor
    func testLongPressOnBlankOutlineAndDisabledItem() {
        let app = launchFixture()
        let trigger = app.descendants(matching: .any)["context-menu-trigger"].firstMatch
        let blank = trigger.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -100, dy: 30))
        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
        let disabled = menuElement("Forward", in: app)
        let reload = menuElement("Reload", in: app)
        let result = app.staticTexts["context-menu-result"]

        blank.tap()
        XCTAssertFalse(reload.exists)
        blank.press(forDuration: 1)
        XCTAssertTrue(reload.waitForExistence(timeout: 5))
        XCTAssertTrue(disabled.exists)
        XCTAssertFalse(disabled.isEnabled)
        attachMenu(named: "Context Menu open")

        disabled.tap()
        XCTAssertTrue(reload.exists)
        XCTAssertEqual(result.label, "No action")
        expectActionCount(0, in: app)
        reload.tap()
        XCTAssertTrue(reload.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Reload selected")
        expectActionCount(1, in: app)
    }

    @MainActor
    func testSubmenuSelectionAndOutsideDismissal() {
        verifySubmenuSelectionAndOutsideDismissal(stock: false)
    }

    @MainActor
    func testStockContextMenuSubmenuSelectionAndOutsideDismissal() {
        verifySubmenuSelectionAndOutsideDismissal(stock: true)
    }

    @MainActor
    private func verifySubmenuSelectionAndOutsideDismissal(stock: Bool) {
        let app = launchFixture(stock: stock)
        let trigger = app.descendants(matching: .any)["context-menu-trigger"].firstMatch
        let submenu = menuElement("More Tools", in: app)
        let save = menuElement("Save Page", in: app)
        let result = app.staticTexts["context-menu-result"]

        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
        trigger.press(forDuration: 1)
        XCTAssertTrue(submenu.waitForExistence(timeout: 5))
        submenu.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        attachMenu(named: stock ? "Stock SwiftUI context menu submenu" : "Context Menu submenu")
        save.tap()
        XCTAssertTrue(submenu.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Save Page selected")
        expectActionCount(1, in: app)

        trigger.press(forDuration: 1)
        XCTAssertTrue(submenu.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.92)).tap()
        XCTAssertTrue(submenu.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Save Page selected")
        expectActionCount(1, in: app)
    }

    @MainActor
    private func menuElement(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func launchFixture(stock: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--context-menu-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if stock { app.launchArguments.append("--stock-menu-control") }
        app.launch()
        return app
    }

    @MainActor
    private func attachMenu(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class DropdownMenuUITests: XCTestCase {
    @MainActor
    func testTouchSelectionSkipsDisabledAction() {
        let app = launchFixture()
        let trigger = app.buttons["Open actions"]
        let row = menuElement("Profile", in: app)
        let disabled = menuElement("API", in: app)
        let result = app.staticTexts["dropdown-result"]

        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
        trigger.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(menuElement("My Account", in: app).exists)
        XCTAssertTrue(disabled.exists)
        XCTAssertFalse(disabled.isEnabled)
        attachOpenMenu(named: "Dropdown Menu open")

        disabled.tap()
        XCTAssertTrue(row.exists)
        XCTAssertEqual(result.label, "No action")
        expectActionCount(0, in: app)
        row.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Profile selected")
        expectActionCount(1, in: app)
    }

    @MainActor
    func testSubmenuSelectionAndOutsideDismissal() {
        verifySubmenuSelectionAndOutsideDismissal(stock: false)
    }

    @MainActor
    func testStockSwiftUIMenuSubmenuSelectionAndOutsideDismissal() {
        verifySubmenuSelectionAndOutsideDismissal(stock: true)
    }

    @MainActor
    private func verifySubmenuSelectionAndOutsideDismissal(stock: Bool) {
        let app = launchFixture(stock: stock)
        let trigger = app.buttons["Open actions"]
        let submenu = menuElement("Invite users", in: app)
        let action = menuElement("Email", in: app)
        let result = app.staticTexts["dropdown-result"]

        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
        trigger.tap()
        XCTAssertTrue(submenu.waitForExistence(timeout: 5))
        submenu.tap()
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        attachOpenMenu(named: stock ? "Stock SwiftUI Menu submenu" : "Dropdown Menu submenu")
        action.tap()
        XCTAssertTrue(submenu.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Email selected")
        expectActionCount(1, in: app)

        trigger.tap()
        XCTAssertTrue(submenu.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.8)).tap()
        XCTAssertTrue(submenu.waitForNonExistence(timeout: 5))
        XCTAssertEqual(result.label, "Email selected")
        expectActionCount(1, in: app)
    }

    @MainActor
    private func menuElement(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func launchFixture(stock: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--dropdown-menu-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if stock { app.launchArguments.append("--stock-menu-control") }
        app.launch()
        return app
    }

    @MainActor
    private func attachOpenMenu(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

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
        expectActionCount(0, in: app)

        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "bi")
        XCTAssertTrue(billing.waitForExistence(timeout: 5))
        XCTAssertFalse(calculator.exists)
        billing.tap()
        XCTAssertEqual(result.label, "Billing")
        expectActionCount(1, in: app)
    }

    @MainActor
    func testKeyboardSkipsDisabledAndCrossesGroup() {
        let app = launchFixture()
        let field = app.textFields["Search commands"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        let submit = app.keyboards.buttons.matching(NSPredicate(format: "label =[c] %@", "Search")).firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        field.typeKey(.downArrow, modifierFlags: [])
        field.typeKey(.downArrow, modifierFlags: [])
        submit.tap()
        XCTAssertEqual(app.staticTexts["command-result"].label, "Profile")
        expectActionCount(1, in: app)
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
        let match = app.buttons["Profile"]
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        match.tap()
        XCTAssertEqual(state.label, "Profile")
        expectActionCount(1, in: app)
        help.tap()
        XCTAssertEqual(state.label, "Help selected")
        expectActionCount(2, in: app)

        app.buttons["Finish loading"].tap()
        XCTAssertTrue(loading.waitForNonExistence(timeout: 5))
        field.tap()
        field.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No matching commands"].waitForExistence(timeout: 5))
        XCTAssertTrue(help.isHittable)
        expectActionCount(2, in: app)
    }

    @MainActor
    func testActionShortcutWhileSearchIsFocused() {
        let app = launchFixture("--command-states-interaction")
        app.buttons["Finish loading"].tap()
        let field = app.textFields["Search commands"]
        field.tap()
        field.typeKey("p", modifierFlags: .command)
        XCTAssertEqual(app.staticTexts["command-state-result"].label, "Profile")
        expectActionCount(1, in: app)
    }

    @MainActor
    private func launchFixture(_ mode: String = "--command-interaction") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [mode, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }
}
