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
            await press(125, "\u{F701}", in: window)
            await press(125, "\u{F701}", in: window)
            await press(36, "\r", in: window)
            require(state.actions == ["profile"], "Down did not skip the disabled row and cross the group: \(state.actions)")

            await press(11, "b", in: window)
            await press(34, "i", in: window)
            require(state.query == "bi", "Native text editing did not update the query binding")
            await press(36, "\r", in: window)
            require(state.actions == ["profile", "billing"], "Return did not activate the filtered result exactly once")

            state.query = "no results"
            try? await Task.sleep(for: .milliseconds(180))
            await press(36, "\r", in: window)
            require(state.actions == ["profile", "billing"], "An empty result must leave the action list unchanged")
            state.query = ""
            try? await Task.sleep(for: .milliseconds(180))
            await press(126, "\u{F700}", in: window)
            await press(36, "\r", in: window)
            require(state.actions == ["profile", "billing", "billing"], "Up did not wrap to the last enabled result")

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
            verifyEmptyStateColors()
            print("PASS: Command filters live, skips disabled rows, wraps, and activates one eligible result")
            print("PASS: Command shortcuts respect filtering and disabled states; loading preserves results and its fixed footer")
            exit(0)
        }
        app.run()
    }

    private static func verifyEmptyStateColors() {
        var palette = Palette.neutralLight
        palette.foreground = Color(red: 1, green: 0, blue: 0)
        palette.mutedForeground = Color(red: 0, green: 1, blue: 0)
        let nova = Theme(preset: .nova, light: palette)
        let legacy = Theme(light: palette)

        for (theme, expectsForeground) in [(nova, true), (legacy, false)] {
            let renderer = ImageRenderer(content: Command<String>(
                sections: [], query: .constant(""), searchPrompt: "", emptyMessage: "No results found."
            ) { _ in }
                .frame(width: 260)
                .shadcnTheme(theme)
                .environment(\.colorScheme, .light))
            renderer.scale = 2
            guard let image = renderer.cgImage else {
                require(false, "Could not render Command's empty state")
                return
            }
            let bitmap = NSBitmapImageRep(cgImage: image)
            let usesExpectedToken = (0..<bitmap.pixelsHigh).contains { y in
                (0..<bitmap.pixelsWide).contains { x in
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    let strength = expectsForeground ? pixel.redComponent - pixel.greenComponent
                                                     : pixel.greenComponent - pixel.redComponent
                    return pixel.alphaComponent > 0.9 && strength > 0.85
                }
            }
            require(usesExpectedToken, "Empty Command text must use the \(expectsForeground ? "foreground" : "muted foreground") token")
        }
        print("PASS: Nova Command empty text uses the theme foreground and legacy retains the muted foreground")
    }

    private static func press(
        _ code: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = [], in window: NSWindow
    ) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { continue }
            NSApp.sendEvent(event)
        }
        try? await Task.sleep(for: .milliseconds(120))
    }

    private static func require(_ result: Bool, _ message: String) {
        if !result {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
