import AppKit
import SwiftUI

@MainActor
private final class RadioGroupAuditState: ObservableObject {
    @Published var selection: String?
    @Published var enabled = true
    @Published var onlyCompactEnabled = false
    var acceptsSelection = true
    var attemptedSelections: [String?] = []
    var writes = 0
    var outsideFocused = false
    var groupFrame: CGRect = .zero

    func select(_ value: String?) {
        attemptedSelections.append(value)
        guard acceptsSelection else { return }
        selection = value
        writes += 1
    }
}

private struct RadioGroupAuditFixture: View {
    @ObservedObject var state: RadioGroupAuditState
    @FocusState private var outsideFocused: Bool
    let rightToLeft: Bool
    let preset: StylePreset

    private var theme: Theme {
        var palette = Palette.neutralLight
        if preset == .vega { palette.ring = Color(red: 1, green: 0, blue: 1) }
        return Theme(preset: preset, light: palette)
    }

    var body: some View {
        let descriptions = CommandLine.arguments.contains("--descriptions")
            ? ["regular": "Standard spacing", "compact": "Dense spacing"] : [:]
        VStack(alignment: .leading, spacing: 10) {
            RadioGroup([
                Choice("Regular", value: "regular", isEnabled: !state.onlyCompactEnabled),
                Choice("Restricted", value: "restricted", isEnabled: false),
                Choice("Compact", value: "compact"),
            ], selection: Binding(get: { state.selection }, set: { value in state.select(value) }),
               descriptions: descriptions)
                .disabled(!state.enabled)
                .background(GeometryReader { geometry in
                    let frame = geometry.frame(in: .named("radio-audit"))
                    Color.clear.onAppear { state.groupFrame = frame }
                        .onChange(of: frame) { _, updated in state.groupFrame = updated }
                })
            Text("After radio group")
                .focusable()
                .focused($outsideFocused)
                .onChange(of: outsideFocused) { _, focused in state.outsideFocused = focused }
        }
        .padding(24)
        .frame(width: 300, height: 230)
        .coordinateSpace(name: "radio-audit")
        .shadcnTheme(theme)
        .environment(\.colorScheme, .light)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct ProjectedRadioGroupAuditFixture: View {
    @State private var selection: String? = "regular"
    let rightToLeft: Bool
    let selectionChanged: (String?) -> Void

    var body: some View {
        RadioGroup([
            Choice("Regular", value: "regular"),
            Choice("Restricted", value: "restricted", isEnabled: false),
            Choice("Compact", value: "compact"),
            Choice("Spacious", value: "spacious"),
        ], selection: $selection)
        .onChange(of: selection) { _, value in selectionChanged(value) }
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

@main @MainActor
enum MacRadioGroupKeyboardAudit {
    static func main() {
        let app = NSApplication.shared
        let state = RadioGroupAuditState()
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let preset: StylePreset = CommandLine.arguments.contains("--vega") ? .vega : .nova
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 230),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: RadioGroupAuditFixture(
            state: state, rightToLeft: rightToLeft, preset: preset
        ))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")
            require(state.selection == nil && state.writes == 0, "Entering the group should not select a value")

            let forward: (UInt16, String) = rightToLeft ? (123, "\u{F702}") : (124, "\u{F703}")
            let space: (UInt16, String) = (49, " ")
            await press(space, in: window)
            require(state.selection == "regular" && state.writes == 1, "Space selects the first enabled option")
            let firstRing = preset == .vega ? focusRingBounds(in: window) : nil
            await press(forward, in: window)
            require(state.selection == "compact" && state.writes == 2, "Inline forward skips the disabled option")
            if preset == .vega {
                guard let firstRing, let lastRing = focusRingBounds(in: window) else {
                    require(false, "Vega draws a focus ring on both the first and last option")
                    return
                }
                require(firstRing.width <= 24 && firstRing.height <= 24 && lastRing.width <= 24 && lastRing.height <= 24,
                        "Vega confines the focus ring to one radio indicator")
                require(abs(firstRing.midY - lastRing.midY) > 44, "Vega moves the ring to the next enabled option")
            }
            await press(forward, in: window)
            require(state.selection == "regular" && state.writes == 3, "Inline forward wraps selection")
            await press((125, "\u{F701}"), in: window)
            require(state.selection == "compact" && state.writes == 4, "Down works in either layout direction")
            await press((126, "\u{F700}"), in: window)
            require(state.selection == "regular" && state.writes == 5, "Up moves to the previous enabled option")
            await press((48, "\t"), in: window)
            require(state.outsideFocused, "Tab leaves the group after one stop")
            await press((48, "\u{19}"), modifiers: .shift, in: window)
            require(!state.outsideFocused && state.writes == 5, "Reverse Tab returns without writing the binding")

            guard let content = window.contentView, !state.groupFrame.isEmpty else {
                fatalError("The radio group must have an AppKit pointer target")
            }
            let x = rightToLeft ? state.groupFrame.maxX - 20 : state.groupFrame.minX + 20
            let yFromTop = state.groupFrame.maxY - 22
            let pointInView = NSPoint(
                x: content.bounds.minX + x,
                y: content.isFlipped ? content.bounds.minY + yFromTop : content.bounds.maxY - yFromTop
            )
            let clickPoint = content.convert(pointInView, to: nil)
            await click(clickPoint, in: window)
            require(state.selection == "compact" && state.writes == 6,
                    "Compact click at \(clickPoint), flipped=\(content.isFlipped), resolved selection "
                        + "\(state.selection ?? "nil") and \(state.writes) writes")
            await press(forward, in: window)
            require(state.selection == "regular" && state.writes == 7, "An arrow after a click starts at the clicked option")
            sendKey(forward, in: window)
            await press(forward, in: window)
            require(state.selection == "regular" && state.writes == 9,
                    "Two rapid arrows selected \(state.selection ?? "nil") with \(state.writes) writes")
            sendKey(forward, in: window)
            await press((48, "\t"), in: window)
            require(state.outsideFocused && state.selection == "compact" && state.writes == 10,
                    "An immediate Tab leaves the group after the arrow changes the selection")
            await press((48, "\u{19}"), modifiers: .shift, in: window)
            require(!state.outsideFocused && state.writes == 10, "Reverse Tab returns without writing again")

            let ringBeforeRejection = preset == .vega ? focusRingBounds(in: window) : nil
            state.acceptsSelection = false
            state.attemptedSelections.removeAll()
            sendKey(forward, in: window)
            await press(forward, in: window)
            require(state.selection == "compact" && state.writes == 10, "A rejected write cannot move selection")
            require(state.attemptedSelections == ["regular", "regular"],
                    "Each arrow starts from the accepted value when the binding rejects an update")
            if preset == .vega {
                require(ringBeforeRejection != nil && focusRingBounds(in: window) == ringBeforeRejection,
                        "Rejecting a binding write leaves the ring on the selected option")
            }

            state.acceptsSelection = true
            state.onlyCompactEnabled = true
            state.selection = nil
            try? await Task.sleep(for: .milliseconds(180))
            await press(forward, in: window)
            require(state.selection == "compact" && state.writes == 11, "An arrow selects the sole enabled option")
            await press(forward, in: window)
            require(state.writes == 11, "A selected sole option is not written again")

            state.enabled = false
            try? await Task.sleep(for: .milliseconds(180))
            await press(forward, in: window)
            await press(space, in: window)
            require(state.selection == "compact" && state.writes == 11, "A disabled group does not write the binding")
            await verifyDisabledOpacity(in: window)
            await verifyRapidProjectedBinding(forward: forward, rightToLeft: rightToLeft, in: window)
            print("PASS: \(rightToLeft ? "RTL" : "LTR") Radio Group carries focus from clicks through repeated arrows and leaves with Tab")
            exit(0)
        }
        app.run()
    }

    private static func verifyRapidProjectedBinding(
        forward: (UInt16, String), rightToLeft: Bool, in window: NSWindow
    ) async {
        var selected: String?
        window.contentView = NSHostingView(rootView: ProjectedRadioGroupAuditFixture(rightToLeft: rightToLeft) {
            selected = $0
        })
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(350))
        sendKey(forward, in: window)
        await press(forward, in: window)
        require(selected == "spacious",
                "Two rapid arrows must move across two available choices through a projected State binding")
    }

