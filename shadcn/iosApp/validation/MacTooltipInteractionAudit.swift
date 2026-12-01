import AppKit
import SwiftUI

@MainActor
private final class TooltipAuditState: ObservableObject {
    @Published var visible = false
    @Published var enabled = true
    var triggerFocused = false
    var parentEscapes = 0
}

private struct TooltipKeyboardFixture: View {
    @ObservedObject var state: TooltipAuditState
    let usesTooltip: Bool
    @FocusState private var focused: Bool

    var body: some View {
        VStack {
            let trigger = Button("Keyboard trigger") {}
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
            if usesTooltip {
                trigger.modifier(FoundationTooltip("Add to library", isPresented: $state.visible, side: .bottom))
            } else {
                trigger
            }
        }
        .onKeyPress(.escape) {
            state.parentEscapes += 1
            return .handled
        }
        .onChange(of: focused) { _, isFocused in state.triggerFocused = isFocused }
        .task { focused = true }
        .foundationTheme(FoundationTheme(preset: .nova))
        .frame(width: 200, height: 150)
    }
}

private struct TooltipAuditFixture: View {
    @ObservedObject var state: TooltipAuditState
    let interaction: FoundationTooltipInteraction

    var body: some View {
        Button("Hover") {}
            .frame(width: 64, height: 32)
            .modifier(FoundationTooltip("Add to library", presentation: $state.visible, side: .bottom,
                                        delay: 0.12, interaction: interaction))
            .disabled(!state.enabled)
            .position(x: 100, y: 56)
            .environment(\.colorScheme, .light)
            .foundationTheme(FoundationTheme(preset: .nova))
            .frame(width: 200, height: 150)
            .background(Color.white)
    }
}

private struct TooltipArrowFixture: View {
    let side: Edge
    let direction: LayoutDirection

    var body: some View {
        var palette = FoundationPalette.neutralLight
        palette.foreground = Color(red: 1, green: 0, blue: 1)
        return Color.clear.frame(width: 64, height: 32)
            .modifier(FoundationTooltip("Hint", isPresented: .constant(true), side: side))
            .position(x: 100, y: 75)
            .frame(width: 200, height: 150)
            .background(Color.white)
            .foundationTheme(FoundationTheme(preset: .nova, light: palette))
            .environment(\.colorScheme, .light)
            .environment(\.layoutDirection, direction)
    }
}

