import AppKit
import CoreGraphics
import SwiftUI

@MainActor
private final class TooltipAuditState: ObservableObject {
    @Published var visible = false
    @Published var enabled = true
    var triggerFocused = false
    var parentEscapes = 0
    weak var pointerProbe: TooltipPointerProbeView?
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
                trigger.modifier(Tooltip("Add to library", isPresented: $state.visible, side: .bottom))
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
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 200, height: 150)
    }
}

private struct TooltipAuditFixture: View {
    @ObservedObject var state: TooltipAuditState
    let interaction: FoundationTooltipInteraction
    var onlyButtonDisabled = false

    var body: some View {
        Button("Hover") {}
            .disabled(onlyButtonDisabled)
            .frame(width: 64, height: 32)
            .background(TooltipPointerProbe(state: state).accessibilityHidden(true))
            .modifier(Tooltip("Add to library", presentation: $state.visible, side: .bottom,
                                        delay: 0.12, interaction: interaction))
            .disabled(!state.enabled)
            .position(x: 100, y: 56)
            .environment(\.colorScheme, .light)
            .shadcnTheme(Theme(preset: .nova))
            .frame(width: 200, height: 150)
            .background(Color.white)
    }
}

private struct TooltipPointerProbe: NSViewRepresentable {
    let state: TooltipAuditState

    func makeNSView(context: Context) -> TooltipPointerProbeView {
        let view = TooltipPointerProbeView()
        state.pointerProbe = view
        return view
    }

    func updateNSView(_ view: TooltipPointerProbeView, context: Context) {}
}

private final class TooltipPointerProbeView: NSView {
    private var pointerArea: NSTrackingArea?
    private(set) var entries = 0
    private(set) var exits = 0

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if pointerArea == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            pointerArea = area
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        entries += 1
        print("TRACE: probe enter \(entries) window=\(event.windowNumber) point=\(event.locationInWindow) time=\(event.timestamp)")
    }

    override func mouseExited(with event: NSEvent) {
        exits += 1
        print("TRACE: probe exit \(exits) window=\(event.windowNumber) point=\(event.locationInWindow) time=\(event.timestamp)")
    }
}

private struct TooltipArrowFixture: View {
    let side: Edge
    let direction: LayoutDirection
    var title = "Hint"
    var width: CGFloat = 200

    var body: some View {
        var palette = Palette.neutralLight
        palette.foreground = Color(red: 1, green: 0, blue: 1)
        return Color.clear.frame(width: 64, height: 32)
            .modifier(Tooltip(title, isPresented: .constant(true), side: side))
            .position(x: width / 2, y: 75)
            .frame(width: width, height: 150)
            .background(Color.white)
            .shadcnTheme(Theme(preset: .nova, light: palette))
            .environment(\.colorScheme, .light)
            .environment(\.layoutDirection, direction)
    }
}

@MainActor
private final class TooltipThemeProbeState: ObservableObject {
    @Published var preset: StylePreset = .vega
    var activations: [Int] = []
}

private struct TooltipThemeProbe: View {
    @ObservedObject var state: TooltipThemeProbeState
    @State private var activations = 0

