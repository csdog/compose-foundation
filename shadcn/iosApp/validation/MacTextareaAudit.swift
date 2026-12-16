import AppKit
import SwiftUI

@MainActor
private final class TextareaAuditState: ObservableObject {
    @Published var value = ""
    @Published var other = ""
    @Published var invalid = false
    @Published var disabled = false
    @Published var preset = StylePreset.nova
}

private struct TextareaAuditFixture: View {
    @ObservedObject var state: TextareaAuditState

    var body: some View {
        var light = Palette.neutralLight
        light.ring = .red
        light.foreground = .black
        light.input = Color(red: 0, green: 0, blue: 1)
        light.secondary = .green
        let theme = Theme(preset: state.preset, light: light)
        return VStack(spacing: 24) {
            Textarea("Message", text: $state.value, placeholder: "Enter a message", invalid: state.invalid)
                .disabled(state.disabled)
                .frame(width: 240, height: 80)
            TextField("Other field", text: $state.other)
                .frame(width: 180, height: 44)
        }
        .frame(width: 400, height: 260)
        .background(.white)
        .environment(\.colorScheme, .light)
        .shadcnTheme(theme)
    }
}

@main @MainActor
enum MacTextareaAudit {
    static func main() {
        let app = NSApplication.shared
        let state = TextareaAuditState()
        let host = NSHostingView(rootView: TextareaAuditFixture(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(350))
            require(window.isKeyWindow, "The audit window needs focus")
            let idle = ringPixels(in: host)

            await click(x: 130, y: 164, in: window)
            require(ringPixels(in: host) > idle + 10, "The editor must draw a focus ring")
            for (keyCode, text) in [(UInt16(4), "h"), (UInt16(36), "\r"), (UInt16(34), "i")] {
                press(keyCode, text, in: window)
                try? await Task.sleep(for: .milliseconds(120))
            }
            require(state.value == "h\ni", "Native keyboard events must update the multiline binding")

            state.preset = .vega
            try? await Task.sleep(for: .milliseconds(160))
            press(38, "j", in: window)
            try? await Task.sleep(for: .milliseconds(120))
            require(state.value == "h\nij", "Switching to Vega must retain editor focus and insertion point")

            state.preset = .nova
            try? await Task.sleep(for: .milliseconds(160))
            require(ringPixels(in: host) > idle + 10, "Switching back to Nova must show the retained focus")
            press(40, "k", in: window)
            try? await Task.sleep(for: .milliseconds(120))
            require(state.value == "h\nijk", "Switching back to Nova must retain editor focus and insertion point")
            await click(x: 200, y: 78, in: window)
            require(ringPixels(in: host) == idle, "Moving focus to another field must clear the ring")
            state.invalid = true
            try? await Task.sleep(for: .milliseconds(160))
            require(ringPixels(in: host) > idle + 10, "The invalid ring must appear without focus")
            require(state.value == "h\nijk", "Changing validation state must preserve the text")

            state.invalid = false
            state.value = "MMMMMMMM"
            try? await Task.sleep(for: .milliseconds(160))
            let enabledInk = textInk(in: host)
            state.disabled = true
            try? await Task.sleep(for: .milliseconds(160))
            let disabledInk = textInk(in: host)
            require(enabledInk < 0.15 && disabledInk > enabledInk + 0.18 && disabledInk < 0.85,
                    "Disabled editor text must stay visible and dim with its surface, ink: \(enabledInk) -> \(disabledInk)")
            require(disabledInputFill(in: host), "Disabled Nova Textarea must fill with the input token")
            await click(x: 130, y: 164, in: window)
            press(0, "a", in: window)
            try? await Task.sleep(for: .milliseconds(120))
            require(state.value == "MMMMMMMM", "A disabled editor must ignore typing")
            print("PASS: Textarea focus, theme switching, multiline editing, invalid state and disabled text and input colors")
            exit(0)
        }
        app.run()
    }

    private static func renderedBitmap(of view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private static func ringPixels(in view: NSView) -> Int {
        guard let bitmap = renderedBitmap(of: view) else { return 0 }
        let x = Int(78 * CGFloat(bitmap.pixelsWide) / view.bounds.width)
        return (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent - color.greenComponent > 0.13
        }.count
    }

    private static func disabledInputFill(in view: NSView) -> Bool {
        guard let bitmap = renderedBitmap(of: view) else { return false }
        let x = Int(300 * CGFloat(bitmap.pixelsWide) / view.bounds.width)
        let blueRows = (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.blueComponent - color.redComponent > 0.08
        }
        return CGFloat(blueRows.count) * view.bounds.height / CGFloat(bitmap.pixelsHigh) > 35
    }

    private static func textInk(in view: NSView) -> CGFloat {
        guard let bitmap = renderedBitmap(of: view) else { return 1 }
        // This strip covers the first glyphs well inside the textarea, and sits
        // left of the other field. Its fill is lighter than the entered text.
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let columns = Int(92 * scale)..<Int(108 * scale)
        return columns.flatMap { x in
            (0..<bitmap.pixelsHigh).compactMap { y in
                bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.redComponent
            }
        }.min() ?? 1
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
            try? await Task.sleep(for: .milliseconds(130))
        }
    }

    private static func press(_ keyCode: UInt16, _ text: String, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: keyCode
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
