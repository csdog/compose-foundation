import CoreGraphics
import Foundation
import XCTest

final class IOSVoiceOverStockUITests: XCTestCase {
    private struct ControlFailure: Error, CustomStringConvertible {
        let description: String

        init(_ description: String) { self.description = description }
    }

    @MainActor
    func testVoiceOverSpeechFocusAndActivation() throws {
        let reader = XCUIDevice.shared.voiceOverService
        let wasEnabled = reader.isEnabled
        var transcript: [String] = []
        func record(_ message: String) {
            let entry = "\(ProcessInfo.processInfo.systemUptime) \(message)"
            transcript.append(entry)
            print(entry)
        }
        defer {
            if !wasEnabled && reader.isEnabled {
                do {
                    try reader.disable()
                    guard !reader.isEnabled else { throw ControlFailure("VoiceOver did not turn off after the test") }
                    record("CLEANUP restored disabled VoiceOver")
                } catch {
                    record("CLEANUP ERROR \(String(reflecting: error))")
                    XCTFail("Could not restore the test device's VoiceOver state: \(error)")
                }
            }
            let attachment = XCTAttachment(string: transcript.joined(separator: "\n"))
            attachment.name = "Native VoiceOver transcript"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let amber = app.buttons["Amber"]
        let cobalt = app.buttons["Cobalt"]
        let focus = app.staticTexts["voiceover-stock-focus"]
        let actions = app.staticTexts["voiceover-stock-actions"]
        guard amber.waitForExistence(timeout: 8), cobalt.exists, focus.exists, actions.exists else {
            throw ControlFailure("SETUP: The two stock buttons and focus/action witnesses are unavailable")
        }
        let neutral = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.78))
        let point = neutral.screenPoint
        guard app.frame.contains(point), [amber, cobalt, focus, actions].allSatisfy({ !$0.frame.contains(point) }) else {
            throw ControlFailure("SETUP: The activation coordinate must be inside the window and away from all controls")
        }
        try waitForLabel("Amber actions: 0; Cobalt actions: 0", on: actions)
        if !wasEnabled {
            neutral.doubleTap()
            try waitForLabel("Amber actions: 0; Cobalt actions: 0", on: actions)
            do {
                try reader.enable()
            } catch {
                record("STARTUP ERROR \(String(reflecting: error))")
                throw error
            }
        }
        guard reader.isEnabled, app.state == .runningForeground else {
            throw ControlFailure("STARTUP: VoiceOver is inactive or the stock audit app lost the foreground")
        }
        record("STARTUP VoiceOver active in the foreground audit app")

        func identifies(_ button: String, speech: String) -> Bool {
            let words = Set(speech.lowercased().split { !$0.isLetter }.map(String.init))
            let other = button == "Amber" ? "cobalt" : "amber"
            return words.contains(button.lowercased()) && words.contains("button") && !words.contains(other)
        }
        func read(_ stage: String, operation: @MainActor () throws -> XCUIVoiceOverService.Output) throws -> String {
            do {
                let speech = try operation().utterance
                record("SPEECH \(stage) \(String(reflecting: speech))")
                return speech
            } catch {
                record("SPEECH ERROR \(stage) \(String(reflecting: error))")
                throw error
            }
        }
        func requireFocus(_ button: String, speech: String) throws {
            guard identifies(button, speech: speech) else {
                throw ControlFailure("Expected VoiceOver to speak \(button); heard \(String(reflecting: speech))")
            }
            try waitForLabel("VoiceOver focus: \(button)", on: focus)
            record("FOCUS \(button) verified by SwiftUI's VoiceOver focus state")
        }

        var speech = (try? read("initial", operation: reader.currentSpeech)) ?? ""
        if identifies("Cobalt", speech: speech) {
            speech = try read("seek Amber backward", operation: reader.moveBackward)
        } else {
            for _ in 0..<6 where !identifies("Amber", speech: speech) {
                speech = try read("seek Amber forward", operation: reader.moveForward)
            }
        }
        try requireFocus("Amber", speech: speech)
        try requireFocus("Cobalt", speech: read("forward", operation: reader.moveForward))
        try requireFocus("Amber", speech: read("backward", operation: reader.moveBackward))

        try waitForLabel("Amber actions: 0; Cobalt actions: 0", on: actions)
        guard reader.isEnabled, app.state == .runningForeground else {
            throw ControlFailure("ACTIVATION: VoiceOver or the stock audit app is no longer active")
        }
        neutral.doubleTap()
        let expected = "Amber actions: 1; Cobalt actions: 0"
        try waitForLabel(expected, on: actions)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", expected), object: actions)
        changed.isInverted = true
        guard XCTWaiter.wait(for: [changed], timeout: 1) == .completed else {
            throw ControlFailure("ACTIVATION: An extra button action occurred after the off-control double-tap")
        }
        guard reader.isEnabled else { throw ControlFailure("ACTIVATION: VoiceOver did not stay active") }
        record("PASS: Native VoiceOver spoke Amber, Cobalt, Amber, moved focus, and activated only Amber once.")
    }

    @MainActor
    private func waitForLabel(_ expected: String, on element: XCUIElement) throws {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: element)
        guard XCTWaiter.wait(for: [match], timeout: 6) == .completed else {
            throw ControlFailure("Expected \(expected); accessibility exposed \(element.label)")
        }
    }
}
