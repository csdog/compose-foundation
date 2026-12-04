import XCTest

final class ResizableContactUITests: XCTestCase {
    @MainActor func testLTRFirstContact() throws { try verify(rightToLeft: false, attempt: 1) }
    @MainActor func testLTRSecondContact() throws { try verify(rightToLeft: false, attempt: 2) }
    @MainActor func testRTLFirstContact() throws { try verify(rightToLeft: true, attempt: 1) }
    @MainActor func testRTLSecondContact() throws { try verify(rightToLeft: true, attempt: 2) }

    @MainActor
    private func verify(rightToLeft: Bool, attempt: Int) throws {
        let app = XCUIApplication()
        let direction = rightToLeft ? "RTL" : "LTR"
        let lane = "\(direction.lowercased())-\(attempt)"
        app.launchArguments = ["--layout-resizable-touch", "--layout-touch-trace=\(lane)",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if rightToLeft { app.launchArguments.append("--layout-touch-rtl") }
        app.launch()
        defer {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Resizable-\(lane)-final"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }

        let ready = app.staticTexts["Nested resize \(direction)"]
        XCTAssertTrue(ready.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Resize writes: 0/0"].exists)
        XCTAssertTrue(app.staticTexts["Adjacent actions: 0"].exists)
        XCTAssertTrue(app.staticTexts["Split fractions: 50/25"].exists)

        let button = app.buttons["Adjacent action"]
        XCTAssertTrue(button.isEnabled)
        let initial = try dividerFrames(in: app)
        let tap = roundedCenter(of: button.frame)
        let outer = roundedCenter(of: initial.outer)
        let inner = roundedCenter(of: initial.inner)
        let offset = rightToLeft ? outer.x - tap.x : tap.x - outer.x
        guard (8...21).contains(offset), inner.y - tap.y >= 18 else {
            XCTFail("Unexpected initial button and divider positions: \(tap), \(outer), \(inner)")
            return
        }

        let window = app.windows.firstMatch
        let coordinateOrigin = window.coordinate(withNormalizedOffset: .zero)
        let originFrame = window.frame
        func coordinate(_ point: CGPoint) -> XCUICoordinate {
            coordinateOrigin.withOffset(CGVector(dx: point.x - originFrame.minX, dy: point.y - originFrame.minY))
        }
        coordinate(tap).tap()
        XCTAssertTrue(app.staticTexts["Adjacent actions: 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Resize writes: 0/0"].exists)
        let afterTap = try dividerFrames(in: app)
        XCTAssertEqual(afterTap.outer, initial.outer)
        XCTAssertEqual(afterTap.inner, initial.inner)
        XCTAssertEqual(roundedCenter(of: button.frame), tap)

        let start = CGPoint(x: tap.x, y: inner.y)
        guard initial.outer.contains(start), initial.inner.contains(start), !button.frame.contains(start) else {
            XCTFail("The drag needs to start in both measured divider bands and outside the button: \(start)")
            return
        }
        let destination = CGPoint(x: start.x, y: start.y + 38)
        print("RESIZABLE CONTACT \(lane) tap=\(tap) drag=\(start)→\(destination) neighboring=\(button.frame)")
        coordinate(start).press(forDuration: 0.05, thenDragTo: coordinate(destination),
                                withVelocity: XCUIGestureVelocity(rawValue: 76), thenHoldForDuration: 0)

        XCTAssertTrue(app.staticTexts["Resize writes: 0/1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Adjacent actions: 1"].exists, "A resize must not invoke the adjacent button")
        XCTAssertFalse(app.staticTexts["Adjacent actions: 2"].exists)
        let fractions = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Split fractions: "))
        XCTAssertEqual(fractions.count, 1)
        XCTAssertTrue((41...45).map { "Split fractions: 50/\($0)" }.contains(fractions.firstMatch.label))
        let final = try dividerFrames(in: app)
        XCTAssertEqual(final.outer.midX, initial.outer.midX, accuracy: 2)
        XCTAssertEqual(final.inner.midX, initial.inner.midX, accuracy: 2)
        XCTAssertEqual(final.inner.midY - initial.inner.midY, 38, accuracy: 5)
    }

    @MainActor
    private func dividerFrames(in app: XCUIApplication) throws -> (outer: CGRect, inner: CGRect) {
        // The SwiftUI adjustment surfaces appear as Other in XCTest, even when the legacy AX bridge calls them sliders.
        let dividers = app.otherElements.matching(NSPredicate(format: "label == %@", "Resize panels")).allElementsBoundByIndex
        let frames = dividers.map(\.frame)
        let window = app.windows.firstMatch.frame
        let upright = frames.filter { $0.width > 0 && $0.height > 2 * $0.width }
        let flat = frames.filter { $0.height > 0 && $0.width > 2 * $0.height }
        guard frames.count == 2, frames.allSatisfy({ !$0.isInfinite && !$0.isEmpty && window.contains($0) }),
              upright.count == 1, flat.count == 1 else {
            let inventory = XCTAttachment(string: app.debugDescription)
            inventory.name = "AX hierarchy without two distinct measured divider frames"
            inventory.lifetime = .keepAlways
            add(inventory)
            return try XCTUnwrap(nil, "Expected one upright and one flat Resize panels element inside \(window); measured \(frames)")
        }
        print("RESIZABLE GEOMETRY outer=\(upright[0]) inner=\(flat[0])")
        return (upright[0], flat[0])
    }

    private func roundedCenter(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX.rounded(), y: rect.midY.rounded())
    }
}