    var body: some View {
        Button {
            activations += 1
            state.activations.append(activations)
        } label: {
            Text("Activate").frame(width: 100, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(Tooltip("Action hint"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: state.preset))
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
        window.acceptsMouseMovedEvents = true
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "Expected the parent window to have focus")
            await verifyNativeHover(in: window, state: state)
            let closed = darkPixels(in: host)
            let delay: UInt64 = 120_000_000

            interaction.pointerChanged(true, presented: binding, delay: delay)
            require(!state.visible, "The hint waits for the configured pointer delay")
            interaction.pointerChanged(false, presented: binding, delay: delay)
            interaction.pointerChanged(true, presented: binding, delay: delay)
            interaction.pointerChanged(false, presented: binding, delay: delay)
            try? await Task.sleep(for: .milliseconds(180))
            require(!state.visible, "Moving away cancels an original or replacement pending reveal")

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

            state.visible = false
            try? await Task.sleep(for: .milliseconds(100))
            interaction.longPressed(presented: binding)
            try? await Task.sleep(for: .milliseconds(100))
            require(!state.visible && darkPixels(in: host) > closed + 500,
                    "A long press shows a temporary bubble without changing the caller's binding")
            let timeout = ContinuousClock.now + .milliseconds(2400)
            while interaction.isLongPressVisible && ContinuousClock.now < timeout {
                try? await Task.sleep(for: .milliseconds(25))
            }
            require(!interaction.isLongPressVisible, "The touch hint's timeout clears its visibility")
            require(!state.visible, "The touch hint's timeout leaves the caller's binding unchanged")

            let redrawDeadline = ContinuousClock.now + .milliseconds(300)
            var pixels = darkPixels(in: host)
            while pixels != closed && ContinuousClock.now < redrawDeadline {
                try? await Task.sleep(for: .milliseconds(25))
                pixels = darkPixels(in: host)
            }
            require(pixels == closed, "The temporary bubble disappears after timing out (pixels: \(pixels), expected: \(closed))")

            interaction.longPressed(presented: binding)
            interaction.pointerChanged(true, presented: binding, delay: delay)
            require(state.visible && !interaction.isLongPressVisible,
                    "An already visible hint hands off to hover before its reveal delay")
            interaction.pointerChanged(false, presented: binding, delay: delay)
            require(!state.visible, "Leaving after the handoff dismisses the hover hint")

            let vetoedBinding = Binding(get: { state.visible }, set: { _ in })
            interaction.longPressed(presented: vetoedBinding)
            interaction.pointerChanged(true, presented: vetoedBinding, delay: delay)
            require(!state.visible && interaction.isLongPressVisible,
                    "A rejected hover presentation leaves the temporary hint visible")
            interaction.pointerChanged(false, presented: vetoedBinding, delay: delay)
            require(!interaction.isLongPressVisible, "Leaving cancels the remaining touch hint")

            interaction.longPressed(presented: binding)
            state.visible = true
            try? await Task.sleep(for: .milliseconds(100))
            state.visible = false
            state.visible = true
            try? await Task.sleep(for: .milliseconds(2000))
            require(state.visible && darkPixels(in: host) > closed + 500,
                    "An old long-press timer cannot dismiss a replacement presentation")

            state.enabled = false
            try? await Task.sleep(for: .milliseconds(100))
            require(!state.visible && darkPixels(in: host) == closed,
                    "Disabling the trigger dismisses and hides its hint")
            await verifyNativeHover(in: window, state: state, allowsHint: false)

            state.enabled = true
            interaction.longPressed(presented: binding)
            try? await Task.sleep(for: .milliseconds(100))
            require(interaction.isLongPressVisible, "A temporary hint must be active before removing its trigger")
            window.contentView = NSHostingView(rootView: TooltipKeyboardFixture(state: state, usesTooltip: false))
            try? await Task.sleep(for: .milliseconds(400))
            require(!interaction.isLongPressVisible && !state.visible,
                    "Removing the trigger clears the temporary hint without changing the binding")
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
            let disabledButtonState = TooltipAuditState()
            window.contentView = NSHostingView(rootView: TooltipAuditFixture(
                state: disabledButtonState, interaction: FoundationTooltipInteraction(), onlyButtonDisabled: true
            ))
            try? await Task.sleep(for: .milliseconds(250))
            await verifyNativeHover(in: window, state: disabledButtonState)
            await verifyWrapping(in: window)
            await verifyTriggerStateAcrossPresets(in: window)
            print("PASS: Tooltip verifies hover, keyboard dismissal, disabled-button hints, wrapping, and LTR/RTL placement")
            exit(0)
        }
        app.run()
    }

    private static func verifyNativeHover(
        in window: NSWindow, state: TooltipAuditState, allowsHint: Bool = true
    ) async {
        guard let probe = state.pointerProbe, probe.window === window, !probe.bounds.isEmpty,
              let content = window.contentView else {
            require(false, "The native tracking probe must be attached to the visible trigger")
            return
        }
        let trigger = probe.convert(probe.bounds, to: nil)
        let inside = CGPoint(x: trigger.midX, y: trigger.midY)
        let outside = content.convert(CGPoint(x: content.bounds.minX + 16, y: content.bounds.midY), to: nil)
        require(!trigger.contains(outside), "The native pointer test needs a point outside the trigger")
        print("TRACE: tracking trigger=\(trigger) window=\(window.windowNumber) appActive=\(NSApp.isActive) " +
              "HIDAccess=\(CGPreflightPostEventAccess())")
        movePointer(to: outside, in: window)
        try? await Task.sleep(for: .milliseconds(200))
        require(!trigger.contains(window.mouseLocationOutsideOfEventStream) && !state.visible,
                "The tooltip must be hidden while the system pointer is outside the trigger")

        let firstEntry = probe.entries
        movePointer(to: inside, in: window)
        try? await Task.sleep(for: .milliseconds(350))
        checkPointerDelivery(in: window, trigger: trigger, expectedInside: true, delivered: probe.entries > firstEntry)
        require(state.visible == allowsHint && window.isKeyWindow,
                "Pointer entry must show the hint only when the tooltip trigger is enabled")
        if !allowsHint {
            movePointer(to: outside, in: window)
            try? await Task.sleep(for: .milliseconds(180))
            return
        }

        pressEscape(in: window)
        try? await Task.sleep(for: .milliseconds(350))
        require(!state.visible && trigger.contains(window.mouseLocationOutsideOfEventStream),
                "Escape hides the hint while the system pointer remains over the trigger")

        let firstExit = probe.exits
        movePointer(to: outside, in: window)
        try? await Task.sleep(for: .milliseconds(180))
        checkPointerDelivery(in: window, trigger: trigger, expectedInside: false, delivered: probe.exits > firstExit)
        let secondEntry = probe.entries
        movePointer(to: inside, in: window)
        try? await Task.sleep(for: .milliseconds(350))
        checkPointerDelivery(in: window, trigger: trigger, expectedInside: true, delivered: probe.entries > secondEntry)
        require(state.visible, "The pointer can reveal the hint again after leaving and re-entering")
        let secondExit = probe.exits
        movePointer(to: outside, in: window)
        try? await Task.sleep(for: .milliseconds(180))
        checkPointerDelivery(in: window, trigger: trigger, expectedInside: false, delivered: probe.exits > secondExit)
        require(!state.visible, "Moving the pointer out of the trigger hides the hint")
    }