    private static func focusRingBounds(in window: NSWindow) -> CGRect? {
        guard let host = window.contentView else { return nil }
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let width = host.bounds.width / CGFloat(bitmap.pixelsWide)
        let height = host.bounds.height / CGFloat(bitmap.pixelsHigh)
        var ring = CGRect.null
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      min(color.redComponent, color.blueComponent) - color.greenComponent > 0.25 else { continue }
                ring = ring.union(CGRect(x: CGFloat(x) * width, y: CGFloat(y) * height, width: width, height: height))
            }
        }
        return ring.isNull ? nil : ring
    }

    private static func verifyDisabledOpacity(in window: NSWindow) async {
        let expected = await darkestPixel(of: Color.black.frame(width: 16, height: 16).opacity(0.5), in: window)
        let enabled = await darkestPixel(of: opacityGroup(itemEnabled: true), in: window)
        let itemDisabled = await darkestPixel(of: opacityGroup(itemEnabled: false), in: window)
        let groupDisabled = await darkestPixel(of: opacityGroup(itemEnabled: true).disabled(true), in: window)
        require(enabled < 0.1, "The enabled radio row should render black ink")
        for (mode, ink) in [("item", itemDisabled), ("group", groupDisabled)] {
            require(abs(ink - expected) < 0.05,
                    "Disabled radio \(mode) must apply one 50% fade: expected \(expected), observed \(ink)")
        }
    }

    private static func opacityGroup(itemEnabled: Bool) -> some View {
        RadioGroup([Choice("Option", value: "option", isEnabled: itemEnabled)], selection: .constant("option"))
    }

    private static func darkestPixel<Content: View>(of content: Content, in window: NSWindow) async -> CGFloat {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let host = NSHostingView(rootView: content
            .shadcnTheme(Theme(preset: .nova, light: light))
            .environment(\.colorScheme, .light)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white))
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("The Radio Group audit window must render")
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

    private static func click(_ point: NSPoint, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) { NSApp.postEvent(event, atStart: false) }
        }
        try? await Task.sleep(for: .milliseconds(180))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