@main @MainActor
enum MacTooltipInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = TooltipAuditState()
        let interaction = FoundationTooltipInteraction()
        let binding = Binding(get: { state.visible }, set: { state.visible = $0 })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: TooltipAuditFixture(state: state, interaction: interaction))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "Expected the parent window to have focus")
            let closed = darkPixels(in: host)
            let delay: UInt64 = 120_000_000

            interaction.pointerChanged(true, presented: binding, delay: delay)
            require(!state.visible, "The hint waits for the configured pointer delay")
            interaction.pointerChanged(false, presented: binding, delay: delay)
            try? await Task.sleep(for: .milliseconds(180))
            require(!state.visible, "Moving away cancels the pending reveal")

            interaction.pointerChanged(true, presented: binding, delay: delay)
            try? await Task.sleep(for: .milliseconds(230))
            let opened = darkPixels(in: host)
            require(state.visible && opened > closed + 500,
                    "Hover presents the bubble below the trigger (visible: \(state.visible), pixels: \(closed) → \(opened))")
            require(window.isKeyWindow, "Showing the hint leaves its parent focused")

            interaction.pointerChanged(false, presented: binding, delay: delay)
            try? await Task.sleep(for: .milliseconds(100))
            require(!state.visible && darkPixels(in: host) == closed,
                    "Leaving the trigger clears the displayed hint")

            state.visible = true
            try? await Task.sleep(for: .milliseconds(100))
            require(darkPixels(in: host) > closed + 500, "The presentation binding displays the same bubble")

            interaction.longPressed(presented: binding)
            state.visible = false
            try? await Task.sleep(for: .milliseconds(180))
            state.visible = true
            try? await Task.sleep(for: .milliseconds(2000))
            require(state.visible, "An old long-press timer cannot dismiss a replacement presentation")

            state.enabled = false
            try? await Task.sleep(for: .milliseconds(100))
            require(!state.visible && darkPixels(in: host) == closed,
                    "Disabling the trigger dismisses and hides its hint")

            state.enabled = true
            window.contentView = NSHostingView(rootView: TooltipKeyboardFixture(state: state, usesTooltip: false))
            try? await Task.sleep(for: .milliseconds(400))
            require(state.triggerFocused, "The control without a tooltip must have actual focus")
            pressEscape(in: window)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.parentEscapes == 1, "The control window must receive the Escape event")
            state.parentEscapes = 0
            state.triggerFocused = false

            window.contentView = NSHostingView(rootView: TooltipKeyboardFixture(state: state, usesTooltip: true))
            try? await Task.sleep(for: .milliseconds(400))
            require(state.triggerFocused, "The tooltip's keyboard trigger must have actual focus")
            require(!state.visible, "The tooltip must start hidden")
            pressEscape(in: window)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.parentEscapes == 1, "Escape reaches the parent while the focused tooltip is hidden")

            state.visible = true
            try? await Task.sleep(for: .milliseconds(100))
            pressEscape(in: window)
            try? await Task.sleep(for: .milliseconds(100))
            require(!state.visible && state.triggerFocused && state.parentEscapes == 1,
                    "Escape dismisses the visible tooltip while keeping its trigger focused " +
                    "(visible: \(state.visible), focused: \(state.triggerFocused), parent: \(state.parentEscapes))")

            pressEscape(in: window)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.parentEscapes == 2, "Escape reaches the parent again after dismissal")
            state.visible = true
            try? await Task.sleep(for: .milliseconds(100))
            pressEscape(in: window, modifiers: .shift)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.visible, "Shift-Escape must not dismiss the tooltip")

            let otherState = TooltipAuditState()
            let otherWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                                       styleMask: [.titled, .closable], backing: .buffered, defer: false)
            otherWindow.isReleasedWhenClosed = false
            otherWindow.contentView = NSHostingView(rootView: TooltipKeyboardFixture(state: otherState, usesTooltip: false))
            otherWindow.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(200))
            require(otherWindow.isKeyWindow && otherState.triggerFocused,
                    "The second window must be key with a focused control")
            require(state.visible, "The tooltip remains visible as the second window becomes key")
            pressEscape(in: otherWindow)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.visible && otherState.parentEscapes == 1,
                    "A visible tooltip in another window must leave Escape with the key window")
            state.visible = false
            otherWindow.close()
            window.makeKeyAndOrderFront(nil)

            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                for side in [Edge.leading, .trailing] {
                    let arrow = NSHostingView(rootView: TooltipArrowFixture(side: side, direction: direction))
                    window.contentView = arrow
                    try? await Task.sleep(for: .milliseconds(100))
                    let bubbleOnLeft = (side == .leading) == (direction == .leftToRight)
                    verifyArrow(in: arrow, bubbleOnLeft: bubbleOnLeft)
                    print("Tooltip arrow passed for \(direction), \(side)")
                }
            }
            print("PASS: Tooltip preserves hover and keyboard behavior and points toward its trigger in LTR and RTL")
            exit(0)
        }
        app.run()
    }

    private static func verifyArrow(in view: NSView, bubbleOnLeft: Bool) {
        guard view.bounds.width > 0, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            require(false, "Could not capture the Tooltip arrow")
            return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let xCoordinates = bubbleOnLeft ? Array((60..<68).reversed()) : Array(132..<140)
        let columns = xCoordinates.map { x in
            (70..<80).filter { y in
                let pixel = bitmap.colorAt(x: Int((CGFloat(x) + 0.5) * scale), y: Int((CGFloat(y) + 0.5) * scale))
                guard let color = pixel?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent > 0.7 && color.blueComponent > 0.7 && color.greenComponent < 0.45
            }.count
        }
        guard let tip = columns.firstIndex(where: { $0 > 0 }) else {
            require(false, "No Tooltip was drawn on the expected side of its trigger")
            return
        }
        require(tip + 2 < columns.count && columns[tip] + 2 <= columns[tip + 2],
                "The Tooltip arrow must taper toward its trigger, measured columns \(columns)")
    }

    private static func pressEscape(in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53
            ) else { return }
            NSApplication.shared.sendEvent(event)
        }
    }

    private static func darkPixels(in view: NSView) -> Int {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var count = 0
        for y in 76..<104 {
            for x in 56..<144 {
                let pixel = bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))
                if let color = pixel?.usingColorSpace(.sRGB), color.redComponent < 0.2 { count += 1 }
            }
        }
        return count
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
