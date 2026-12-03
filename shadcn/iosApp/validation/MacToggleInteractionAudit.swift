import AppKit
import SwiftUI

private enum ToggleAuditFocus: String, Hashable {
    case first, before, group, after
}

private struct ToggleAuditFocusKey: FocusedValueKey {
    typealias Value = ToggleAuditFocus
}

private extension FocusedValues {
    var toggleAuditFocus: ToggleAuditFocus? {
        get { self[ToggleAuditFocusKey.self] }
        set { self[ToggleAuditFocusKey.self] = newValue }
    }
}

@MainActor
private final class ToggleResult: ObservableObject {
    @Published var bookmark = false
    @Published var selection: Set<String> = []
    @Published var allowsMultiple = false
    @Published var isEnabled = true
    var outsideFocused = false
    var nativeFocus: ToggleAuditFocus?
    var calibrationActions = 0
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

@available(macOS 14, *)
private struct ToggleKeyboardProbe: View {
    @ObservedObject var result: ToggleResult
    @FocusedValue(\.toggleAuditFocus) private var nativeFocus
    @FocusState private var outsideFocused: Bool
    let vertical: Bool
    let rightToLeft: Bool
    let calibratesNativeTab: Bool

    var body: some View {
        VStack(spacing: 12) {
            if calibratesNativeTab {
                Button("Keyboard control") { result.calibrationActions += 1 }
                    .focusedValue(\.toggleAuditFocus, .first)
                Button("Before toggle group") {}
                    .focusedValue(\.toggleAuditFocus, .before)
                group.focusedValue(\.toggleAuditFocus, .group)
                Button("After toggle group") {}
                    .focusedValue(\.toggleAuditFocus, .after)
            } else {
                group
                Text("After toggle group")
                    .focusable()
                    .focused($outsideFocused)
                    .onChange(of: outsideFocused) { _, focused in result.outsideFocused = focused }
            }
        }
        .onChange(of: nativeFocus, initial: true) { _, focused in result.nativeFocus = focused }
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 360, height: calibratesNativeTab ? 300 : 210)
    }

    private var group: some View {
        ToggleGroup([
            Choice("Bold", value: "bold"),
            Choice("Italic", value: "italic", isEnabled: false),
            Choice("Underline", value: "underline"),
        ], selection: $result.selection, orientation: vertical ? .vertical : .horizontal,
           allowsMultiple: true)
            .disabled(!result.isEnabled)
    }
}

