import XCTest

final class DrawerReleaseUITests: XCTestCase {
    @MainActor
    func testSlowRelease() {
        swipeThenDismiss(velocity: 225)
    }

    @MainActor
    func testFastRelease() {
        swipeThenDismiss(velocity: 1_100)
    }

    @MainActor
    private func swipeThenDismiss(velocity: CGFloat) {
        let app = XCUIApplication()
        app.launchArguments.append("--drawer-release-display-clock")
        app.launch()
        let trigger = app.buttons["Open audit drawer"]
        XCTAssertTrue(trigger.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.5)
        trigger.tap()

        let heading = app.staticTexts["Audit drawer"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.55)
        let window = app.windows.firstMatch
        let frame = window.frame
        let y = heading.frame.minY - 24
        let distance = ((frame.maxY - y) * 0.64).rounded()
        let origin = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: y - frame.minY))
        let end = origin.withOffset(CGVector(dx: 0, dy: distance))
        origin.press(forDuration: 0.05, thenDragTo: end,
                     withVelocity: XCUIGestureVelocity(rawValue: velocity), thenHoldForDuration: 0)

        let closed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: heading
        )
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        XCTAssertTrue(trigger.exists)
        Thread.sleep(forTimeInterval: 0.7)
    }
}
