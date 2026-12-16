import AppKit
import SwiftUI

@MainActor
private final class ToggleResult: ObservableObject {
    @Published var bookmark = false
    @Published var selection: Set<String> = []
    @Published var allowsMultiple = false
    @Published var isEnabled = true
    @Published var underlineEnabled = true
    @Published var showsFirstChoice = false
    @Published var requestsOutsideFocus = false
    var outsideFocused = false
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

private struct ToggleKeyboardProbe: View {
    @ObservedObject var result: ToggleResult
    @FocusState private var outsideFocused: Bool
    let vertical: Bool
    let rightToLeft: Bool

    var body: some View {
        VStack(spacing: 12) {
            ToggleGroup((result.showsFirstChoice ? [Choice("New choice", value: "new")] : []) + [
                Choice("Bold", value: "bold"),
                Choice("Italic", value: "italic", isEnabled: false),
                Choice("Underline", value: "underline", isEnabled: result.underlineEnabled),
            ], selection: $result.selection, orientation: vertical ? .vertical : .horizontal,
               allowsMultiple: true)
                .disabled(!result.isEnabled)
            Text("After toggle group")
                .focusable()
                .focused($outsideFocused)
                .onChange(of: outsideFocused) { _, focused in result.outsideFocused = focused }
                .onChange(of: result.requestsOutsideFocus) { _, request in
                    if request { outsideFocused = true }
                }
        }
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 360, height: 210)
    }
}

