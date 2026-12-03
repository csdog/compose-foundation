import AppKit
import CoreGraphics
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
        let names = ["Amber", "Cobalt"].filter { spoken.localizedCaseInsensitiveContains($0) }
        return names.count == 1 ? names.first : nil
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
