import CoreGraphics
import Foundation
import XCTest

@available(iOS 27.0, *)
final class VoiceOverUITests: XCTestCase {
    @MainActor
    func testControlAnnouncesAndActivatesPlainSwiftUIButton() throws {
        try withVoiceOver("--voiceover-control") { app, reader in
            XCTAssertTrue(app.buttons["Audit control button"].waitForExistence(timeout: 5))
            try findSpeech("Audit control button", reader: reader)
            activateFocusedItem(in: app)
            XCTAssertTrue(app.staticTexts["Control activations: 1"].waitForExistence(timeout: 6))
        }
    }

    @MainActor
    func testTabsAnnounceSelectionAndDisabledState() throws {
        try withVoiceOver("--tabs-manual-interaction") { app, reader in
            XCTAssertTrue(app.staticTexts["Manual panel: Overview"].waitForExistence(timeout: 5))
            let overview = try findSpeech("Overview", reader: reader)
            XCTAssertTrue(overview.localizedCaseInsensitiveContains("selected"), overview)

            let restricted = try findSpeech("Restricted", reader: reader)
            XCTAssertTrue(["dimmed", "disabled", "unavailable"].contains(where: {
                restricted.localizedCaseInsensitiveContains($0)
            }), restricted)
            let activity = try findSpeech("Activity", reader: reader)
            XCTAssertFalse(activity.localizedCaseInsensitiveContains("selected"), activity)
            XCTAssertTrue(app.staticTexts["Manual panel: Overview"].exists)
            activateFocusedItem(in: app)
            XCTAssertTrue(app.staticTexts["Manual panel: Activity"].waitForExistence(timeout: 6))
        }
    }

    @MainActor
    func testDialogAnnouncesHeadingAndRestoresTrigger() throws {
        try verifyOverlay(trigger: "Open dialog", heading: "Audit dialog", close: "Close", dismissals: "Dialog dismissals: 1")
    }

    @MainActor
    func testSheetAnnouncesHeadingAndRestoresTrigger() throws {
        try verifyOverlay(trigger: "Open sheet", heading: "Audit sheet", close: "Done", dismissals: "Sheet dismissals: 1")
    }

    @MainActor
    private func verifyOverlay(trigger: String, heading: String, close: String, dismissals: String) throws {
        try withVoiceOver("--overlay-focus") { app, reader in
            XCTAssertTrue(app.buttons[trigger].waitForExistence(timeout: 5))
            try findSpeech(trigger, reader: reader)
            activateFocusedItem(in: app)
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 6))
            try expectCurrentSpeech(heading, reader: reader)

            try findSpeech(close, reader: reader)
            activateFocusedItem(in: app)
            XCTAssertTrue(app.staticTexts[dismissals].waitForExistence(timeout: 6))
            try expectCurrentSpeech(trigger, reader: reader)
        }
    }

    @MainActor
    private func withVoiceOver(
        _ mode: String, test: (XCUIApplication, XCUIVoiceOverService) throws -> Void
    ) throws {
        continueAfterFailure = false
        let reader = XCUIDevice.shared.voiceOverService
        try reader.enable()
        defer { try? reader.disable() }
        XCTAssertTrue(reader.isEnabled)
        let app = XCUIApplication()
        app.launchArguments = [mode, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        try test(app, reader)
        XCTAssertTrue(reader.isEnabled)
    }

    @MainActor @discardableResult
    private func findSpeech(_ text: String, reader: XCUIVoiceOverService) throws -> String {
        var utterances: [String] = []
        for step in 0...10 {
            let speech = try readSpeech {
                try (step == 0 ? reader.currentSpeech() : reader.moveForward()).utterance
            }
            guard let speech else {
                utterances.append(step == 0 ? "<initial speech unavailable>" : "<no speech after forward>")
                continue
            }
            utterances.append(speech)
            if speech.localizedCaseInsensitiveContains(text) {
                print("VoiceOver traversal: \(utterances)")
                return speech
            }
        }
        XCTFail("VoiceOver did not reach \(text). Utterances: \(utterances)")
        return ""
    }

    @MainActor
    private func expectCurrentSpeech(_ text: String, reader: XCUIVoiceOverService) throws {
        let deadline = Date().addingTimeInterval(10)
        var utterances: [String] = []
        repeat {
            let speech = try readSpeech { try reader.currentSpeech().utterance } ?? "<no current speech>"
            if utterances.last != speech { utterances.append(speech) }
            if speech.localizedCaseInsensitiveContains(text) {
                print("VoiceOver current focus: \(utterances)")
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        XCTFail("VoiceOver focus did not reach \(text). Utterances: \(utterances)")
    }

    private func readSpeech(_ read: () throws -> String) throws -> String? {
        do {
            return try read()
        } catch let error as NSError where error.domain == "com.apple.xctest.voiceoverservice" && error.code == 3 {
            // A newly launched app may have no current utterance before the first VoiceOver move.
            return nil
        }
    }

    @MainActor
    private func activateFocusedItem(in app: XCUIApplication) {
        // Activate the reader's focused element from empty content, away from the focused control.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)).doubleTap()
    }
}