@main @MainActor
enum MacToggleInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = ToggleResult()
        let keyboard = CommandLine.arguments.contains("--keyboard")
        let vertical = CommandLine.arguments.contains("--vertical")
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: keyboard ? 210 : 140),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        if keyboard {
            window.contentView = NSHostingView(rootView: ToggleKeyboardProbe(result: result, vertical: vertical,
                                                                           rightToLeft: rightToLeft))
        } else {
            window.contentView = NSHostingView(rootView: ToggleProbe(result: result))
        }
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate(ignoringOtherApps: true)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            require(window.isKeyWindow, "The audit window needs focus")

            if keyboard {
                await verifyKeyboard(result, in: window, vertical: vertical, rightToLeft: rightToLeft)
                print("PASS: Nova Toggle Group keyboard navigation, vertical=\(vertical), RTL=\(rightToLeft)")
                exit(0)
            }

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
            await click(180, 40, window: window)
            require(result.selection == ["bold", "italic"], "Clicking Italic selects it again")
            await press((49, " "), in: window)
            require(result.selection == ["bold"], "Space acts on the most recently clicked item")

            result.isEnabled = false
            try? await Task.sleep(nanoseconds: 180_000_000)
            await click(180, 100, window: window)
            await click(180, 40, window: window)
            require(!result.bookmark && result.selection == ["bold"], "Disabled controls never write")
            await verifyDisabledOpacity(in: window)
            await verifyLabelColors(in: window)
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

    private static func verifyLabelColors(in window: NSWindow) async {
        var palette = Palette.neutralLight
        palette.foreground = Color(.sRGB, red: 0.9, green: 0, blue: 0)
        palette.secondary = .black
        palette.secondaryForeground = Color(.sRGB, red: 0, green: 0.9, blue: 0)
        let theme = Theme(preset: .nova, light: palette)

        for selected in [false, true] {
            let toggle = Shadcn.Toggle(isOn: .constant(selected)) { Text("Test") }
            let group = ToggleGroup(
                [Choice("Test", value: "test")],
                selection: .constant(selected ? Set(["test"]) : Set<String>())
            )
            let samples = [
                ("Toggle", await render(toggle, theme: theme, in: window)),
                ("Toggle Group", await render(group, theme: theme, in: window)),
            ]
            for (name, bitmap) in samples {
                var hasForeground = false
                var hasSecondaryForeground = false
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if color.redComponent - color.greenComponent > 0.35 { hasForeground = true }
                        if color.greenComponent - color.redComponent > 0.35 { hasSecondaryForeground = true }
                    }
                }
                require(hasForeground == !selected && hasSecondaryForeground == selected,
                        "\(name) must use its surface's foreground when selected=\(selected)")
            }
        }
        print("PASS: Nova Toggle and Toggle Group use the foreground of their current surface")
    }

    private static func darkestPixel<Content: View>(of content: Content, in window: NSWindow) async -> CGFloat {
        let bitmap = await render(content, theme: Theme(preset: .nova), in: window)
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

    private static func render<Content: View>(_ content: Content, theme: Theme, in window: NSWindow) async -> NSBitmapImageRep {
        // A ToggleGroup contains an AppKit-backed ScrollView, so sample it in a live window.
        let host = NSHostingView(rootView: content
            .shadcnTheme(theme)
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
        return bitmap
    }

    private static func verifyKeyboard(_ result: ToggleResult, in window: NSWindow, vertical: Bool, rightToLeft: Bool) async {
        let forward: (UInt16, String) = vertical ? (125, "\u{F701}") : rightToLeft ? (123, "\u{F702}") : (124, "\u{F703}")
        let space: (UInt16, String) = (49, " ")
        result.showsFirstChoice = true
        try? await Task.sleep(for: .milliseconds(180))
        await press(space, in: window)
        require(result.selection == ["bold"], "Inserting an earlier enabled choice preserves initial focus")
        await press(space, in: window)
        result.requestsOutsideFocus = true
        try? await Task.sleep(for: .milliseconds(180))
        require(result.outsideFocused, "Programmatic blur moves focus outside the group")
        await press((48, "\u{19}"), modifiers: .shift, in: window)
        await press(space, in: window)
        require(result.selection == ["bold"], "Shift-Tab returns to the initial focus after a choice is inserted")
        await press(space, in: window)
        result.showsFirstChoice = false
        try? await Task.sleep(for: .milliseconds(180))
        await press(forward, in: window)
        require(result.selection.isEmpty, "An arrow should move focus without pressing an item")
        await press(space, in: window)
        require(result.selection == ["underline"], "The first arrow skips disabled Italic before activation")
        await press(forward, in: window)
        await press((36, "\r"), in: window)
        require(result.selection == ["bold", "underline"],
                "Focus wraps and Return presses Bold (selection: \(result.selection.sorted()), outside focus: \(result.outsideFocused))")
        await press((119, "\u{F72B}"), in: window)
        await press(space, in: window)
        require(result.selection == ["bold"], "End moves to Underline and Space releases it")
        await press((115, "\u{F729}"), in: window)
        await press(space, in: window)
        require(result.selection.isEmpty, "Home moves to Bold and Space releases it")
        sendKey(forward, in: window)
        sendKey(forward, in: window)
        await press(space, in: window)
        require(result.selection == ["bold"], "Two rapid arrows wrap before Space activates Bold")
        await press(space, in: window)
        sendKey(forward, in: window)
        await press((48, "\t"), in: window)
        require(result.outsideFocused && result.selection.isEmpty,
                "Tab leaves the group even when an arrow move is still pending")
        await press((48, "\u{19}"), modifiers: .shift, in: window)
        require(!result.outsideFocused, "Shift-Tab returns to the group")
        await press((119, "\u{F72B}"), in: window)
        result.underlineEnabled = false
        try? await Task.sleep(for: .milliseconds(180))
        await press(space, in: window)
        require(result.selection == ["bold"], "Disabling the focused item restores focus to Bold")
        await press(space, in: window)
        await press((48, "\t"), in: window)
        require(result.outsideFocused, "Tab exits the group after one tab stop")
        await press((48, "\u{19}"), modifiers: .shift, in: window)
        require(!result.outsideFocused && result.selection.isEmpty, "Shift-Tab returns without pressing an item")
        result.isEnabled = false
        try? await Task.sleep(for: .milliseconds(180))
        await press(forward, in: window)
        await press(space, in: window)
        require(result.selection.isEmpty, "A disabled group leaves the selection alone")
    }

    private static func press(_ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) async {
        sendKey(key, modifiers: modifiers, in: window)
        try? await Task.sleep(for: .milliseconds(180))
    }

    private static func sendKey(_ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: false, keyCode: key.0
            ) { NSApp.sendEvent(event) }
        }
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
