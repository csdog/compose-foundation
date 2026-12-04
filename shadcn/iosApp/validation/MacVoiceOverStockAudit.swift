import AppKit
import CoreGraphics
import Darwin
import SwiftUI

@MainActor
private final class StockVoiceOverState: ObservableObject {
    var voiceOver: Bool?
    var amberActivations = 0
    var cobaltActivations = 0
}

private struct StockVoiceOverControls: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let state: StockVoiceOverState

    var body: some View {
        VStack(spacing: 16) {
            Button("Amber") { state.amberActivations += 1 }
            Button("Cobalt") { state.cobaltActivations += 1 }
        }
        .frame(width: 300, height: 170)
        .onChange(of: voiceOver, initial: true) { _, value in state.voiceOver = value }
    }
}

@main
@MainActor
enum MacVoiceOverStockAudit {
    private static let voiceOverModifiers: CGEventFlags = [.maskControl, .maskAlternate]
    private static let pasteboard = NSPasteboard.general

    static func main() {
        let app = NSApplication.shared
        let state = StockVoiceOverState()
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 170),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "System speech audit"
        window.contentView = NSHostingView(rootView: StockVoiceOverControls(state: state))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            if CommandLine.arguments.contains("--system-applescript") {
                let passed = await verifyAppleScript(state, window: window)
                exit(passed ? 0 : 2)
            }
            guard await waitUntil(seconds: 4, { window.isKeyWindow && state.voiceOver != nil }),
                  CGPreflightPostEventAccess() else {
                print("INCONCLUSIVE: Runner does not have an active window or system keyboard event access.")
                exit(2)
            }
            let enablesVoiceOver = state.voiceOver == false
            if enablesVoiceOver { press(96, modifiers: .maskCommand) }
            var passed = false
            if await waitUntil(seconds: 8, { state.voiceOver == true }) {
                passed = await verifySpeech(state)
            } else {
                print("INCONCLUSIVE: SwiftUI did not observe system VoiceOver after Command-F5.")
            }
            if enablesVoiceOver, state.voiceOver == true {
                press(96, modifiers: .maskCommand)
                if !(await waitUntil(seconds: 5, { state.voiceOver == false })) {
                    print("INCONCLUSIVE: Could not confirm restoration of the runner's VoiceOver setting.")
                    passed = false
                }
            }
            exit(passed ? 0 : 2)
        }
        app.run()
    }

    private struct ProbeError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static let voiceOverBundle = "com.apple.VoiceOver"

    private static func verifyAppleScript(_ state: StockVoiceOverState, window: NSWindow) async -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let sessionUser = (session?[kCGSessionUserIDKey] as? NSNumber)?.uint32Value
        guard sessionUser == getuid(),
              (session?[kCGSessionLoginDoneKey] as? Bool) == true else {
            print("INCONCLUSIVE [startup]: No logged-in WindowServer session for the probe user.")
            return false
        }
        guard await waitUntil(seconds: 5, { window.isKeyWindow && NSApp.isActive && state.voiceOver != nil }) else {
            print("INCONCLUSIVE [startup]: keyWindow=\(window.isKeyWindow) foreground=\(NSApp.isActive) " +
                  "VoiceOver=\(String(describing: state.voiceOver))")
            return false
        }

        let initiallyEnabled = state.voiceOver == true
        let existing = NSRunningApplication.runningApplications(withBundleIdentifier: voiceOverBundle)
        var starter: Process?
        var startedAt: Date?
        var passed = false
        var stage = "startup"
        do {
            if !initiallyEnabled {
                guard existing.isEmpty else {
                    throw ProbeError("An existing VoiceOver process is not active in this window.")
                }
                let launch = Process()
                launch.executableURL = URL(fileURLWithPath:
                    "/System/Library/CoreServices/VoiceOver.app/Contents/MacOS/VoiceOverStarter")
                launch.standardOutput = FileHandle.nullDevice
                launch.standardError = FileHandle.nullDevice
                startedAt = Date()
                try launch.run()
                starter = launch
            }
            guard await waitUntil(seconds: 18, { state.voiceOver == true }) else {
                throw ProbeError("The audit window did not observe real system VoiceOver starting.")
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            guard await waitUntil(seconds: 4, { window.isKeyWindow && NSApp.isActive }) else {
                throw ProbeError("The stock button window did not regain the foreground.")
            }
            print("CONTROL [startup]: VoiceOver active in the stock audit window.")

            for (target, movement) in [("Amber", nil), ("Cobalt", "right"), ("Amber", "left")] as [(String, String?)] {
                stage = "cursor"
                if let movement {
                    _ = try await voiceOverScript("tell vo cursor to move \(movement)")
                } else {
                    for _ in 0..<12 {
                        if buttonName(in: try await voiceOverScript("return text under cursor of vo cursor")) == target {
                            break
                        }
                        _ = try await voiceOverScript("tell vo cursor to move right")
                    }
                }
                try? await Task.sleep(for: .milliseconds(350))
                guard NSApp.isActive,
                      buttonName(in: try await voiceOverScript("return text under cursor of vo cursor")) == target else {
                    throw ProbeError("VoiceOver cursor did not reach \(target) in the stock audit window.")
                }
                print("CONTROL [cursor]: \(target)")

                stage = "speech"
                let deadline = ContinuousClock.now + .seconds(4)
                var spoken: String?
                repeat {
                    let phrase = try await voiceOverScript("return content of last phrase")
                    if buttonName(in: phrase) == target {
                        spoken = phrase
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(160))
                } while ContinuousClock.now < deadline
                guard let spoken else { throw ProbeError("VoiceOver did not speak \(target).") }
                print("CONTROL [speech]: \(String(reflecting: spoken))")
            }

            stage = "activation"
            guard state.amberActivations == 0, state.cobaltActivations == 0 else {
                throw ProbeError("The button counters were already nonzero before the activation command.")
            }
            _ = try await voiceOverScript("tell vo cursor to perform action")
            _ = await waitUntil(seconds: 3, { state.amberActivations != 0 || state.cobaltActivations != 0 })
            try? await Task.sleep(for: .milliseconds(350))
            guard state.amberActivations == 1, state.cobaltActivations == 0 else {
                throw ProbeError("Expected Amber=1 and Cobalt=0, got \(state.amberActivations) and \(state.cobaltActivations).")
            }
            print("CONTROL [activation]: Amber=1 Cobalt=0")
            passed = true
        } catch {
            print("INCONCLUSIVE [\(stage)]: \(error)")
        }

        if let starter, let startedAt {
            if starter.isRunning { starter.terminate() }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: voiceOverBundle)
            if running.count == 1, let owned = running.first,
               let launchedAt = owned.launchDate, launchedAt >= startedAt {
                // Terminate this identified application only. The preflight required no existing VoiceOver.
                if !owned.isTerminated { _ = owned.terminate() }
            }
            let restored = await waitUntil(seconds: 6) {
                state.voiceOver == false &&
                    NSRunningApplication.runningApplications(withBundleIdentifier: voiceOverBundle).isEmpty
            }
            if !restored {
                print("INCONCLUSIVE [cleanup]: Could not verify that the VoiceOver instance started by the probe stopped.")
                passed = false
            } else {
                print("CONTROL [cleanup]: Probe-started VoiceOver stopped.")
            }
        }
        if passed { print("PASS: System VoiceOver spoke Amber, Cobalt, Amber and activated Amber once.") }
        return passed
    }

    private static func voiceOverScript(_ command: String) async throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", """
            with timeout of 3 seconds
                tell application "VoiceOver"
                    with transaction
                        \(command)
                    end transaction
                end tell
            end timeout
            """]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        try? pipe.fileHandleForWriting.close()
        guard await waitUntil(seconds: 5, { !process.isRunning }) else {
            process.terminate()
            throw ProbeError("VoiceOver AppleScript command exceeded its deadline.")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let result = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw ProbeError("VoiceOver AppleScript exited \(process.terminationStatus): \(result)")
        }
        return result
    }

    private static func buttonName(in text: String) -> String? {
        let names = ["Amber", "Cobalt"].filter { text.localizedCaseInsensitiveContains($0) }
        return names.count == 1 ? names.first : nil
    }

    private static func verifySpeech(_ state: StockVoiceOverState) async -> Bool {
        var foundAmber = false
        for _ in 0..<12 {
            if await copySpokenButton() == "Amber" {
                foundAmber = true
                break
            }
            await move(124)
        }
        guard foundAmber else {
            print("INCONCLUSIVE: VoiceOver did not copy spoken output identifying Amber.")
            return false
        }
        print("Speech clipboard: Amber")
        await move(124)
        guard await copySpokenButton() == "Cobalt" else {
            print("INCONCLUSIVE: Next VoiceOver item did not copy spoken output identifying Cobalt.")
            return false
        }
        print("Speech clipboard: Cobalt")
        await move(123)
        guard await copySpokenButton() == "Amber" else {
            print("INCONCLUSIVE: Previous VoiceOver item did not copy spoken output identifying Amber.")
            return false
        }
        print("Speech clipboard: Amber")
        press(49, modifiers: voiceOverModifiers)
        try? await Task.sleep(for: .milliseconds(900))
        guard state.amberActivations == 1, state.cobaltActivations == 0 else {
            print("INCONCLUSIVE: VoiceOver activation did not invoke Amber exactly once.")
            return false
        }
        print("PASS: System VoiceOver spoke Amber, Cobalt, Amber and activated Amber once.")
        return true
    }

    private static func copySpokenButton() async -> String? {
        pasteboard.clearContents()
        pasteboard.setString(UUID().uuidString, forType: .string)
        let marker = pasteboard.changeCount
        press(8, modifiers: voiceOverModifiers.union(.maskShift))
        guard await waitUntil(seconds: 2, { pasteboard.changeCount != marker }),
              let spoken = pasteboard.string(forType: .string) else { return nil }
        return buttonName(in: spoken)
    }

    private static func move(_ key: CGKeyCode) async {
        press(key, modifiers: voiceOverModifiers)
        try? await Task.sleep(for: .milliseconds(480))
    }

    private static func press(_ key: CGKeyCode, modifiers: CGEventFlags) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return }
            event.flags = modifiers
            event.post(tap: .cghidEventTap)
        }
    }

    private static func waitUntil(seconds: Int, _ ready: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !ready() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(80))
        }
        return ready()
    }
}
