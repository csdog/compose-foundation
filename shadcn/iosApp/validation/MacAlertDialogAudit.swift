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
    var triggerKeyPresses = 0
    var closeRequests = 0
    var rejectClose = false
    var reduceMotion: Bool?
}

private struct AlertDialogAuditFixture: View {
    @ObservedObject var state: AlertDialogAuditState
    let auditsVeto: Bool
    @FocusState private var triggerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var palette = Palette.neutralLight
        palette.muted = .blue
        palette.secondary = .red
        return ZStack(alignment: .topLeading) {
            Button("Open") {
                state.backgroundClicks += 1
                state.visible = true
            }
            .focusable(interactions: [.edit, .activate])
            .focused($triggerFocused)
            .onChange(of: triggerFocused) { _, focused in state.triggerFocused = focused }
            .onKeyPress(keys: ["d"], phases: .down) { _ in
                state.triggerKeyPresses += 1
                state.visible = true
                return .handled
            }
            .frame(width: 100, height: 44)
            .padding(20)
        }
        .frame(width: 720, height: 400, alignment: .topLeading)
        .background(Color.white)
        .modifier(AlertDialog(
            isPresented: presentation, title: "Are you absolutely sure?",
            message: "This action cannot be undone. This will permanently delete your account from our servers.",
            size: .regular, onCancel: { state.cancelled += 1 }, onConfirm: { state.confirmed += 1 }
        ).onDismiss {
            state.dismissals += 1
            triggerFocused = true
        })
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .onAppear { state.reduceMotion = reduceMotion }
    }

    private var presentation: Binding<Bool> {
        guard auditsVeto else { return $state.visible }
        return Binding(get: { state.visible }, set: { requested, transaction in
            if !requested {
                state.closeRequests += 1
                if state.rejectClose { return }
            }
            $state.visible.transaction(transaction).wrappedValue = requested
        })
    }
}

private struct AlertDialogMediaFixture: View {
    let preset: StylePreset

    var body: some View {
        var palette = Palette.neutralLight
        palette.muted = Color(red: 0, green: 0, blue: 1)
        palette.secondary = Color(red: 1, green: 0, blue: 0)
        return Color.white.frame(width: 720, height: 400)
            .modifier(AlertDialog(
                isPresented: .constant(true), title: "Media", message: "Media badge example",
                size: .small, onConfirm: {}
            ) { Image(systemName: "star.fill") })
            .shadcnTheme(Theme(preset: preset, light: palette))
            .environment(\.colorScheme, .light)
    }
}

