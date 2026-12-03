import AppKit
import SwiftUI

private enum FirstRestoreMode: String {
    case direct, mounted, native
}

private enum ReversalProbe: String {
    case direct = "--reversal-direct"
    case handoff = "--reversal-handoff"
}

@MainActor
private final class AlertDialogAuditState: ObservableObject {
    @Published var visible = false
    @Published var requestsFirstRestore = false
    let firstRestoreMode: FirstRestoreMode?
    var cancelled = 0
    var confirmed = 0
    var backgroundClicks = 0
    var dismissals = 0
    var triggerFocused = false
    var reduceMotion: Bool?
    var recoveredNativeResponder = false

    init(firstRestoreMode: FirstRestoreMode?) {
        self.firstRestoreMode = firstRestoreMode
    }

    func traceFocus(_ message: String) {
        guard firstRestoreMode != nil else { return }
        let window = NSApp.keyWindow
        let responder = window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        print("FOCUS \(ProcessInfo.processInfo.systemUptime) \(message), keyWindow=\(window != nil), responder=\(responder)")
    }
}

@MainActor
private struct MountedTriggerRestore: ViewModifier {
    @ObservedObject var state: AlertDialogAuditState
    @Environment(\.isEnabled) private var enabled
    let restore: @MainActor () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                state.traceFocus("trigger mounted, enabled=\(enabled)")
                restoreWhenReady()
            }
            .onChange(of: enabled) { _, value in
                state.traceFocus("trigger enabled=\(value)")
                restoreWhenReady()
            }
            .onChange(of: state.requestsFirstRestore) { _, _ in restoreWhenReady() }
    }

    private func restoreWhenReady() {
        guard enabled && state.requestsFirstRestore else { return }
        state.requestsFirstRestore = false
        state.traceFocus("enabled mounted trigger requests focus")
        restore()
    }
}

private struct AlertDialogAuditFixture: View {
    @ObservedObject var state: AlertDialogAuditState
    @FocusState private var triggerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var palette = Palette.neutralLight
        palette.muted = .blue
        palette.secondary = .red
        return ZStack(alignment: .topLeading) {
            observedTrigger
        }
        .frame(width: 720, height: 400, alignment: .topLeading)
        .background(Color.white)
        .modifier(AlertDialog(
            isPresented: $state.visible, title: "Are you absolutely sure?",
            message: "This action cannot be undone. This will permanently delete your account from our servers.",
            size: .regular, onCancel: {
                state.cancelled += 1
                state.traceFocus("Cancel action #\(state.cancelled), presented=\(state.visible)")
            }, onConfirm: { state.confirmed += 1 }
        ).onDismiss {
            state.dismissals += 1
            if state.dismissals == 1 && state.firstRestoreMode == .mounted {
                state.traceFocus("onDismiss #1 queues a request for the mounted trigger")
                state.requestsFirstRestore = true
            } else {
                if state.dismissals == 1 && state.firstRestoreMode == .native {
                    restoreWindowResponderToContent()
                }
                restoreTriggerFocus()
            }
        })
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .onAppear { state.reduceMotion = reduceMotion }
    }

    @ViewBuilder
    private var observedTrigger: some View {
        if state.firstRestoreMode != nil {
            trigger.modifier(MountedTriggerRestore(state: state, restore: restoreTriggerFocus))
        } else {
            trigger
        }
    }

    private var trigger: some View {
        Button("Open") {
            state.backgroundClicks += 1
            state.visible = true
        }
        .focusable(interactions: [.edit, .activate])
        .focused($triggerFocused)
        .onChange(of: triggerFocused) { _, focused in
            state.triggerFocused = focused
            state.traceFocus("trigger focus changed to \(focused)")
        }
        .onKeyPress(keys: ["d"], phases: .down) { _ in
            state.traceFocus("trigger received d")
            state.visible = true
            return .handled
        }
        .frame(width: 100, height: 44)
        .padding(20)
    }

    private func restoreTriggerFocus() {
        state.traceFocus("dismissal #\(state.dismissals) sets trigger focus (before=\(triggerFocused))")
        triggerFocused = true
        state.traceFocus("dismissal #\(state.dismissals) set trigger focus (after=\(triggerFocused))")
    }

    private func restoreWindowResponderToContent() {
        guard let window = NSApp.keyWindow, window.isKeyWindow,
              window.firstResponder === window,
              let contentView = window.contentView, contentView.window === window else {
            state.traceFocus("native handoff not applicable")
            return
        }
        let accepted = window.makeFirstResponder(contentView)
        state.recoveredNativeResponder = accepted && window.firstResponder != nil && window.firstResponder !== window
        state.traceFocus("native handoff acceptsContent=\(contentView.acceptsFirstResponder), accepted=\(accepted), recovered=\(state.recoveredNativeResponder)")
    }
}

