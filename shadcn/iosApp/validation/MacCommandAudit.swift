import AppKit
import SwiftUI

@MainActor
private final class CommandAuditState: ObservableObject {
    @Published var query = ""
    @Published var loading = false
    @Published var enabled = true
    var actions: [String] = []
}

private struct CommandAuditFixture: View {
    @ObservedObject var state: CommandAuditState

    var body: some View {
        VStack {
            Command(sections: [
                .init(id: "suggestions", title: "Suggestions", actions: [
                    .init("Calendar", value: "calendar"),
                    .init("Calculator", value: "calculator", isEnabled: false),
                ]),
                .init(id: "settings", title: "Settings", actions: [
                    .init("Profile", value: "profile"),
                ] + (1...8).map { .init("Preferences \($0)", value: "preferences-\($0)") } + [
                    .init("Billing", value: "billing"),
                ]),
            ], query: $state.query, actionAppearance: [
                "profile": .init(shortcutLabel: "⌘P", shortcut: KeyboardShortcut("p")),
                "billing": .init(shortcutLabel: "⌘B", shortcut: KeyboardShortcut("b")),
                "calculator": .init(shortcutLabel: "⌘R", shortcut: KeyboardShortcut("r")),
            ]) { state.actions.append($0) }
            .loading(state.loading ? "Loading commands" : nil)
            .footer {
                Button("Command help") { state.actions.append("help") }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
            .disabled(!state.enabled)
            .frame(width: 360)
            Spacer()
        }
        .padding(.top, 24)
        .frame(width: 480, height: 400)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct CommandScrollAuditFixture: View {
    @ObservedObject var state: CommandAuditState

    private let sections = (0..<2).map { section in
        Command<String>.Section(id: String(section), title: "Section \(section)", actions: (0..<12).map { row in
            .init("Command \(section)-\(row)", value: "\(section)-\(row)")
        })
    }

    var body: some View {
        VStack {
            Command(sections: sections, query: $state.query) { state.actions.append($0) }
                .frame(width: 360)
            Spacer()
        }
        .padding(.top, 24)
        .frame(width: 480, height: 400)
        .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
enum MacCommandAudit {
    static func main() {
        let app = NSApplication.shared
        let state = CommandAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: CommandAuditFixture(state: state))
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(350))
            require(window.isKeyWindow, "Audit window is not active")
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 240, y: 351), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) else { continue }
                app.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(250))
            require((window.firstResponder as? NSTextView)?.isFieldEditor == true, "Search did not receive native focus")
            sendKey(125, "\u{F701}", in: window)
            sendKey(125, "\u{F701}", in: window)
            await press(36, "\r", in: window)
            require(state.actions == ["profile"], "Rapid Down, Down, Return must skip the disabled row and activate Profile: \(state.actions)")

            sendKey(11, "b", in: window)
            sendKey(34, "i", in: window)
            await press(36, "\r", in: window)
            require(state.query == "bi", "Native text editing did not update the query binding")
            require(state.actions == ["profile", "billing"],
                    "Immediate Return must activate Billing exactly once, got: \(state.actions)")

            state.query = "no results"
            try? await Task.sleep(for: .milliseconds(180))
            await press(36, "\r", in: window)
            require(state.actions == ["profile", "billing"], "An empty result must leave the action list unchanged")
            state.query = ""
            try? await Task.sleep(for: .milliseconds(180))
            await press(126, "\u{F700}", in: window)
            await press(36, "\r", in: window)
            require(state.actions == ["profile", "billing", "billing"], "Up did not wrap to the last enabled result")
            print("PASS: Command filters live, skips disabled rows, wraps, and activates one eligible result")

            state.query = "Calendar"
            try? await Task.sleep(for: .milliseconds(180))
            await press(11, "b", flags: .command, in: window)
            require(state.actions.count == 3, "A filtered-out shortcut was active")

            state.query = ""
            try? await Task.sleep(for: .milliseconds(180))
            await press(11, "b", flags: .command, in: window)
            await press(15, "r", flags: .command, in: window)
            require(state.actions == ["profile", "billing", "billing", "billing"],
                    "The offscreen shortcut did not execute, or a disabled shortcut executed: \(state.actions)")

            state.loading = true
            state.query = "Profile"
            try? await Task.sleep(for: .milliseconds(180))
            await press(35, "p", flags: .command, in: window)
            require(state.actions.last == "profile", "A matching command became unavailable during loading")

            state.query = "no results"
            try? await Task.sleep(for: .milliseconds(180))
            await press(37, "l", flags: [.command, .option], in: window)
            require(state.actions.last == "help", "The footer was unavailable while loading")

            state.query = "Profile"
            state.enabled = false
            try? await Task.sleep(for: .milliseconds(180))
            await press(35, "p", flags: .command, in: window)
            require(state.actions.last == "help", "A shortcut executed while the command palette was disabled")
            await verifyScrollReset(in: window)
            print("PASS: Command shortcuts respect filtering and disabled states; loading preserves results and its fixed footer")
            exit(0)
        }
        app.run()
    }

    private static func verifyScrollReset(in window: NSWindow) async {
        let state = CommandAuditState()
        state.query = "Command"
        let view = NSHostingView(rootView: CommandScrollAuditFixture(state: state))
        window.contentView = view
        try? await Task.sleep(for: .milliseconds(150))
        guard let results = resultsScrollView(in: view) else {
            require(false, "The long Command results must be scrollable")
            return
        }
        let start = results.contentView.bounds.minY
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 240, y: 351), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 1 : 0
            ) else { continue }
            NSApp.sendEvent(event)
        }
        require((window.firstResponder as? NSTextView)?.isFieldEditor == true,
                "The long Command list search must have focus")
        await press(126, "\u{F700}", in: window)
        require(abs(results.contentView.bounds.minY - start) > 100, "Up wraps to the last result and scrolls")
        state.query = "Comman"
        try? await Task.sleep(for: .milliseconds(180))
        require(abs(results.contentView.bounds.minY - start) < 1,
                "Changing a non-empty query returns the list to its first highlighted result")
        await press(126, "\u{F700}", in: window)
        require(abs(results.contentView.bounds.minY - start) > 100, "The filtered list still supports wrapping")
        state.query = ""
        try? await Task.sleep(for: .milliseconds(180))
        guard let restored = resultsScrollView(in: view) else {
            require(false, "The cleared Command results must remain scrollable")
            return
        }
        require(abs(restored.contentView.bounds.minY - start) < 1, "Clearing the query restores the first section")
    }

    private static func resultsScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView,
           let document = scroll.documentView,
           document.bounds.height > scroll.contentView.bounds.height {
            return scroll
        }
        return view.subviews.lazy.compactMap { resultsScrollView(in: $0) }.first
    }

    private static func press(
        _ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) async {
        sendKey(code, characters, flags: flags, in: window)
        try? await Task.sleep(for: .milliseconds(120))
    }

    private static func sendKey(
        _ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { continue }
            NSApp.sendEvent(event)
        }
    }

    private static func require(_ result: Bool, _ message: String) {
        if !result {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
