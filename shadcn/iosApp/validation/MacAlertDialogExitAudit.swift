import AppKit
import SwiftUI

@MainActor
private final class AlertExitState: ObservableObject {
    @Published var isPresented = false
    @Published var preset = FoundationStylePreset.nova
    var mediaMounted = false
    var mediaMounts = 0
    var mediaRemovedAt: ContinuousClock.Instant?
    var reduceMotion: Bool?
    var backgroundActions = 0
    var backgroundKeys = 0
    var cancellations = 0
    var dismissals = 0
    var mediaMountedAtDismissal: [Bool] = []
}

private struct AlertExitFixture: View {
    @ObservedObject var state: AlertExitState
    let disableAnimations: Bool
    @FocusState private var triggerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button("Background action") { state.backgroundActions += 1 }
                .focusable(interactions: [.edit, .activate])
                .focused($triggerFocused)
                .onKeyPress(keys: ["m"], phases: .down) { _ in
                    state.backgroundKeys += 1
                    return .handled
                }
                .frame(width: 120, height: 44)
                .padding(20)
        }
        .frame(width: 500, height: 340, alignment: .topLeading)
        .background(Color.white)
        .modifier(FoundationAlertDialog(
            isPresented: $state.isPresented, title: "Confirm change", message: "Review the consequences.",
            size: .regular, onCancel: { state.cancellations += 1 }, onConfirm: {},
            media: {
                Color.purple.frame(width: 16, height: 16)
                    .onAppear {
                        state.mediaMounted = true
                        state.mediaMounts += 1
                    }
                    .onDisappear {
                        state.mediaMounted = false
                        state.mediaRemovedAt = .now
                    }
            }
        ).onDismiss {
            state.dismissals += 1
            state.mediaMountedAtDismissal.append(state.mediaMounted)
            triggerFocused = true
        })
        .foundationTheme(FoundationTheme(preset: state.preset))
        .transaction { transaction in
            if disableAnimations {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .onAppear { state.reduceMotion = reduceMotion }
    }
}

@MainActor
private final class AlertExitAuditWindow: NSWindow {
    var observePointerReceipt: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        observePointerReceipt?(event)
        super.sendEvent(event)
    }
}

