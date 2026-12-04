import XCTest

final class SheetStartupUITests: XCTestCase {
    @MainActor
    func testAUIKitControl() {
        let app = launch("uikit")
        XCTAssertTrue(app.staticTexts["UIKit launch control ready"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    func testBStockSheetVetoAndClose() {
        let app = launch("stock")
        let open = app.buttons["Open system sheet"]
        let close = app.buttons["Close from content"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        XCTAssertTrue(app.staticTexts["Sheet content close requests: 1"].waitForExistence(timeout: 8))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.staticTexts["System sheet close requests: 2"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["System sheet dismissals: 1"].waitForExistence(timeout: 8))
        XCTAssertTrue(open.isHittable)
        XCTAssertFalse(close.exists)
    }

    @MainActor
    func testCConstantFalseProductAttachmentAppears() {
        let app = launch("attachment")
        XCTAssertTrue(app.staticTexts["Closed product Sheet attachment ready"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.staticTexts["Audit system SheetClose"].exists)
        XCTAssertFalse(app.staticTexts["Closed attachment content"].exists)
    }

    @MainActor
    func testDProductSheetVetoDismissalAndReopen() {
        let app = launch("slot")
        let open = app.buttons["Open system sheet"]
        let close = app.buttons["Close from content"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        close.tap()
        XCTAssertTrue(app.staticTexts["Sheet content close requests: 1"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sheet content dismissals: 0"].exists)
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.staticTexts["System sheet close requests: 2"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["System sheet dismissals: 1"].waitForExistence(timeout: 8))
        XCTAssertFalse(close.exists)
        XCTAssertTrue(open.isHittable)
        open.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sheet content close requests: 2"].exists)
        XCTAssertTrue(app.staticTexts["Sheet content dismissals: 1"].exists)
    }

    @MainActor
    private func launch(_ role: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--sheet-launch-\(role)", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        return app
    }
}
