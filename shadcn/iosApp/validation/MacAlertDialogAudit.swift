import AppKit
import SwiftUI

@MainActor
private final class AlertDialogAuditState: ObservableObject {
    @Published var visible = false
    var cancelled = 0
    var confirmed = 0
    var backgroundClicks = 0
    var dismissals = 0
    var triggerFocused = false
}

private struct AlertDialogAuditFixture: View {
    @ObservedObject var state: AlertDialogAuditState
    @FocusState private var triggerFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button("Open") {
                state.backgroundClicks += 1
                state.visible = true
            }
            .focusable(interactions: [.edit, .activate])
            .focused($triggerFocused)
            .onChange(of: triggerFocused) { _, focused in state.triggerFocused = focused }
            .onKeyPress(keys: ["d"], phases: .down) { _ in
                state.visible = true
                return .handled
            }
            .frame(width: 100, height: 44)
            .padding(20)
        }
        .frame(width: 720, height: 400, alignment: .topLeading)
        .background(Color.white)
        .modifier(FoundationAlertDialog(
            isPresented: $state.visible, title: "Are you absolutely sure?",
            message: "This action cannot be undone. This will permanently delete your account from our servers.",
            size: .regular, onCancel: { state.cancelled += 1 }, onConfirm: { state.confirmed += 1 }
        ).onDismiss {
            state.dismissals += 1
            triggerFocused = true
        })
        .foundationTheme(FoundationTheme(preset: .nova))
        .environment(\.colorScheme, .light)
    }
}