@main @MainActor
enum MacAlertDialogAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let firstRestoreMode = CommandLine.arguments.dropFirst().compactMap(FirstRestoreMode.init(rawValue:)).first
        let reversalProbe = CommandLine.arguments.dropFirst().compactMap(ReversalProbe.init(rawValue:)).first
        let expectsReducedMotion = CommandLine.arguments.contains("--reduced-motion")
        require(!expectsReducedMotion || firstRestoreMode != nil,
                "The reduced-motion comparison needs a focus restore mode")
        let state = AlertDialogAuditState(firstRestoreMode: firstRestoreMode)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AlertDialogAuditFixture(state: state))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")
            if let firstRestoreMode {
                let nativeReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                state.traceFocus("mode=\(firstRestoreMode.rawValue), SwiftUI Reduce Motion=\(String(describing: state.reduceMotion)), AppKit Reduce Motion=\(nativeReduceMotion)")
                require(state.reduceMotion == expectsReducedMotion && nativeReduceMotion == expectsReducedMotion,
                        "Both SwiftUI and AppKit must report Reduce Motion=\(expectsReducedMotion)")
            }

            await click(x: 70, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "The trigger opens the modal")
            require(footerUsesMutedRole(in: host), "The Nova footer uses muted when secondary is a different color")
            await click(x: 70, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "Outside clicks leave the modal open and block its trigger")

            await press("\r", code: 36, in: window)
            require(!state.visible && state.cancelled == 1 && state.confirmed == 0, "Initial Return activates Cancel")

            if let firstRestoreMode {
                await verifyFirstRestore(firstRestoreMode, state: state, in: window)
                if expectsReducedMotion {
                    print("PASS: Alert Dialog Reduce Motion restores focus and routes keyboard reopening after Return")
                    exit(0)
                }
            } else {
                await waitForDismissal(1, after: "Return", state: state)
                await press("d", code: 2, in: window)
                require(state.visible, "The restored trigger receives the keyboard event and reopens the dialog")
            }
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
            await verifyAnimatedExit(state, in: window)
            await verifyInterruptedExit(state, in: window, probe: reversalProbe)
            exit(0)
        }
        app.run()
    }

    private static func verifyFirstRestore(_ mode: FirstRestoreMode, state: AlertDialogAuditState, in window: NSWindow) async {
        try? await Task.sleep(for: .milliseconds(250))
        require(!state.visible && state.dismissals == 1 && window.isKeyWindow,
                "The first Return must close exactly once and leave the audit window key before d")
        let mirrored = state.triggerFocused
        state.traceFocus("sending d with triggerFocused=\(mirrored)")
        await press("d", code: 2, in: window)
        print("FOCUS_RESULT mode=\(mode.rawValue) mirrored=\(mirrored) reopened=\(state.visible) dismissals=\(state.dismissals)")
        if mode == .native {
            print("NATIVE_RESPONDER_RESULT recovered=\(state.recoveredNativeResponder)")
        }
        require(mirrored && state.visible && state.dismissals == 1 && window.isKeyWindow,
                "The first dismissal must restore both FocusState and functional keyboard focus")
        if mode == .native {
            require(state.recoveredNativeResponder, "The native handoff must recover the window's responder before the focus request")
        }
    }

    private static func verifyAnimatedExit(_ state: AlertDialogAuditState, in window: NSWindow) async {
        require(state.reduceMotion == false && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                "SwiftUI and AppKit must both report normal motion for the animated exit audit")
        let dismissals = state.dismissals
        let clicks = state.backgroundClicks
        let point = NSPoint(x: 70, y: 358)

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

    private static func verifyInterruptedExit(_ state: AlertDialogAuditState, in window: NSWindow, probe: ReversalProbe?) async {
        let dismissals = state.dismissals
        let cancellations = state.cancelled
        let clock = ContinuousClock()
        let started = clock.now
        if probe != nil { state.traceFocus("reversal binds closed") }
        state.visible = false
        try? await clock.sleep(until: started + .milliseconds(50))
        var recoveredResponder = false
        if probe != nil { state.traceFocus("reversal is about to bind open") }
        if probe == .handoff, window.isKeyWindow, window.firstResponder === window,
           let content = window.contentView, content.window === window {
            recoveredResponder = window.makeFirstResponder(content)
                && window.firstResponder != nil && window.firstResponder !== window
            state.traceFocus("reversal attempted native handoff, recovered=\(recoveredResponder)")
        }
        let reopenedAt = started.duration(to: clock.now)
        print("Alert Dialog requests reopen after \(reopenedAt), dismissals=\(state.dismissals - dismissals)")
        require((.milliseconds(35)...(.milliseconds(85))).contains(reopenedAt) && state.dismissals == dismissals,
                "Reopening must occur before the interrupted dismissal callback")
        state.visible = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.visible && state.dismissals == dismissals && state.cancelled == cancellations,
                "The interrupted dismissal must not report a callback")

        var deliveries: [NSEvent.EventType] = []
        var monitor: Any?
        if probe != nil {
            state.traceFocus("reversal sends Return, presented=\(state.visible), cancellations=\(state.cancelled)")
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                if event.windowNumber == window.windowNumber && event.keyCode == 36 {
                    deliveries.append(event.type)
                    state.traceFocus("reversal native Return phase=\(event.type.rawValue), presented=\(state.visible), cancellations=\(state.cancelled)")
                }
                return event
            }
        }
        await press("\r", code: 36, in: window)
        if let monitor { NSEvent.removeMonitor(monitor) }
        let cancelled = !state.visible && state.cancelled == cancellations + 1
        if let probe {
            let delivered = deliveries == [.keyDown, .keyUp]
            print("REVERSAL_RESULT probe=\(probe.rawValue) delivered=\(delivered) cancelled=\(cancelled) recovered=\(recoveredResponder) dismissals=\(state.dismissals - dismissals)")
            require(delivered, "The originating window must receive both Return phases")
        }
        require(cancelled, "Return must cancel the reopened Alert Dialog")
        await waitForDismissal(dismissals + 1, after: "Final close", state: state)
        await press("d", code: 2, in: window)
        require(state.visible && state.dismissals == dismissals + 1,
                "The restored trigger must accept its keyboard shortcut after the single final dismissal")
        if probe == .handoff {
            require(recoveredResponder, "The reversal handoff must restore the native responder before reopening")
        }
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
