import UIKit
import XCTest

final class TextareaUITests: XCTestCase {
    @MainActor
    func testFocusMultilineInkAndDisabledNoWrite() throws {
        let app = launch(rightToLeft: false)
        let editor = app.textViews["textarea-editor"]
        let other = app.textFields["textarea-other"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let idle = try redPixels(in: editor, app: app, named: nil)

        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText("MMMMMM\nNNNN")
        expectValue("MMMMMM|NNNN", in: app)
        let focused = try redPixels(in: editor, app: app, named: "Textarea focused with two lines")
        XCTAssertGreaterThan(focused, idle + 30, "Focus must expose a red ring")
        let focusedInk = try ink(in: editor.frame.insetBy(dx: 6, dy: 6), app: app)
        XCTAssertGreaterThan(focusedInk.strong, 30, "Focused text should use the supplied foreground")

        other.tap()
        other.typeText("ok")
        let blurred = try redPixels(in: editor, app: app, named: nil)
        XCTAssertLessThanOrEqual(blurred, idle + 10, "Moving focus must clear the ring")
        app.buttons["Toggle invalid"].tap()
        let invalid = try redPixels(in: editor, app: app, named: nil)
        XCTAssertGreaterThan(invalid, blurred + 30, "Invalid state should show its own red outline")
        expectValue("MMMMMM|NNNN", in: app)
        app.buttons["Toggle invalid"].tap()
        app.buttons["Disable editor"].tap()
        XCTAssertFalse(editor.isEnabled)
        let disabledInk = try ink(in: editor.frame.insetBy(dx: 6, dy: 6), app: app,
                                  named: "Textarea disabled with preserved text")
        XCTAssertLessThan(disabledInk.strong, focusedInk.strong / 2)
        XCTAssertGreaterThan(disabledInk.dimmed, 20, "Disabled text must remain visible")
        expectValue("MMMMMM|NNNN", in: app)

        other.tap()
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists, "A disabled editor must not take the other editor's input")
        app.typeText("x")
        XCTAssertEqual(other.value as? String, "okx")
        expectValue("MMMMMM|NNNN", in: app)
    }

    @MainActor
    func testNativeMultilineEditingFollowsRTL() throws {
        let app = launch(rightToLeft: true)
        XCTAssertTrue(app.staticTexts["Textarea RTL"].waitForExistence(timeout: 5))
        let editor = app.textViews["textarea-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // Latin typing keeps the input transport identical. Position must follow the RTL layout.
        editor.typeText("MMM\nNN")
        expectValue("MMM|NN", in: app)
        let bounds = editor.frame.insetBy(dx: 6, dy: 6)
        let half = bounds.width / 2
        let left = try ink(in: CGRect(x: bounds.minX, y: bounds.minY, width: half, height: bounds.height), app: app)
        let right = try ink(in: CGRect(x: bounds.midX, y: bounds.minY, width: half, height: bounds.height), app: app,
                            named: "Textarea RTL multiline editing")
        XCTAssertGreaterThan(right.strong, max(30, left.strong * 3),
                             "Native multiline text should have its ink toward the logical start")
    }

    @MainActor
    private func launch(rightToLeft: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--textarea-touch-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if rightToLeft { app.launchArguments.append("--textarea-touch-rtl") }
        app.launch()
        return app
    }

    @MainActor
    private func expectValue(_ value: String, in app: XCUIApplication) {
        let result = app.staticTexts["textarea-result"]
        let matches = NSPredicate(format: "label == %@", "Bound text: " + value)
        let visible = XCTNSPredicateExpectation(predicate: matches, object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
    }

    @MainActor
    private func redPixels(in editor: XCUIElement, app: XCUIApplication, named: String?) throws -> Int {
        let bytes = try pixels(in: editor.frame.insetBy(dx: -5, dy: -5), app: app, named: named)
        return stride(from: 0, to: bytes.count, by: 4).reduce(into: 0) { result, offset in
            let (red, green, blue) = (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
            if red >= 135 && red >= green + 40 && red >= blue + 40 { result += 1 }
        }
    }

    @MainActor
    private func ink(in rect: CGRect, app: XCUIApplication, named: String? = nil) throws -> (strong: Int, dimmed: Int) {
        let bytes = try pixels(in: rect, app: app, named: named)
        return stride(from: 0, to: bytes.count, by: 4).reduce(into: (strong: 0, dimmed: 0)) { result, offset in
            let (red, green, blue) = (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
            guard blue >= red + 30 && blue >= green + 22 else { return }
            if red <= 85 { result.strong += 1 } else { result.dimmed += 1 }
        }
    }

    @MainActor
    private func pixels(in rect: CGRect, app: XCUIApplication, named: String?) throws -> [UInt8] {
        let screenshot = XCUIScreen.main.screenshot()
        if let named {
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = named
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let screen = app.frame
        XCTAssertGreaterThan(screen.width, 0)
        XCTAssertGreaterThan(screen.height, 0)
        let xScale = CGFloat(image.width) / screen.width
        let yScale = CGFloat(image.height) / screen.height
        XCTAssertEqual(xScale, yScale, accuracy: 0.05, "The app and screenshot must share one physical scale")
        let crop = CGRect(x: (rect.minX - screen.minX) * xScale, y: (rect.minY - screen.minY) * yScale,
                          width: rect.width * xScale, height: rect.height * yScale).integral
        let clipped = try XCTUnwrap(image.cropping(to: crop))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: clipped.width, height: clipped.height,
                                            bitsPerComponent: 8, bytesPerRow: clipped.width * 4, space: colorSpace,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                                | CGBitmapInfo.byteOrder32Big.rawValue))
        context.draw(clipped, in: CGRect(x: 0, y: 0, width: clipped.width, height: clipped.height))
        let raw = try XCTUnwrap(context.data)
        let rgba = raw.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * context.height)
        return Array(UnsafeBufferPointer(start: rgba, count: context.bytesPerRow * context.height))
    }
}