@main @MainActor
enum MacAlertDialogAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = AlertDialogAuditState()
        let auditsVeto = CommandLine.arguments.contains("--veto")
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let triggerX: CGFloat = rightToLeft ? 650 : 70
        let confirmX: CGFloat = rightToLeft ? 225 : 495
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AlertDialogAuditFixture(state: state, auditsVeto: auditsVeto)
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")
            if auditsVeto {
                await verifyVeto(state, triggerX: triggerX, confirmX: confirmX, in: window)
                exit(0)
            }

            await click(x: triggerX, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "The trigger opens the modal")
            require(footerUsesMutedRole(in: host), "The Nova footer uses muted when secondary is a different color")
            await click(x: triggerX, y: 358, in: window)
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
            await click(x: confirmX, y: 139, in: window)
            require(!state.visible && state.cancelled == 2 && state.confirmed == 1, "Confirm runs exactly once")
            await waitForDismissal(3, after: "Confirmation", state: state)
            await press("d", code: 2, in: window)
            require(state.visible, "The restored trigger can reopen the dialog after confirmation")
            state.visible = false
            await waitForDismissal(4, after: "Programmatic closure", state: state)
            require(state.cancelled == 2 && state.confirmed == 1,
                    "Programmatic closure does not report cancellation or confirmation")
            print("PASS: Alert Dialog blocks outside clicks and restores focus after Return, Escape, confirmation and programmatic closure")
            await verifyAnimatedExit(state, triggerX: triggerX, in: window)
            await verifyInterruptedExit(state, in: window)
            for preset in [StylePreset.nova, .vega] {
                let media = NSHostingView(rootView: AlertDialogMediaFixture(preset: preset))
                window.contentView = media
                try? await Task.sleep(for: .milliseconds(250))
                require(mediaUsesExpectedRole(in: media, expectsMuted: preset == .nova),
                        "The \(preset) media badge did not use its expected theme role")
                print("PASS: Alert Dialog \(preset) media badge uses its expected theme role")
            }
            exit(0)
        }
        app.run()
    }

    private static func verifyVeto(
        _ state: AlertDialogAuditState, triggerX: CGFloat, confirmX: CGFloat, in window: NSWindow
    ) async {
        await click(x: triggerX, y: 358, in: window)
        require(state.visible && state.backgroundClicks == 1, "The native trigger must open the Alert Dialog")

        state.rejectClose = true
        for count in 1...2 {
            await press("\r", code: 36, in: window)
            require(state.visible && state.closeRequests == count && state.cancelled == count
                    && state.confirmed == 0 && state.dismissals == 0,
                    "Each Return must activate the focused Cancel once without dismissing")
        }

        await click(x: confirmX, y: 139, in: window)
        require(state.visible && state.closeRequests == 3 && state.cancelled == 2
                && state.confirmed == 1 && state.dismissals == 0,
                "Confirm still reports its activation when the caller rejects the close")
        await press("d", code: 2, in: window)
        await click(x: triggerX, y: 358, in: window)
        require(state.visible && state.backgroundClicks == 1 && state.triggerKeyPresses == 0
                && state.closeRequests == 3 && state.dismissals == 0,
                "A rejected close must leave the background blocked and deliver no dismissal")

        state.rejectClose = false
        await click(x: confirmX, y: 139, in: window)
        require(!state.visible && state.closeRequests == 4 && state.cancelled == 2 && state.confirmed == 2,
                "Accepting the next close must activate Confirm once and close")
        await waitForDismissal(1, after: "Accepted close", state: state)
        await press("d", code: 2, in: window)
        require(state.visible && state.triggerKeyPresses == 1 && state.dismissals == 1,
                "The restored trigger must reopen after exactly one accepted dismissal")
        print("PASS: Alert Dialog veto preserves actions and panel focus until an accepted dismissal")
    }

    private static func verifyAnimatedExit(
        _ state: AlertDialogAuditState, triggerX: CGFloat, in window: NSWindow
    ) async {
        require(state.reduceMotion == false && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                "SwiftUI and AppKit must both report normal motion for the animated exit audit")
        let dismissals = state.dismissals
        let clicks = state.backgroundClicks
        let point = NSPoint(x: triggerX, y: 358)

        state.visible = true
        try? await Task.sleep(for: .milliseconds(240))
        require(state.visible, "The Alert Dialog must open before the exit probe")

        let clock = ContinuousClock()
        let started = clock.now
        var deliveries: [(phase: NSEvent.EventType, elapsed: Duration, visible: Bool, dismissals: Int)] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            if event.windowNumber == window.windowNumber && event.locationInWindow == point {
                deliveries.append((event.type, started.duration(to: clock.now), state.visible, state.dismissals))
            }
            return event
        }
        state.visible = false
        try? await clock.sleep(until: started + .milliseconds(32))
        postMouse(.leftMouseDown, at: point, in: window)
        postMouse(.leftMouseUp, at: point, in: window)
        await waitForDismissal(dismissals + 1, after: "Animated exit", state: state)
        if let monitor { NSEvent.removeMonitor(monitor) }

        print("Alert Dialog exit pointer deliveries: \(deliveries)")
        require(deliveries.map(\.phase) == [.leftMouseDown, .leftMouseUp] && deliveries.allSatisfy {
            (.milliseconds(20)...(.milliseconds(85))).contains($0.elapsed) && !$0.visible && $0.dismissals == dismissals
        }, "Both pointer phases must arrive after closure begins and before onDismiss")
        require(!state.visible && state.backgroundClicks == clicks, "The departing Alert Dialog must block the trigger")
        await click(x: point.x, y: point.y, in: window)
        require(state.visible && state.backgroundClicks == clicks + 1 && state.dismissals == dismissals + 1,
                "Background input must resume after one dismissal")
        print("PASS: Alert Dialog blocks both pointer phases during animated exit and restores input afterward")
    }

    private static func verifyInterruptedExit(_ state: AlertDialogAuditState, in window: NSWindow) async {
        let dismissals = state.dismissals
        let cancellations = state.cancelled
        let clock = ContinuousClock()
        let started = clock.now
        state.visible = false
        try? await clock.sleep(until: started + .milliseconds(50))
        let reopenedAt = started.duration(to: clock.now)
        print("Alert Dialog requests reopen after \(reopenedAt), dismissals=\(state.dismissals - dismissals)")
        require((.milliseconds(35)...(.milliseconds(85))).contains(reopenedAt) && state.dismissals == dismissals,
                "Reopening must occur before the interrupted dismissal callback")
        state.visible = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.visible && state.dismissals == dismissals && state.cancelled == cancellations,
                "The interrupted dismissal must not report a callback")

        await press("\r", code: 36, in: window)
        require(!state.visible && state.cancelled == cancellations + 1, "Return must cancel the reopened Alert Dialog")
        await waitForDismissal(dismissals + 1, after: "Final close", state: state)
        await press("d", code: 2, in: window)
        require(state.visible && state.dismissals == dismissals + 1,
                "The restored trigger must accept its keyboard shortcut after the single final dismissal")
        print("PASS: Alert Dialog restores panel focus on reversal and trigger focus after a single final dismissal")
    }

    private static func waitForDismissal(_ count: Int, after action: String, state: AlertDialogAuditState) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(1)
        while state.dismissals <= count, clock.now < deadline {
            if state.dismissals == count && state.triggerFocused { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        require(state.dismissals == count && state.triggerFocused,
                "\(action) restores trigger focus after dismissal \(count): " +
                "dismissals=\(state.dismissals), triggerFocused=\(state.triggerFocused)")
    }

    private static func mediaUsesExpectedRole(in host: NSView, expectsMuted: Bool) -> Bool {
        guard host.bounds.width > 0, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            return false
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let expectedArea = mediaArea(in: bitmap, expectsMuted: expectsMuted)
        let otherArea = mediaArea(in: bitmap, expectsMuted: !expectsMuted)
        return expectedArea > 400 && otherArea < 100
    }

    private static func mediaArea(in bitmap: NSBitmapImageRep, expectsMuted: Bool) -> CGFloat {
        guard let image = bitmap.cgImage, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: format),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let scale = CGFloat(width) / 720
        let columns = Int(320 * scale)..<Int(400 * scale)
        let selectedChannel = expectsMuted ? 2 : 0
        let otherChannel = expectsMuted ? 0 : 2
        var matches = 0
        for y in 0..<height {
            for x in columns {
                let pixel = y * bytesPerRow + x * 4
                if bytes[pixel + 3] == 255, bytes[pixel + selectedChannel] > 204,
                   bytes[pixel + 1] < 38, bytes[pixel + otherChannel] < 38 {
                    matches += 1
                }
            }
        }
        return CGFloat(matches) / (scale * scale)
    }

    private static func footerUsesMutedRole(in host: NSView) -> Bool {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let column = Int(190 * scale)
        return (0..<bitmap.pixelsHigh).contains { y in
            guard let color = bitmap.colorAt(x: column, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.blueComponent - color.redComponent > 0.25
        }
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            postMouse(type, at: NSPoint(x: x, y: y), in: window)
            try? await Task.sleep(for: .milliseconds(160))
        }
    }

    private static func postMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        if let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ) {
            NSApplication.shared.postEvent(event, atStart: false)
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
