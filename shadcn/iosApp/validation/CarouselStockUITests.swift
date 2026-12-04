import Foundation
import XCTest

final class CarouselStockUITests: XCTestCase {
    @MainActor
    func testStockContactForegroundLease() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--carousel-stock-contacts"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))

        // The test runner writes inside its own sandbox. The Mac records and sends the HID input.
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
        let receipt = documents.appendingPathComponent("stock-carousel-foreground.json")
        let started = Date().timeIntervalSince1970
        try JSONEncoder().encode(["started": started]).write(to: receipt, options: .atomic)
        try await Task.sleep(nanoseconds: 45_000_000_000)
        XCTAssertEqual(app.state, .runningForeground, "The stock UIKit app left the foreground during calibration")
        let evidence = ["started": started, "ended": Date().timeIntervalSince1970]
        try JSONEncoder().encode(evidence).write(to: receipt, options: .atomic)
        let attachment = XCTAttachment(data: try JSONEncoder().encode(evidence), uniformTypeIdentifier: "public.json")
        attachment.name = "Stock UIKit foreground interval"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