    private static func checkPointerDelivery(in window: NSWindow, trigger: CGRect, expectedInside: Bool, delivered: Bool) {
        let pointer = window.mouseLocationOutsideOfEventStream
        require(trigger.contains(pointer) == expectedInside,
                "The system pointer was at \(pointer); expected inside=\(expectedInside) for trigger \(trigger)")
        require(delivered, "AppKit did not deliver the expected tracking event (enter=\(expectedInside), pointer=\(pointer))")
    }

    private static func movePointer(to location: CGPoint, in window: NSWindow) {
        let screen = window.convertPoint(toScreen: location)
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? CGDisplayBounds(CGMainDisplayID()).height
        let position = CGPoint(x: screen.x, y: primaryTop - screen.y)
        let timestamp = ProcessInfo.processInfo.systemUptime
        if CGPreflightPostEventAccess() {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                      mouseCursorPosition: position, mouseButton: .left) else {
                require(false, "Could not create a global mouse-moved event")
                return
            }
            print("TRACE: HID mouse move screen=\(position) local=\(location) time=\(timestamp)")
            event.post(tap: .cghidEventTap)
        } else {
            require(CGWarpMouseCursorPosition(position) == .success, "Could not move the pointer on this runner")
            guard let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [], timestamp: timestamp,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ) else {
                require(false, "Could not create an AppKit mouse-moved event")
                return
            }
            print("TRACE: AppKit mouse move window=\(event.windowNumber) screen=\(position) local=\(location) time=\(event.timestamp)")
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func verifyTriggerStateAcrossPresets(in window: NSWindow) async {
        let state = TooltipThemeProbeState()
        let host = NSHostingView(rootView: TooltipThemeProbe(state: state))
        window.contentView = host
        for preset in [StylePreset.vega, .nova, .vega] {
            state.preset = preset
            try? await Task.sleep(for: .milliseconds(220))
            let center = host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: center, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
                ) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(220))
        }
        require(state.activations == [1, 2, 3], "Changing the Tooltip preset preserves the original trigger state")
    }

    private static func verifyWrapping(in window: NSWindow) async {
        let width: CGFloat = 440
        window.setContentSize(CGSize(width: width, height: 150))
        let short = NSHostingView(rootView: TooltipArrowFixture(side: .bottom, direction: .leftToRight, width: width))
        window.contentView = short
        try? await Task.sleep(for: .milliseconds(100))
        let shortBounds = bubbleBounds(in: short)
        let long = NSHostingView(rootView: TooltipArrowFixture(
            side: .bottom, direction: .leftToRight,
            title: "A tooltip with enough text to take two lines keeps every word visible on a wide window.",
            width: width
        ))
        window.contentView = long
        try? await Task.sleep(for: .milliseconds(100))
        let longBounds = bubbleBounds(in: long)
        require(!shortBounds.isNull && !longBounds.isNull && longBounds.width > shortBounds.width
                && longBounds.width <= 288 && longBounds.height >= shortBounds.height + 10,
                "A long tooltip must wrap within 288 pt (short: \(shortBounds), long: \(longBounds))")
    }

    private static func bubbleBounds(in view: NSView) -> CGRect {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .null }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var bounds = CGRect.null
        for y in 0..<Int(view.bounds.height) {
            for x in 0..<Int(view.bounds.width) where isBubblePixel(bitmap, scale: scale, x: x, y: y) {
                bounds = bounds.union(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1))
            }
        }
        return bounds
    }

    private static func isBubblePixel(_ bitmap: NSBitmapImageRep, scale: CGFloat, x: Int, y: Int) -> Bool {
        let pixel = bitmap.colorAt(x: Int((CGFloat(x) + 0.5) * scale), y: Int((CGFloat(y) + 0.5) * scale))
        guard let color = pixel?.usingColorSpace(.sRGB) else { return false }
        return color.redComponent > 0.7 && color.blueComponent > 0.7 && color.greenComponent < 0.45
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
                isBubblePixel(bitmap, scale: scale, x: x, y: y)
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