@main @MainActor
enum MacAlertDialogAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = AlertDialogAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: AlertDialogAuditFixture(state: state))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")

            await click(x: 70, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "The trigger opens the modal")
            await click(x: 70, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "Outside clicks leave the modal open and block its trigger")

            await press("\r", code: 36, in: window)
            require(!state.visible && state.cancelled == 1 && state.confirmed == 0, "Initial Return activates Cancel")

            await waitForDismissal(1, after: "Return", state: state)
            await press("d", code: 2, in: window)
            require(state.visible, "The restored trigger receives the keyboard event and reopens the dialog")
            await press("\u{1b}", code: 53, in: window)
            require(!state.visible && state.cancelled == 2 && state.confirmed == 0, "Escape cancels exactly once")

            await waitForDismissal(2, after: "Escape", state: state)
            await press("d", code: 2, in: window)
            require(state.visible, "The dialog can reopen from the restored trigger")
            await click(x: 495, y: 139, in: window)
            require(!state.visible && state.cancelled == 2 && state.confirmed == 1, "Confirm runs exactly once")
            await waitForDismissal(3, after: "Confirmation", state: state)
            await press("d", code: 2, in: window)
            require(state.visible, "The restored trigger can reopen the dialog after confirmation")
            state.visible = false
            await waitForDismissal(4, after: "Programmatic closure", state: state)
            require(state.cancelled == 2 && state.confirmed == 1,
                    "Programmatic closure does not report cancellation or confirmation")
            print("PASS: Alert Dialog blocks outside clicks and restores focus after Return, Escape, confirmation and programmatic closure")
            await verifySurfaces(in: window)
            exit(0)
        }
        app.run()
    }

    private static func verifySurfaces(in window: NSWindow) async {
        for scheme in [ColorScheme.light, .dark] {
            let neutral = scheme == .dark ? FoundationPalette.neutralDark : .neutralLight
            var custom = neutral
            custom.card = Color(red: 0.18, green: 0.18, blue: 0.18)
            custom.muted = .red
            custom.secondary = .blue

            for (label, palette) in [("neutral", neutral), ("custom", custom)] {
                // Paint each reference outside the panel in the same AppKit render.
                let fixture = Color.white.frame(width: 720, height: 400)
                    .modifier(FoundationAlertDialog(
                        isPresented: .constant(true), title: "Surface roles",
                        message: "The body uses the card surface.", size: .regular, onConfirm: {}
                    ))
                    .overlay(alignment: .leading) {
                        HStack(spacing: 4) {
                            palette.card.frame(width: 20, height: 20)
                            palette.card.overlay(palette.muted.opacity(0.5)).frame(width: 20, height: 20)
                            palette.card.overlay(palette.secondary.opacity(0.5)).frame(width: 20, height: 20)
                        }
                        .padding(.leading, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .overlay(alignment: .topLeading) {
                        Color(red: 0, green: 1, blue: 0)
                            .frame(width: 20, height: 20)
                            .padding(12)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .foundationTheme(FoundationTheme(preset: .nova, light: palette, dark: palette))
                    .environment(\.colorScheme, scheme)
                let host = NSHostingView(rootView: fixture)
                window.contentView = host
                try? await Task.sleep(for: .milliseconds(240))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    require(false, "Could not render the Nova Alert Dialog window")
                    return
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)

                func color(x: Int, y: Int) -> NSColor? {
                    bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                }

                func near(_ actual: NSColor?, _ expected: NSColor) -> Bool {
                    guard let actual else { return false }
                    let tolerance: CGFloat = 2.0 / 255.0
                    return abs(actual.redComponent - expected.redComponent) <= tolerance
                        && abs(actual.greenComponent - expected.greenComponent) <= tolerance
                        && abs(actual.blueComponent - expected.blueComponent) <= tolerance
                }

                let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                let middle = bitmap.pixelsHigh / 2
                guard let card = color(x: Int(22 * scale), y: middle),
                      let footer = color(x: Int(46 * scale), y: middle),
                      let secondary = color(x: Int(70 * scale), y: middle) else {
                    require(false, "Could not sample the independent Nova palette swatches")
                    return
                }
                require(!near(card, footer), "\(label) \(scheme) must distinguish the body and footer swatches")
                if label == "custom" {
                    require(!near(footer, secondary), "Custom muted and secondary swatches must differ")
                }

                // The 384-point panel is centered in 720 points. Its edge strips avoid text and actions.
                let left = Int(180 * scale)
                let right = Int(540 * scale)
                func longestBand(matching expected: NSColor) -> Range<Int> {
                    var longest = 0..<0
                    var start = 0
                    for y in 0..<bitmap.pixelsHigh {
                        if near(color(x: left, y: y), expected), near(color(x: right, y: y), expected) {
                            let band = start..<(y + 1)
                            if band.count > longest.count { longest = band }
                        } else { start = y + 1 }
                    }
                    return longest
                }

                // Read the top-edge marker so the check does not assume the bitmap's row origin.
                func topMarker(at y: Int) -> Bool {
                    guard let marker = color(x: Int(22 * scale), y: y) else { return false }
                    return marker.redComponent < 0.1 && marker.greenComponent > 0.9 && marker.blueComponent < 0.1
                }

                let nearFirstEdge = topMarker(at: Int(22 * scale))
                let nearLastEdge = topMarker(at: bitmap.pixelsHigh - 1 - Int(22 * scale))
                require(nearFirstEdge != nearLastEdge, "Could not determine the bitmap's top edge")

                let bodyBand = longestBand(matching: card)
                let footerBand = longestBand(matching: footer)
                print("TRACE Nova \(label) \(scheme) body=\(card), footer=\(footer), secondary=\(secondary), rows=\(bodyBand)/\(footerBand)")
                require(bodyBand.count >= Int(12 * scale) && footerBand.count >= Int(12 * scale),
                        "The rendered Nova \(label) \(scheme) panel must contain the card body and muted footer")
                let footerBelowBody = nearFirstEdge
                    ? bodyBand.upperBound <= footerBand.lowerBound
                    : footerBand.upperBound <= bodyBand.lowerBound
                require(footerBelowBody, "The muted \(label) \(scheme) surface must be below the card body")
            }
        }
        print("PASS: Nova Alert Dialog body and footer match the current palette in light and dark")
    }

    private static func waitForDismissal(_ count: Int, after action: String, state: AlertDialogAuditState) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(1)
        while state.dismissals <= count, clock.now < deadline {
            if state.dismissals == count, state.triggerFocused { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        require(state.dismissals == count && state.triggerFocused,
                "\(action) restores trigger focus after dismissal \(count): " +
                "dismissals=\(state.dismissals), triggerFocused=\(state.triggerFocused)")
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
            try? await Task.sleep(for: .milliseconds(160))
        }
    }

    private static func press(_ key: String, code: UInt16, in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: key, charactersIgnoringModifiers: key,
                                            isARepeat: false, keyCode: code) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