@main @MainActor
enum MacAlertDialogExitAudit {
    static func main() {
        let app = NSApplication.shared
        let state = AlertExitState()
        let window = AlertExitAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let disableAnimations = CommandLine.arguments.contains("--disable-animations")
        window.contentView = NSHostingView(rootView: AlertExitFixture(state: state, disableAnimations: disableAnimations))
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(350))
            require(window.isKeyWindow, "The audit window never became key")
            let reduced = CommandLine.arguments.contains("--reduced")
            require(state.reduceMotion == reduced && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                    "SwiftUI and AppKit must both report the requested system Reduce Motion mode")
            if reduced {
                await verifyImmediateClose(state, window: window)
            } else if disableAnimations {
                await verifyCallerAnimationOverride(
                    state, window: window, synchronous: CommandLine.arguments.contains("--synchronous-pointer")
                )
            } else if CommandLine.arguments.contains("--preset") {
                await verifyPresetChange(state)
            } else if CommandLine.arguments.contains("--reopen-focus") {
                await verifyReopenedFocus(state, window: window)
            } else {
                await verifyExitPointer(state, window: window)
            }
            exit(0)
        }
        app.run()
    }

    private static func verifyExitPointer(_ state: AlertExitState, window: NSWindow) async {
        let point = NSPoint(x: 80, y: 298)
        click(point, in: window)
        try? await Task.sleep(for: .milliseconds(150))
        require(state.backgroundActions == 1, "The background control must respond before opening the dialog")
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(250))
        require(state.mediaMounted, "The Alert Dialog must be mounted before dismissal")

        var deliveries: [(phase: NSEvent.EventType, time: Duration, mounted: Bool)] = []
        let clock = ContinuousClock()
        let started = clock.now
        state.isPresented = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            if event.windowNumber == window.windowNumber && event.locationInWindow == point {
                deliveries.append((event.type, started.duration(to: clock.now), state.mediaMounted))
            }
            return event
        }
        try? await clock.sleep(until: started + .milliseconds(32))
        click(point, in: window)
        try? await clock.sleep(until: started + .milliseconds(190))
        if let monitor { NSEvent.removeMonitor(monitor) }
        print("Alert Dialog pointer deliveries: \(deliveries)")
        require(deliveries.map(\.phase) == [.leftMouseDown, .leftMouseUp] &&
                deliveries.allSatisfy { $0.mounted && (.milliseconds(20)...(.milliseconds(85))).contains($0.time) },
                "Both pointer phases must land while the departing panel is still mounted")
        require(!state.mediaMounted && state.dismissals == 1 && state.backgroundActions == 1,
                "The departing Alert Dialog must block background actions and dismiss once")
        require(state.mediaMountedAtDismissal == [false], "Dismissal must follow removal of the departing panel")
        click(point, in: window)
        try? await Task.sleep(for: .milliseconds(120))
        require(state.backgroundActions == 2, "Background input must resume after the panel is removed")
        print("PASS: Alert Dialog blocks pointer input until the panel is removed")
    }

    private static func verifyPresetChange(_ state: AlertExitState) async {
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(240))
        require(state.mediaMounted, "The Nova Alert Dialog must mount its media")
        state.preset = .rhea
        try? await Task.sleep(for: .milliseconds(180))
        require(state.isPresented && state.dismissals == 0, "Changing the open preset must keep the presentation open")
        state.isPresented = false
        try? await Task.sleep(for: .milliseconds(220))
        require(!state.mediaMounted && state.dismissals == 1, "Closing the second preset must remove media once")
        let closedMounts = state.mediaMounts
        state.preset = .nova
        try? await Task.sleep(for: .milliseconds(180))
        require(!state.mediaMounted && state.mediaMounts == closedMounts && state.dismissals == 1,
                "Returning to the closed Nova style must not mount caller media again")
        print("PASS: Alert Dialog keeps caller media unmounted when returning to a closed preset")
    }

    private static func verifyReopenedFocus(_ state: AlertExitState, window: NSWindow) async {
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(240))
        require(state.mediaMounted && state.mediaMounts == 1, "A single panel must mount initially")

        let clock = ContinuousClock()
        let started = clock.now
        state.isPresented = false
        try? await clock.sleep(until: started + .milliseconds(50))
        let reversedAt = started.duration(to: clock.now)
        print("Alert Dialog reopen after \(reversedAt), mounted=\(state.mediaMounted), dismissals=\(state.dismissals)")
        require((.milliseconds(35)...(.milliseconds(85))).contains(reversedAt) && state.mediaMounted,
                "Reopening must occur during the observed departure")
        require(state.dismissals == 0, "The trigger must not regain focus during departure")
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.isPresented && state.mediaMounted && state.mediaMounts == 1 && state.dismissals == 0,
                "Reopening must retain the panel and cancel the interrupted dismissal callback")

        press(36, "\r", in: window)
        try? await Task.sleep(for: .milliseconds(190))
        require(!state.isPresented && !state.mediaMounted && state.cancellations == 1 &&
                state.dismissals == 1 && state.mediaMountedAtDismissal == [false],
                "Return must cancel the reopened Alert Dialog and report its final removal once")
        press(46, "m", in: window)
        try? await Task.sleep(for: .milliseconds(120))
        require(state.backgroundKeys == 1, "After final dismissal the restored trigger must receive its key")
        print("PASS: Alert Dialog restores panel focus on reversal and trigger focus after final close")
    }

    private static func verifyImmediateClose(_ state: AlertExitState, window: NSWindow) async {
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.mediaMounted && state.mediaMounts == 1, "The reduced-motion dialog must open normally")
        let clock = ContinuousClock()
        let started = clock.now
        state.isPresented = false
        let deadline = started + .milliseconds(85)
        while state.mediaMounted && clock.now < deadline {
            try? await clock.sleep(for: .milliseconds(2))
        }
        guard let removed = state.mediaRemovedAt else {
            require(false, "Reduce Motion must remove the panel without waiting for the normal exit")
            return
        }
        let elapsed = started.duration(to: removed)
        require(!state.mediaMounted && elapsed < .milliseconds(85), "Reduce Motion left the departing panel active: \(elapsed)")
        click(NSPoint(x: 80, y: 298), in: window)
        try? await Task.sleep(for: .milliseconds(120))
        require(state.backgroundActions == 1 && state.dismissals == 1,
                "Reduced-motion closure must deliver one callback and immediately restore pointer input")
        print("PASS: Alert Dialog removes the panel and restores input with Reduce Motion (\(elapsed))")
    }

    private static func verifyCallerAnimationOverride(
        _ state: AlertExitState, window: AlertExitAuditWindow, synchronous: Bool
    ) async {
        let point = NSPoint(x: 80, y: 298)
        click(point, in: window, synchronousEventNumber: synchronous ? 701 : nil)
        try? await Task.sleep(for: .milliseconds(120))
        require(state.backgroundActions == 1, "Background input must work before presentation")
        state.isPresented = true
        try? await Task.sleep(for: .milliseconds(180))
        require(state.mediaMounted, "The transaction override must still present the panel")

        let clock = ContinuousClock()
        let started = clock.now
        let eventNumber = 702
        var deliveries: [(phase: NSEvent.EventType, time: Duration, mounted: Bool)] = []
        func record(_ event: NSEvent) {
            if event.windowNumber == window.windowNumber && event.locationInWindow == point &&
                (event.type == .leftMouseDown || event.type == .leftMouseUp) &&
                (!synchronous || event.eventNumber == eventNumber) {
                deliveries.append((event.type, started.duration(to: clock.now), state.mediaMounted))
            }
        }

        let monitor: Any?
        if synchronous {
            // Witness actual NSWindow delivery before AppKit's ordinary hit testing handles it.
            window.observePointerReceipt = record
            monitor = nil
        } else {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                record(event)
                return event
            }
        }
        state.isPresented = false
        try? await clock.sleep(until: started + .milliseconds(32))
        click(point, in: window, synchronousEventNumber: synchronous ? eventNumber : nil)
        try? await clock.sleep(until: started + .milliseconds(190))
        window.observePointerReceipt = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        let phases = deliveries.map { "\($0.phase.rawValue) at \($0.time), panel mounted=\($0.mounted)" }
        let removal = state.mediaRemovedAt.map { started.duration(to: $0).description } ?? "not observed"
        print("Alert Dialog transaction override \(synchronous ? "window receipts" : "pointer deliveries"): \(phases)")
        print("Alert Dialog after transaction override: media removal=\(removal), dismissals=\(state.dismissals), background actions=\(state.backgroundActions)")
        require(deliveries.map(\.phase) == [.leftMouseDown, .leftMouseUp] &&
                deliveries.allSatisfy { (.milliseconds(20)...(.milliseconds(85))).contains($0.time) },
                "Both pointer phases must be delivered before the usual animation finishes")
        require(!state.mediaMounted && state.dismissals == 1 && state.backgroundActions == 2,
                "Disabling animations via the caller transaction must restore pointer input on close")
        print("PASS: Alert Dialog restores input when the caller disables animations")
    }

    private static func press(_ code: UInt16, _ characters: String, in window: NSWindow) {
        for phase in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: phase, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
        }
    }

    private static func click(_ point: NSPoint, in window: NSWindow, synchronousEventNumber: Int? = nil) {
        for phase in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: phase, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: synchronousEventNumber ?? 0,
                clickCount: 1, pressure: phase == .leftMouseUp ? 0 : 1
            ) else {
                require(synchronousEventNumber == nil, "Could not create the synchronous AppKit event")
                continue
            }
            if synchronousEventNumber != nil {
                NSApplication.shared.sendEvent(event)
            } else {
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
}
