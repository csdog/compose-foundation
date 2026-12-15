import AppKit
import SwiftUI

private enum SwitchAuditFocus: String {
    case before, target, after
}

private struct SwitchAuditFocusKey: FocusedValueKey {
    typealias Value = SwitchAuditFocus
}

private extension FocusedValues {
    var switchAuditFocus: SwitchAuditFocus? {
        get { self[SwitchAuditFocusKey.self] }
        set { self[SwitchAuditFocusKey.self] = newValue }
    }
}

@MainActor
private final class SwitchAuditState: ObservableObject {
    @Published private(set) var isOn = false
    @Published var isEnabled = true
    var focus: SwitchAuditFocus?
    var targetEnvironmentEnabled: Bool?
    var beforeActivations = 0
    var afterActivations = 0
    var deliveredKeyDown: NSEvent?
    private(set) var writes = 0

    func set(_ value: Bool, source: String, actionEnabled: Bool) {
        let event = NSApp.currentEvent
        var key = "none"
        if let event, event.type == .keyDown || event.type == .keyUp {
            key = "\(event.keyCode)/\(event.type.rawValue)"
        }
        print("TARGET WRITE source=\(source) actionEnabled=\(actionEnabled) key=\(key) requested=\(value) "
              + "before \(keyboardState)")
        isOn = value
        writes += 1
    }

    var keyboardState: String {
        "requestedEnabled=\(isEnabled) targetEnvironmentEnabled=\(String(describing: targetEnvironmentEnabled)) "
            + "focus=\(focus?.rawValue ?? "none") isOn=\(isOn) writes=\(writes) "
            + "beforeActivations=\(beforeActivations) afterActivations=\(afterActivations)"
    }
}

private struct SwitchAuditTarget: View {
    @Environment(\.isEnabled) private var enabled
    @ObservedObject var state: SwitchAuditState
    let stock: Bool

    var body: some View {
        Group {
            if stock {
                Button("Software Updates") {
                    state.set(!state.isOn, source: "stock button", actionEnabled: enabled)
                }
                .buttonStyle(.plain)
            } else {
                Switch(isOn: Binding(get: { state.isOn }, set: {
                    state.set($0, source: "Switch binding", actionEnabled: enabled)
                })) {
                    Text("Software Updates")
                }
            }
        }
        .onChange(of: enabled, initial: true) { _, value in
            state.targetEnvironmentEnabled = value
            print("TARGET ENVIRONMENT \(state.keyboardState)")
        }
    }
}

private struct SwitchAuditFixture: View {
    @ObservedObject var state: SwitchAuditState
    @FocusedValue(\.switchAuditFocus) private var focus
    let stock: Bool
    let keyboard: Bool

    var body: some View {
        VStack(spacing: 0) {
            if keyboard {
                Button("Before switch") { state.beforeActivations += 1 }
                    .focusedValue(\.switchAuditFocus, .before)
                    .frame(height: 44)
            } else {
                Text("Before switch").frame(height: 44)
            }
            SwitchAuditTarget(state: state, stock: stock)
                .disabled(!state.isEnabled)
                .focusedValue(\.switchAuditFocus, .target)
                .frame(height: 44)
            if keyboard {
                Button("After switch") { state.afterActivations += 1 }
                    .focusedValue(\.switchAuditFocus, .after)
                    .frame(height: 44)
            }
        }
        .frame(width: 240, height: keyboard ? 132 : 88)
        .onChange(of: focus, initial: true) { _, focused in state.focus = focused }
        .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
private struct MacSwitchInteractionAudit {
    static func main() {
        let stockKeyboard = CommandLine.arguments.contains("--stock-keyboard")
        let keyboard = stockKeyboard || CommandLine.arguments.contains("--switch-keyboard")
        if keyboard {
            let mode = UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode")
            print("KEYBOARD navigationMode=\(mode)")
            require(mode & 2 != 0, "The audit process did not read enabled macOS Keyboard navigation", inconclusive: true)
        }
        let state = SwitchAuditState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: keyboard ? 132 : 88),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: SwitchAuditFixture(state: state, stock: stockKeyboard, keyboard: keyboard))
        window.center()
        window.makeKeyAndOrderFront(nil)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.window === window, event.keyCode == 48 || event.keyCode == 49 {
                state.deliveredKeyDown = event
                print("KEY code=\(event.keyCode) shift=\(event.modifierFlags.contains(.shift)) "
                      + state.keyboardState)
            }
            return event
        }

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(app.isActive && window.isKeyWindow, "The audit window needs focus", inconclusive: true)
            require(!state.isOn && state.writes == 0, "The binding starts off with no writes")

