import AppKit
import SwiftUI

@MainActor
private final class ClipboardFixtureState: ObservableObject {
    @Published var code = "  let hello = \"你好 e\u{0301}\"\n\n\tprint(hello)  \n"
    @Published var isDisabled = false
}

private struct ClipboardFixtureView: View {
    @ObservedObject var state: ClipboardFixtureState

    var body: some View {
        CodeBlockCopyButton(value: state.code)
            .disabled(state.isDisabled)
            .frame(width: 240, height: 160)
    }
}

@main
struct MacCodeBlockCopyAudit {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = ClipboardFixtureState()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "Code Block Clipboard Audit"
        window.contentView = NSHostingView(rootView: ClipboardFixtureView(state: state))
        window.center()
        app.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 250_000_000)
            require(window.isKeyWindow, "The native audit window did not become key")

            let pasteboard = NSPasteboard.general
            let sentinel = "Clipboard audit sentinel"
            pasteboard.clearContents()
            require(pasteboard.setString(sentinel, forType: .string), "Could not seed the pasteboard")
            await click(window)
            require(pasteboard.string(forType: .string)?.utf8.elementsEqual(state.code.utf8) == true,
                    "Copy changed the code bytes")
            print("PASS: AppKit copy preserved Unicode and whitespace")

            let original = state.code
            state.code = original.replacingOccurrences(of: "e\u{0301}", with: "\u{00E9}")
            require(!original.utf8.elementsEqual(state.code.utf8), "The fixture must replace the UTF-8 bytes")
            try? await Task.sleep(nanoseconds: 250_000_000)
            await click(window)
            require(pasteboard.string(forType: .string)?.utf8.elementsEqual(state.code.utf8) == true,
                    "Copy did not use the replacement Unicode bytes")
            print("PASS: AppKit copied the replacement Unicode bytes")

            state.isDisabled = true
            try? await Task.sleep(nanoseconds: 250_000_000)
            pasteboard.clearContents()
            require(pasteboard.setString(sentinel, forType: .string), "Could not seed the pasteboard")
            await click(window)
            require(pasteboard.string(forType: .string) == sentinel, "A disabled button changed the pasteboard")
            print("PASS: AppKit disabled Copy preserved the pasteboard")
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func click(_ window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 120, y: 80), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) else { require(false, "Could not create a native mouse event"); return }
            NSApplication.shared.postEvent(event, atStart: false)
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
