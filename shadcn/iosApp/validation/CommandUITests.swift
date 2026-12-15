import UIKit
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
        XCTAssertTrue(search.waitForExistence(timeout: 5))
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
        let before = captureMotionFrame("Command Dialog before opening")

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
        XCTAssertEqual(counters.count, 4)
        let delay = try XCTUnwrap(counters.last)
        XCTAssertEqual(Array(counters.prefix(3)), [1, 0, 1],
                       "Reopening after \(delay) ms must interrupt the old callback, and the final close must deliver one")
        let after = captureMotionFrame("Command Dialog after final close")
        let baseline = try XCTUnwrap(dialogViewportPixels(before))
        let closed = try XCTUnwrap(dialogViewportPixels(after))
        XCTAssertTrue(closed == baseline, "The closed panel and scrim must leave the viewport unchanged")
    }

    @MainActor
    func testDialogWithSearchAutofocusDisabledKeepsKeyboardHidden() {
        let app = launchFixture("--command-dialog-interaction", options: ["--command-dialog-focus-close"])
        app.buttons["Open command palette"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        let search = app.textFields["Search commands"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let keyboard = app.keyboards.firstMatch
        XCTAssertFalse(keyboard.waitForExistence(timeout: 1),
                       "Search must stay unfocused while initial dialog focus settles")
        search.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5),
                      "The keyboard should appear when the user explicitly focuses Search")
    }

    @MainActor
    func testCommandDialogFooterStaysVisibleWhileResultsScrollWithKeyboardOpen() {
        let app = launchFixture("--command-dialog-footer-interaction")
        app.buttons["Open command palette"].tap()
        let field = app.textFields["Search commands"]
        let footer = app.buttons["Command Dialog help"]
        let scroll = app.scrollViews.firstMatch

        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        XCTAssertTrue(footer.waitForExistence(timeout: 5))
        XCTAssertTrue(footer.isHittable)
        let firstRow = app.buttons["Command 1"]
        XCTAssertTrue(firstRow.isHittable)
        let rowPosition = firstRow.frame.midY
        let fixedPosition = footer.frame.midY
        scroll.swipeUp()
        XCTAssertTrue(!firstRow.isHittable || firstRow.frame.midY < rowPosition - 5)
        XCTAssertTrue(footer.isHittable)
        XCTAssertEqual(footer.frame.midY, fixedPosition, accuracy: 2)
        footer.tap()
        XCTAssertTrue(app.buttons["Help selected"].waitForExistence(timeout: 5))
        XCTAssertTrue(field.exists)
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
    private func captureMotionFrame(_ name: String) -> XCUIScreenshot {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        return screenshot
    }

    @MainActor
    private func dialogViewportPixels(_ screenshot: XCUIScreenshot) -> Data? {
        guard let image = screenshot.image.cgImage else { return nil }
        // Compare the middle of the app viewport, excluding the status bar and home indicator.
        let height = image.height / 2
        let rect = CGRect(x: 0, y: image.height / 4, width: image.width, height: height)
        guard let crop = image.cropping(to: rect),
              let context = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                      bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return Data(bytes: bytes, count: context.bytesPerRow * context.height)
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