            if keyboard {
                await auditKeyboard(state, in: window, stock: stockKeyboard)
            } else {
                await auditPointer(state, in: window)
            }
            if let monitor { NSEvent.removeMonitor(monitor) }
            let mode = stockKeyboard ? "stock keyboard" : keyboard ? "Switch keyboard" : "Switch pointer"
            print("PASS: \(mode) activation before disabling and after re-enabling")
            exit(0)
        }
        app.run()
    }

    private static func auditPointer(_ state: SwitchAuditState, in window: NSWindow) async {
        await click(in: window)
        require(state.isOn && state.writes == 1, "Enabled activation turns the switch on once")

        state.isEnabled = false
        try? await Task.sleep(for: .milliseconds(180))
        await click(in: window)
        require(state.isOn && state.writes == 1, "Disabled activation leaves the binding alone")

        state.isEnabled = true
        try? await Task.sleep(for: .milliseconds(180))
        await click(in: window)
        require(!state.isOn && state.writes == 2, "Re-enabled activation turns the switch off once")
    }

    private static func auditKeyboard(_ state: SwitchAuditState, in window: NSWindow, stock: Bool) async {
        func expectFocus(_ focus: SwitchAuditFocus, _ step: String) {
            let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            print("FOCUS expected=\(focus.rawValue) actual=\(state.focus?.rawValue ?? "none") responder=\(responder)")
            require(state.focus == focus, step, inconclusive: stock)
        }

        let tab: (UInt16, String) = (48, "\t")
        let backTab: (UInt16, String) = (48, "\u{19}")
        let space: (UInt16, String) = (49, " ")
        let keyboardNavigation = NSApp.isFullKeyboardAccessEnabled
        print("APPKIT Keyboard navigation=\(keyboardNavigation) initialFocus=\(state.focus?.rawValue ?? "none")")
        require(keyboardNavigation, "AppKit must observe Keyboard navigation enabled", inconclusive: true)
        for attempt in 1...5 where state.focus != .before {
            await press(tab, state: state, in: window)
            print("STARTUP Tab \(attempt) focus=\(state.focus?.rawValue ?? "none")")
        }
        require(state.focus == .before, "Native Tab did not reach the preceding button", inconclusive: true)
        require(!state.isOn && state.writes == 0 && state.beforeActivations == 0 && state.afterActivations == 0,
                "Startup Tab must not activate any button", inconclusive: true)
        await press(space, state: state, in: window)
        require(state.focus == .before && state.beforeActivations == 1 && state.afterActivations == 0
                && !state.isOn && state.writes == 0,
                "Native Space must activate only the preceding button once", inconclusive: true)
        print("CALIBRATED: Native Space activated the preceding button once")

        await press(tab, state: state, in: window)
        expectFocus(.target, "One native Tab reaches the enabled target")
        require(!state.isOn && state.writes == 0, "Tab itself must not activate the target", inconclusive: stock)
        await press(space, state: state, in: window)
        require(state.isOn && state.writes == 1, "Native Space activates the focused target once", inconclusive: stock)

        state.isEnabled = false
        try? await Task.sleep(for: .milliseconds(180))
        require(state.targetEnvironmentEnabled == false,
                "The target must observe the disabled SwiftUI environment before Space", inconclusive: true)
        print("DISABLED SPACE before \(state.keyboardState)")
        await press(space, state: state, in: window)
        print("DISABLED SPACE after \(state.keyboardState)")
        if stock {
            if state.isOn && state.writes == 1 {
                print("STOCK DISABLED OBSERVED: Space did not write the stock binding")
            } else {
                print("STOCK DISABLED DEFECT: Space wrote the disabled stock binding; \(state.keyboardState)")
            }
            await qualifyReenabledStock(state, in: window)
            return
        }
        require(state.isOn && state.writes == 1, "Space while disabled leaves the binding alone", inconclusive: stock)
        // Disabling can leave focus on the target or move it before the next keyboard event.
        if state.focus == nil || state.focus == .target {
            await press(tab, state: state, in: window)
        }
        if state.focus == .after {
            await press(backTab, modifiers: .shift, state: state, in: window)
        }
        expectFocus(.before, "Native focus returns to the preceding button with the target disabled")
        await press(tab, state: state, in: window)
        expectFocus(.after, "One native Tab skips the disabled target")
        let afterActivations = state.afterActivations
        await press(space, state: state, in: window)
        require(state.afterActivations == afterActivations + 1 && state.isOn && state.writes == 1,
                "Space activates only the following native button", inconclusive: stock)

        state.isEnabled = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.targetEnvironmentEnabled == true,
                "The target must observe the restored SwiftUI environment before Space", inconclusive: true)
        expectFocus(.after, "Re-enabling the target preserves focus on the following button")
        await press(backTab, modifiers: .shift, state: state, in: window)
        expectFocus(.target, "One native Shift-Tab returns to the re-enabled target")
        await press(space, state: state, in: window)
        require(!state.isOn && state.writes == 2, "Space activates the re-enabled target once", inconclusive: stock)
    }

    private static func qualifyReenabledStock(_ state: SwitchAuditState, in window: NSWindow) async {
        let priorValue = state.isOn
        let priorWrites = state.writes
        let priorBefore = state.beforeActivations
        let priorAfter = state.afterActivations
        state.isEnabled = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.targetEnvironmentEnabled == true,
                "The stock target must observe the re-enabled SwiftUI environment", inconclusive: true)

        // Acquire an enabled starting anchor independently of how stock handled focus while disabled.
        for attempt in 1...5 where state.focus != .after {
            await press((48, "\t"), state: state, in: window)
            print("STOCK RE-ENABLED Tab \(attempt) focus=\(state.focus?.rawValue ?? "none")")
        }
        require(state.focus == .after && state.isOn == priorValue && state.writes == priorWrites
                && state.beforeActivations == priorBefore && state.afterActivations == priorAfter,
                "Native Tab must reach the following stock button without activating a control", inconclusive: true)
        await press((49, " "), state: state, in: window)
        require(state.focus == .after && state.isOn == priorValue && state.writes == priorWrites
                && state.beforeActivations == priorBefore && state.afterActivations == priorAfter + 1,
                "Native Space must activate only the following stock button once", inconclusive: true)
        await press((48, "\u{19}"), modifiers: .shift, state: state, in: window)
        require(state.focus == .target && state.isOn == priorValue && state.writes == priorWrites
                && state.beforeActivations == priorBefore && state.afterActivations == priorAfter + 1,
                "One native Shift-Tab must reach the re-enabled stock target without activating it", inconclusive: true)
        await press((49, " "), state: state, in: window)
        require(state.isOn != priorValue && state.writes == priorWrites + 1
                && state.beforeActivations == priorBefore && state.afterActivations == priorAfter + 1,
                "Native Space must toggle only the re-enabled stock target once", inconclusive: true)
    }

    private static func click(in window: NSWindow) async {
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

    private static func press(
        _ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], state: SwitchAuditState, in window: NSWindow
    ) async {
        require(NSApp.isActive && window.isKeyWindow, "Keyboard audit window lost focus", inconclusive: true)
        let timestamp = ProcessInfo.processInfo.systemUptime
        state.deliveredKeyDown = nil
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: timestamp, windowNumber: window.windowNumber, context: nil,
                characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: false, keyCode: key.0
            ) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(180))
        require(state.deliveredKeyDown.map {
            $0.keyCode == key.0 && $0.modifierFlags.contains(.shift) == modifiers.contains(.shift)
                && abs($0.timestamp - timestamp) < 0.000_001
        } == true, "The audit window did not receive the queued native key", inconclusive: true)
    }

    private static func require(_ condition: Bool, _ message: String, inconclusive: Bool = false) {
        guard condition else {
            print("\(inconclusive ? "INCONCLUSIVE" : "FAIL"): \(message)")
            exit(inconclusive ? 2 : 1)
        }
    }
}