@main @MainActor
enum MacToggleInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = ToggleResult()
        let keyboard = CommandLine.arguments.contains("--keyboard")
        let calibratesNativeTab = keyboard && CommandLine.arguments.contains("--calibrate-native-tab")
        let vertical = CommandLine.arguments.contains("--vertical")
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let keyboardHeight: CGFloat = calibratesNativeTab ? 300 : 210
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: keyboard ? keyboardHeight : 140),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        if keyboard {
            guard #available(macOS 14, *) else {
                require(false, "The keyboard audit needs macOS 14 or newer")
                return
            }
            window.contentView = NSHostingView(rootView: ToggleKeyboardProbe(result: result, vertical: vertical,
                                                                           rightToLeft: rightToLeft,
                                                                           calibratesNativeTab: calibratesNativeTab))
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
                await verifyKeyboard(result, in: window, vertical: vertical, rightToLeft: rightToLeft,
                                     calibratesNativeTab: calibratesNativeTab)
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

    private static func verifyKeyboard(
        _ result: ToggleResult, in window: NSWindow, vertical: Bool, rightToLeft: Bool, calibratesNativeTab: Bool
    ) async {
        let forward: (UInt16, String) = vertical ? (125, "\u{F701}") : rightToLeft ? (123, "\u{F702}") : (124, "\u{F703}")
        let space: (UInt16, String) = (49, " ")
        func deliver(_ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = []) async {
            await press(key, modifiers: modifiers, queued: calibratesNativeTab, in: window)
        }
        if calibratesNativeTab {
            await calibrateTabOrder(result, in: window)
            await deliver((48, "\t"))
            require(await waitForFocus(.group, result: result), "One Tab from the before button must enter ToggleGroup")
        }
        await deliver(forward)
        require(result.selection.isEmpty, "An arrow should move focus without pressing an item")
        await deliver(space)
        require(result.selection == ["underline"], "The first arrow skips disabled Italic before activation")
        await deliver(forward)
        await deliver((36, "\r"))
        require(result.selection == ["bold", "underline"], "Focus wraps and Return presses Bold")
        await deliver((119, "\u{F72B}"))
        await deliver(space)
        require(result.selection == ["bold"], "End moves to Underline and Space releases it")
        await deliver((115, "\u{F729}"))
        await deliver(space)
        require(result.selection.isEmpty, "Home moves to Bold and Space releases it")
        if calibratesNativeTab {
            require(result.nativeFocus == .group, "Focus must still be in the group before exit")
        }
        await deliver((48, "\t"))
        if calibratesNativeTab {
            if !(await waitForFocus(.after, result: result)) {
                for step in 1...3 {
                    print("OBSERVED: Tab \(step) from ToggleGroup focus=\(result.nativeFocus?.rawValue ?? "none"), responder=\(String(describing: window.firstResponder))")
                    if step < 3 { await deliver((48, "\t")) }
                }
                require(false, "Tab exits the group after one tab stop")
            }
            await deliver((48, "\u{19}"), modifiers: .shift)
            require(await waitForFocus(.group, result: result), "One Shift-Tab returns to the group")
            require(result.selection.isEmpty, "Shift-Tab must not select an item")
            await deliver(space)
            require(result.selection == ["bold"], "Native Space activates the retained Bold slot after reentry")
            await deliver(space)
            require(result.selection.isEmpty, "A second Space clears Bold")
            print("PASS: Calibrated native Tab exits ToggleGroup in one step and Shift-Tab returns to the same slot")
        } else {
            require(result.outsideFocused, "Tab exits the group after one tab stop")
            await deliver((48, "\u{19}"), modifiers: .shift)
            require(!result.outsideFocused && result.selection.isEmpty, "Shift-Tab returns without pressing an item")
        }
        result.isEnabled = false
        try? await Task.sleep(for: .milliseconds(180))
        await deliver(forward)
        await deliver(space)
        require(result.selection.isEmpty, "A disabled group leaves the selection alone")
    }

    private static func calibrateTabOrder(_ result: ToggleResult, in window: NSWindow) async {
        func inconclusive(_ message: String) -> Never {
            print("INCONCLUSIVE: \(message), focus=\(result.nativeFocus?.rawValue ?? "none")")
            exit(2)
        }
        let keyboardNavigation = NSApp.isFullKeyboardAccessEnabled
        print("AppKit isFullKeyboardAccessEnabled (Keyboard navigation): \(keyboardNavigation)")
        guard keyboardNavigation else { inconclusive("AppKit does not observe Keyboard navigation enabled") }
        for _ in 0..<8 {
            if result.nativeFocus == .first { break }
            await press((48, "\t"), queued: true, in: window)
        }
        guard await waitForFocus(.first, result: result) else {
            inconclusive("Native Tab did not reach the independent SwiftUI Button")
        }
        await press((49, " "), queued: true, in: window)
        guard result.calibrationActions == 1, result.selection.isEmpty else {
            inconclusive("Native Space did not activate the independent SwiftUI Button once")
        }
        await press((48, "\t"), queued: true, in: window)
        guard await waitForFocus(.before, result: result) else {
            inconclusive("One Tab did not reach the adjacent independent SwiftUI Button")
        }
        print("CALIBRATED: Native Tab and Space activate and traverse the two independent SwiftUI buttons")
    }

    private static func waitForFocus(_ target: ToggleAuditFocus, result: ToggleResult) async -> Bool {
        for _ in 0..<30 {
            if result.nativeFocus == target { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return result.nativeFocus == target
    }

    private static func press(
        _ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], queued: Bool = false, in window: NSWindow
    ) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: false, keyCode: key.0
            ) {
                if queued {
                    NSApp.postEvent(event, atStart: false)
                } else {
                    NSApp.sendEvent(event)
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(180))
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
