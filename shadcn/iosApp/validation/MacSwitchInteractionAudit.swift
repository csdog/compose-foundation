import AppKit
import SwiftUI

@MainActor
private final class SwitchAuditState: ObservableObject {
    @Published private(set) var isOn = false
    @Published var isEnabled = true
    var beforeFocused = false
    private(set) var writes = 0

    func set(_ value: Bool) {
        isOn = value
        writes += 1
    }
}

private struct SwitchAuditFixture: View {
    @ObservedObject var state: SwitchAuditState
    @FocusState private var beforeFocused: Bool
    let stock: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("Before switch")
                .frame(height: 44)
                .focusable()
                .focused($beforeFocused)
                .onChange(of: beforeFocused) { _, focused in state.beforeFocused = focused }
            Group {
                if stock {
                    Button("Software Updates") { state.set(!state.isOn) }
                        .buttonStyle(.plain)
                } else {
                    Switch(isOn: Binding(get: { state.isOn }, set: { state.set($0) })) {
                        Text("Software Updates")
                    }
                }
            }
            .disabled(!state.isEnabled)
            .frame(height: 44)
        }
        .frame(width: 240, height: 88)
        .defaultFocus($beforeFocused, true)
        .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
private struct MacSwitchInteractionAudit {
    static func main() {
        let stockKeyboard = CommandLine.arguments.contains("--stock-keyboard")
        let keyboard = stockKeyboard || CommandLine.arguments.contains("--switch-keyboard")
        let state = SwitchAuditState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 88),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: SwitchAuditFixture(state: state, stock: stockKeyboard))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")
            require(!state.isOn && state.writes == 0, "The binding starts off with no writes")

            if keyboard {
                require(state.beforeFocused, "Keyboard audit starts before the control")
                await press((48, "\t"), in: window)
                require(!state.beforeFocused, "Native Tab leaves the preceding control")
            }
            await activate(keyboard: keyboard, in: window)
            require(state.isOn && state.writes == 1, "Enabled activation turns the switch on once")

            state.isEnabled = false
            try? await Task.sleep(for: .milliseconds(180))
            await activate(keyboard: keyboard, in: window)
            require(state.isOn && state.writes == 1, "Disabled activation leaves the binding alone")

            state.isEnabled = true
            try? await Task.sleep(for: .milliseconds(180))
            if keyboard {
                if !state.beforeFocused {
                    await press((48, "\u{19}"), modifiers: .shift, in: window)
                }
                require(state.beforeFocused, "Real focus returns to the preceding control")
                await press((48, "\t"), in: window)
                require(!state.beforeFocused, "Native Tab leaves the preceding control after re-enabling")
            }
            await activate(keyboard: keyboard, in: window)
            require(!state.isOn && state.writes == 2, "Re-enabled activation turns the switch off once")

            let mode = stockKeyboard ? "stock keyboard" : keyboard ? "Switch keyboard" : "Switch pointer"
            print("PASS: \(mode) activation before disabling and after re-enabling")
            exit(0)
        }
        app.run()
    }

    private static func activate(keyboard: Bool, in window: NSWindow) async {
        if keyboard {
            await press((49, " "), in: window)
        } else {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 120, y: 22), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) {
                    NSApp.postEvent(event, atStart: false)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private static func press(
        _ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], in window: NSWindow
    ) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: false, keyCode: key.0
            ) {
                NSApp.sendEvent(event)
            }
        }
        try? await Task.sleep(for: .milliseconds(180))
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
