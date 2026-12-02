import AppKit
import SwiftUI

@MainActor
private final class InputGroupResult: ObservableObject {
    @Published var query = ""
    @Published var outside = ""
    @Published var groupDisabled = false
    @Published var childrenDisabled = false
    var focused = false
    var actions = 0
}

private struct InputGroupProbe: View {
    private enum Field: Hashable { case query, outside }
    @ObservedObject var result: InputGroupResult
    @FocusState private var focus: Field?

    var body: some View {
        ZStack {
            Color.white
            FoundationInputGroup(axis: .horizontal, isFocused: focus == .query || result.groupDisabled) {
                TextField("Search", text: $result.query).textFieldStyle(.plain)
                    .focused($focus, equals: .query)
            } leading: {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
            } trailing: {
                Button { result.actions += 1 } label: {
                    Text("Clear").frame(width: 48, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
            .disabled(result.groupDisabled)
            .frame(width: 320)
            .position(x: 180, y: 72)
            TextField("Outside", text: $result.outside).textFieldStyle(.plain)
                .focused($focus, equals: .outside)
                .frame(width: 260, height: 44)
                .position(x: 180, y: 145)
        }
        .onChange(of: focus) { result.focused = $0 == .query }
        .environment(\.colorScheme, .light)
        .foundationTheme(FoundationTheme(preset: .nova))
        .frame(width: 360, height: 200)
    }
}

private struct InputGroupDisabledAppearanceProbe: View {
    @ObservedObject var result: InputGroupResult

    var body: some View {
        // Distinct colors let the audit measure each control independently.
        var groupPalette = FoundationPalette.neutralLight
        groupPalette.input = .clear
        groupPalette.primary = Color(red: 0, green: 0, blue: 1)
        var inputPalette = groupPalette
        inputPalette.card = Color(red: 1, green: 0, blue: 1)

        return FoundationInputGroup {
            FoundationInput("Editor", text: .constant(""), placeholder: "")
                .foundationTheme(FoundationTheme(light: inputPalette))
                .disabled(result.childrenDisabled)
                .frame(width: 116)
        } leading: {
            EmptyView()
        } trailing: {
            Button {} label: { Color.clear.frame(width: 44, height: 12) }
                .buttonStyle(FoundationButtonStyle(.primary, size: .regular))
                .disabled(result.childrenDisabled)
        }
        .disabled(result.groupDisabled)
        .foundationTheme(FoundationTheme(preset: .nova, light: groupPalette))
        .environment(\.colorScheme, .light)
        .frame(width: 360, height: 200)
        .background(Color.white)
    }
}

@main @MainActor
enum MacInputGroupFocusAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = InputGroupResult()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: InputGroupProbe(result: result))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")
            await click(x: 95, y: 55, in: window)
            let before = ringPixels(in: host)
            await click(x: 95, y: 128, in: window)
            require(result.focused, "Clicking the editor focuses it")
            require(ringPixels(in: host) > before + 8, "Focused editor draws a shared outer ring")
            typeLetter(in: window)
            try? await Task.sleep(for: .milliseconds(160))
            require(result.query == "h", "Native key events update the editor binding")
            await click(x: 305, y: 128, in: window)
            require(result.actions == 1, "The addon button runs independently")
            await click(x: 95, y: 55, in: window)
            require(!result.focused && ringPixels(in: host) == before, "Moving focus out clears the group ring")
            result.groupDisabled = true
            try? await Task.sleep(for: .milliseconds(150))
            require(ringPixels(in: host) == before, "A disabled group ignores a stale editor focus flag")
            await click(x: 95, y: 128, in: window)
            typeLetter(in: window)
            await click(x: 305, y: 128, in: window)
            require(!result.focused && result.query == "h" && result.actions == 1,
                    "A disabled group blocks editing and addon activation")
            await verifyDisabledAppearance(in: window, result: result)
            print("PASS: Input Group shows the editor focus ring and preserves text entry and independent addon actions")
            print("PASS: Disabling the group clears focus styling, blocks child actions, and dims the input and button once")
            exit(0)
        }
        app.run()
    }

    private static func verifyDisabledAppearance(in window: NSWindow, result: InputGroupResult) async {
        result.groupDisabled = false
        let host = NSHostingView(rootView: InputGroupDisabledAppearanceProbe(result: result))
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(150))
        let active = controlColorStrength(in: host)
        require(active.input > 0.85 && active.button > 0.85,
                "Both enabled controls must be visible (enabled: \(active))")

        result.childrenDisabled = true
        try? await Task.sleep(for: .milliseconds(150))
        let independent = controlColorStrength(in: host)
        require(independent.input < active.input - 0.15 && independent.button < active.button - 0.15,
                "Disabling the children independently must still dim each control (enabled: \(active), independent: \(independent))")

        result.childrenDisabled = false
        result.groupDisabled = true
        try? await Task.sleep(for: .milliseconds(150))
        let grouped = controlColorStrength(in: host)
        require(abs(grouped.input - independent.input) < 0.06 && abs(grouped.button - independent.button) < 0.06,
                "Group dimming must match one independent dimming pass (independent: \(independent), group: \(grouped))")

        result.groupDisabled = false
        try? await Task.sleep(for: .milliseconds(150))
        let restored = controlColorStrength(in: host)
        require(abs(restored.input - active.input) < 0.06 && abs(restored.button - active.button) < 0.06,
                "Re-enabling the group restores both control colors")
    }

    private static func controlColorStrength(in view: NSView) -> (input: CGFloat, button: CGFloat) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (0, 0) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var strength: (input: CGFloat, button: CGFloat) = (0, 0)
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let red = pixel.redComponent
                let green = pixel.greenComponent
                let blue = pixel.blueComponent
                strength.input = max(strength.input, min(red, blue) - green)
                strength.button = max(strength.button, blue - max(red, green))
            }
        }
        return strength
    }

    private static func ringPixels(in view: NSView) -> Int {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let column = Int(18 * scale)
        return (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: column, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent < 0.97 && color.alphaComponent > 0.9
        }.count
    }

    private static func typeLetter(in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "h", charactersIgnoringModifiers: "h",
                                            isARepeat: false, keyCode: 4) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(140))
        }
    }
}
