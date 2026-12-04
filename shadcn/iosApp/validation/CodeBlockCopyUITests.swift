import XCTest

final class CodeBlockCopyUITests: XCTestCase {
    @MainActor
    func testCopyPreservesTextAndShowsTemporaryFeedback() {
        let app = launchFixture()
        let copy = app.buttons["code-block-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertEqual(copy.label, "Copy code")
        app.buttons["Seed clipboard"].tap()

        copy.tap()
        XCTAssertEqual(copy.label, "Code copied")
        app.buttons["Inspect clipboard"].tap()
        XCTAssertTrue(app.staticTexts["Exact code on clipboard"].exists)

        let feedbackReset = NSPredicate(format: "label == %@", "Copy code")
        expectation(for: feedbackReset, evaluatedWith: copy)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testDisabledButtonLeavesClipboardUnchanged() {
        let app = launchFixture()
        let copy = app.buttons["code-block-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        app.buttons["Seed clipboard"].tap()
        app.switches["Disable copying"].tap()
        XCTAssertFalse(copy.isEnabled)

        copy.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(copy.label, "Copy code")
        app.buttons["Inspect clipboard"].tap()
        XCTAssertTrue(app.staticTexts["Clipboard unchanged"].exists)
    }

    @MainActor
    func testEquivalentUnicodeWithDifferentBytesResetsFeedback() {
        let app = launchFixture()
        let copy = app.buttons["code-block-copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))

        let started = ProcessInfo.processInfo.systemUptime
        copy.tap()
        XCTAssertEqual(copy.label, "Code copied")
        app.buttons["Switch to composed code"].tap()
        XCTAssertEqual(copy.label, "Copy code")
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 2,
                          "The reset must be observed before the copy feedback timer can expire.")
        app.buttons["Inspect clipboard"].tap()
        XCTAssertTrue(app.staticTexts["Unexpected clipboard content"].exists)

        copy.tap()
        app.buttons["Inspect clipboard"].tap()
        XCTAssertTrue(app.staticTexts["Exact code on clipboard"].exists)
    }

    @MainActor
    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--code-block-copy-interaction"]
        app.launch()
        return app
    }
}
