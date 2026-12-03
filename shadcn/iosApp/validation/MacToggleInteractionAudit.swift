import AppKit
import SwiftUI

@MainActor
private final class ToggleResult: ObservableObject {
    @Published var bookmark = false
    @Published var selection: Set<String> = []
    @Published var allowsMultiple = false
    @Published var isEnabled = true
}

private struct ToggleProbe: View {
    @ObservedObject var result: ToggleResult

    var body: some View {
        VStack(spacing: 16) {
            Shadcn.Toggle(isOn: $result.bookmark, variant: .outline) {
                Text("Bookmark")
            }
            ToggleGroup(
                [
                    Choice("Bold", value: "bold"),
                    Choice("Italic", value: "italic"),
                    Choice("Underline", value: "underline", isEnabled: false),
                ],
                selection: $result.selection,
                variant: .outline,
                allowsMultiple: result.allowsMultiple,
                allowsEmpty: false
            ) { _ in
                Rectangle().frame(width: 16, height: 16).accessibilityHidden(true)
            }
            .frame(width: 136, height: 44)
        }
        .disabled(!result.isEnabled)
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 360, height: 140)
    }
}

@main @MainActor
enum MacToggleInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = ToggleResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 140),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: ToggleProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate(ignoringOtherApps: true)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            require(window.isKeyWindow, "The audit window needs focus")

            await click(180, 100, window: window)
            require(result.bookmark, "Clicking Bookmark selects it")
            await click(180, 100, window: window)
            require(!result.bookmark, "Clicking Bookmark again clears it")

            await click(134, 40, window: window)
            require(result.selection == ["bold"], "Clicking Bold selects it")
            await click(134, 40, window: window)
            require(result.selection == ["bold"], "Required selection keeps the final item")
            await click(180, 40, window: window)
            require(result.selection == ["italic"], "Single selection replaces Bold")
            await click(224, 40, window: window)
            require(result.selection == ["italic"], "Disabled Underline leaves the binding alone")

            result.allowsMultiple = true
            try? await Task.sleep(nanoseconds: 180_000_000)
            await click(134, 40, window: window)
            require(result.selection == ["bold", "italic"], "Multiple selection keeps Italic")
            await click(180, 40, window: window)
            require(result.selection == ["bold"], "Removing Italic preserves Bold")

            result.isEnabled = false
            try? await Task.sleep(nanoseconds: 180_000_000)
            await click(180, 100, window: window)
            await click(180, 40, window: window)
            require(!result.bookmark && result.selection == ["bold"], "Disabled controls never write")
            await verifyDisabledOpacity(in: window)
            print("PASS: Nova Toggle and Toggle Group mouse selection")
            exit(0)
        }
        app.run()
    }

    private static func verifyDisabledOpacity(in window: NSWindow) async {
        let standalone = Shadcn.Toggle(isOn: .constant(false), variant: .outline) {
            Color.black.frame(width: 14, height: 14)
        }
        let group = opacityGroup(itemEnabled: true)
        let expected = await darkestPixel(of: Color.black.frame(width: 14, height: 14).opacity(0.5), in: window)
        let cases = [
            ("standalone", await darkestPixel(of: standalone, in: window),
             await darkestPixel(of: standalone.disabled(true), in: window)),
            ("whole group", await darkestPixel(of: group, in: window),
             await darkestPixel(of: group.disabled(true), in: window)),
            ("group item", await darkestPixel(of: group, in: window),
             await darkestPixel(of: opacityGroup(itemEnabled: false), in: window)),
        ]
        for (name, enabled, disabled) in cases {
            require(enabled < 0.1 && abs(disabled - expected) < 0.05,
                    "Disabled \(name) should apply one 50% fade: \(enabled) → \(disabled)")
        }
        print("PASS: Nova Toggle applies the disabled fade to standalone, grouped, and whole-group controls")
    }

    private static func opacityGroup(itemEnabled: Bool) -> some View {
        ToggleGroup(
            [Choice("Bold", value: "bold", isEnabled: itemEnabled)],
            selection: .constant(Set<String>()),
            variant: .outline
        ) { _ in
            Color.black.frame(width: 14, height: 14)
        }
    }

    private static func darkestPixel<Content: View>(of content: Content, in window: NSWindow) async -> CGFloat {
        // A ToggleGroup contains an AppKit-backed ScrollView, so sample it in a live window.
        let host = NSHostingView(rootView: content
            .shadcnTheme(Theme(preset: .nova))
            .environment(\.colorScheme, .light)
            .frame(width: 100, height: 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white))
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("The Toggle audit window must render")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        var darkest: CGFloat = 1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    darkest = min(darkest, color.redComponent)
                }
            }
        }
        return darkest
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(_ x: CGFloat, _ y: CGFloat, window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
