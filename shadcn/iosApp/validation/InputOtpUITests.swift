import XCTest
import UIKit

final class InputOtpUITests: XCTestCase {
    @MainActor
    func testLettersAndDigitsKeepTheirCaseAndRespectLength() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--input-otp-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let field = app.textFields["Verification code"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Ab-3 Z9x0")
        XCTAssertTrue(app.staticTexts["Accepted: Ab3Z9x"].waitForExistence(timeout: 5))

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Alphanumeric OTP after filtering and length limit"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testNumericFocusFromFirstGroupAndRawPasteFiltering() throws {
        try verifyNumericInput(at: 0.1)
    }

    @MainActor
    func testNumericFocusFromSecondGroupAndRawPasteFiltering() throws {
        try verifyNumericInput(at: 0.9)
    }

    @MainActor
    private func verifyNumericInput(at fraction: CGFloat) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--numeric-otp-interaction", "--numeric-otp-paste-probe",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let field = app.textFields["Verification code"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields.matching(identifier: "Verification code").count, 1)
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(app.staticTexts["Accepted: empty"].exists)
        XCTAssertGreaterThanOrEqual(field.frame.width, 128)
        XCTAssertGreaterThan(field.frame.height, 0)
        XCTAssertNil(try captureRing("Before focus"), "An unfocused slot must not draw its ring")

        field.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Expected the real numeric keyboard")
        let first = try XCTUnwrap(captureRing("After touch focus"), "The first active slot must draw its ring")

        // The numeric keyboard has no hyphen. Send the exact mixed payload through UIKit's actual Paste command.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).press(forDuration: 0.85)
        let paste = app.descendants(matching: .any).matching(identifier: "Paste").firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Expected a native Paste menu item")
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        XCTAssertTrue(app.staticTexts["Accepted: 123456"].waitForExistence(timeout: 5))
        let last = try XCTUnwrap(captureRing("After filtering raw Paste and applying length limit"))
        XCTAssertLessThan(first.maxX, last.minX, "The active ring must advance from the first slot to the last")
    }

    @MainActor
    private func captureRing(_ name: String) throws -> CGRect? {
        let capture = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: capture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let image = try XCTUnwrap(UIImage(data: capture.pngRepresentation)?.cgImage)
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drewImage = pixels.withUnsafeMutableBytes { storage -> Bool in
            guard let context = CGContext(data: storage.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        XCTAssertTrue(drewImage, "Could not read the screen screenshot as RGBA")
        guard drewImage else { return nil }

        var minX = width, maxX = 0, minY = height, maxY = 0
        var rows = [Int](repeating: 0, count: height)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                if pixels[offset] >= 180, pixels[offset + 1] < 100, pixels[offset + 2] >= 180 {
                    rows[y] += 1
                    minX = min(minX, x)
                    maxX = max(maxX, x + 1)
                }
            }
            if rows[y] > 0 {
                minY = min(minY, y)
                maxY = max(maxY, y + 1)
            }
        }
        guard minY < maxY else { return nil }
        let ringHeight = maxY - minY
        let quarter = max(1, ringHeight / 4)
        let topEdge = rows[minY..<(minY + quarter)].max() ?? 0
        let bottomEdge = rows[(maxY - quarter)..<maxY].max() ?? 0
        XCTAssertGreaterThanOrEqual(Double(min(topEdge, bottomEdge)), Double(ringHeight) / 3,
                                    "Both horizontal focus edges must appear above the group border")
        return CGRect(x: CGFloat(minX), y: CGFloat(minY), width: CGFloat(maxX - minX), height: CGFloat(ringHeight))
    }
}
