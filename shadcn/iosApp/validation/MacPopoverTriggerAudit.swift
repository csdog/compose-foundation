import AppKit
import SwiftUI

@MainActor
private final class TriggerAuditState: ObservableObject {
    struct Write {
        let presented: Bool
        let event: NSEvent.EventType?
    }

    @Published var presented = false
    var writes: [Write] = []
    var mouseDowns: [NSPoint] = []
    var dismissals = 0
    var siblingActivations = 0
    var triggerFocused = false
    var panelFocused = false
    var veto = false
    weak var triggerView: NSView?
    weak var siblingView: NSView?

    var binding: Binding<Bool> {
        Binding(get: { self.presented }, set: { self.accept($0) })
    }

    private func accept(_ value: Bool) {
        let event = NSApp.currentEvent
        writes.append(Write(presented: value, event: event?.type))
        print("TRACE: binding requested \(value) during type=\(event.map { Int($0.type.rawValue) } ?? -1); eventWindow=\(event?.windowNumber ?? -1) veto=\(veto) uptime=\(ProcessInfo.processInfo.systemUptime)")
        if value || !veto { presented = value }
    }
}

private struct NativeHitTarget: NSViewRepresentable {
    let remember: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = TransparentHitWitness()
        remember(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { remember(view) }
}

private final class TransparentHitWitness: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class PopoverPointerTraceApplication: NSApplication {
    private var parentNumber = 0
    private var knownPanels: Set<Int> = []
    private var nextTag = 8000
    private var dispatchedDown: Int?
    private var dequeuedWhileTracking: Set<Int> = []
    private var releaseAtDownReturn: Set<Int> = []
    private var dispatchedRelease: Set<Int> = []
    private var releasePoints: [Int: NSPoint] = [:]
    private var onTracking: (tag: Int, action: () -> Void)?

    func observeKeyWindows(parent: NSWindow) {
        parentNumber = parent.windowNumber
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowKeyChanged(_:)), name: name, object: nil)
        }
    }

    func track(_ panel: NSPanel) { knownPanels.insert(panel.windowNumber) }

    func tag() -> Int {
        nextTag += 1
        return nextTag
    }

    func whenTracking(_ tag: Int, perform action: @escaping () -> Void) {
        onTracking = (tag, action)
    }

    private func belongsToAudit(_ event: NSEvent) -> Bool {
        [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type)
            && event.windowNumber == parentNumber && event.eventNumber > 8000 && event.eventNumber <= nextTag
    }

    override func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?, inMode mode: RunLoop.Mode,
                            dequeue deqFlag: Bool) -> NSEvent? {
        if deqFlag, mode == .eventTracking, let onTracking, dispatchedDown == onTracking.tag {
            self.onTracking = nil
            onTracking.action()
        }
        let event = super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: deqFlag)
        if deqFlag, let event, belongsToAudit(event) {
            let nested = dispatchedDown == event.eventNumber
            if event.type == .leftMouseUp {
                releasePoints[event.eventNumber] = event.locationInWindow
                if nested && mode == .eventTracking { dequeuedWhileTracking.insert(event.eventNumber) }
            }
            print("TRACE: queue tag=\(event.eventNumber) type=\(event.type.rawValue) mode=\(mode.rawValue) nestedDown=\(nested) point=\(event.locationInWindow) uptime=\(ProcessInfo.processInfo.systemUptime)")
        }
        return event
    }

    override func sendEvent(_ event: NSEvent) {
        guard belongsToAudit(event) else { super.sendEvent(event); return }
        let tag = event.eventNumber
        print("TRACE: dispatch tag=\(tag) type=\(event.type.rawValue) key=\(keyWindow?.windowNumber ?? -1)")
        if event.type == .leftMouseUp {
            dispatchedRelease.insert(tag)
            releasePoints[tag] = event.locationInWindow
        }
        guard event.type == .leftMouseDown else { super.sendEvent(event); return }
        let previous = dispatchedDown
        dispatchedDown = tag
        super.sendEvent(event)
        dispatchedDown = previous
        if let currentEvent, belongsToAudit(currentEvent), currentEvent.eventNumber == tag,
           currentEvent.type == .leftMouseUp {
            releaseAtDownReturn.insert(tag)
            releasePoints[tag] = currentEvent.locationInWindow
        }
        print("TRACE: down returned tag=\(tag) currentType=\(currentEvent.map { Int($0.type.rawValue) } ?? -1) key=\(keyWindow?.windowNumber ?? -1) uptime=\(ProcessInfo.processInfo.systemUptime)")
    }

    func summarize(_ tag: Int) -> NSPoint? {
        let consumed = !dispatchedRelease.contains(tag)
            && (dequeuedWhileTracking.contains(tag) || releaseAtDownReturn.contains(tag))
        print("TRACE: release tag=\(tag) dequeuedInTracking=\(dequeuedWhileTracking.contains(tag)) currentUpAtDownReturn=\(releaseAtDownReturn.contains(tag)) dispatched=\(dispatchedRelease.contains(tag)) consumedDuringDown=\(consumed)")
        return releasePoints[tag]
    }

    @objc private func windowKeyChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window.windowNumber == parentNumber || knownPanels.contains(window.windowNumber) else { return }
        print("TRACE: key notification \(notification.name.rawValue) window=\(window.windowNumber) currentType=\(currentEvent.map { Int($0.type.rawValue) } ?? -1) key=\(keyWindow?.windowNumber ?? -1) uptime=\(ProcessInfo.processInfo.systemUptime)")
    }
}

private enum PointerScenario: String {
    case secondClick = "second-click"
    case dragOff = "drag-off"
    case veto
    case outside
    case deactivation
}

@MainActor
private final class ActivationWitness {
    var trackedInKeyParent = false
    var requestedHandoff = false
    var resignedActive = false
    var handedOffBeforeRelease = false
    var closedBeforeRelease = false
    var postedRelease = false
    private var lastActivationSample: String?

    func record(_ stage: String, tag: Int, app: NSApplication, frontmost: NSRunningApplication?, changedOnly: Bool = false) {
        let mode = RunLoop.current.currentMode?.rawValue ?? "none"
        let currentType = app.currentEvent.map { Int($0.type.rawValue) } ?? -1
        let sample = "tag=\(tag) appActive=\(app.isActive) frontmost=\(frontmost?.processIdentifier ?? -1) "
            + "frontmostActive=\(frontmost?.isActive == true) appResignObserved=\(resignedActive) "
            + "releasePosted=\(postedRelease) mode=\(mode) currentType=\(currentType)"
        guard !changedOnly || sample != lastActivationSample else { return }
        lastActivationSample = sample
        print("TRACE: activation \(stage) \(sample) uptime=\(ProcessInfo.processInfo.systemUptime)")
    }
}

@MainActor
private struct TriggerAuditFixture: View {
    @ObservedObject var state: TriggerAuditState
    let keyboard: Bool
    let stock: Bool
    let passive: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            trigger
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .background(NativeHitTarget { state.triggerView = $0 })
                .modifier(Popover(isPresented: state.binding, arrowEdge: .top, onDismiss: {
                    state.dismissals += 1
                    if !passive { focused = true }
                    print("TRACE: Popover onDismiss \(state.dismissals) uptime=\(ProcessInfo.processInfo.systemUptime)")
                }) {
                    if keyboard && !passive {
                        KeyboardAuditPanel(state: state)
                    } else {
                        Button("Panel action") {}.padding(20)
                    }
                })
            Spacer(minLength: 80)
            Button("Separate sibling") { state.siblingActivations += 1 }
                .buttonStyle(.bordered)
                .background(NativeHitTarget { state.siblingView = $0 })
        }
        .padding(.horizontal, 30)
        .frame(width: 460, height: 330)
        .shadcnTheme(Theme(preset: .nova))
    }

    @ViewBuilder private var trigger: some View {
        if stock {
            Button("Popover trigger") { state.binding.wrappedValue.toggle() }
        } else if keyboard {
            PopoverTrigger("Popover trigger", isPresented: state.binding)
        } else {
            PopoverTrigger("Popover trigger", isPresented: state.binding)
                .buttonStyle(.bordered)
                .focusable(interactions: [.edit, .activate])
        }
    }
}

@MainActor private struct KeyboardAuditPanel: View {
    @ObservedObject var state: TriggerAuditState
    @FocusState private var focused: Bool

    var body: some View {
        Button("Panel action") {}
            .padding(20)
            .focusable(interactions: [.edit, .activate])
            .focused($focused)
            .onChange(of: focused) { _, value in state.panelFocused = value }
            .onDisappear { state.panelFocused = false }
            .defaultFocus($focused, true)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                focused = true
            }
    }
}

@main @MainActor
private enum MacPopoverTriggerAudit {
    static func main() {
        let isBaseline = CommandLine.arguments.contains("--expect-early-dismissal")
        let keyboard = CommandLine.arguments.contains("--keyboard")
        let stock = CommandLine.arguments.contains("--stock-trigger")
        let passive = CommandLine.arguments.contains("--passive-focus")
        let scenarioArgument = CommandLine.arguments.drop(while: { $0 != "--pointer-scenario" }).dropFirst().first
        guard let scenario = PointerScenario(rawValue: scenarioArgument ?? "second-click") else {
            fail("Unrecognized pointer scenario \(scenarioArgument ?? "")")
        }
        require(!stock || keyboard, "Stock calibration requires the native keyboard lane")
        require(!passive || (keyboard && !isBaseline), "Passive focus requires the candidate keyboard lane")
        require(scenario == .secondClick || (!isBaseline && !keyboard),
                "Extra pointer scenarios require an isolated candidate launch")
        let app = scenario == .secondClick ? NSApplication.shared : PopoverPointerTraceApplication.shared
        if scenario != .secondClick && !(app is PopoverPointerTraceApplication) {
            fail("The audit process did not instantiate the public NSApplication tracing subclass")
        }
        let state = TriggerAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 330),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "PopoverTrigger native click audit"
        window.contentView = NSHostingView(rootView: TriggerAuditFixture(
            state: state, keyboard: keyboard, stock: stock, passive: passive
        ))
        window.center()
        app.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            if event.window === window {
                if event.type == .leftMouseDown { state.mouseDowns.append(event.locationInWindow) }
                print("TRACE: monitor tag=\(event.eventNumber) type=\(event.type.rawValue) at \(event.locationInWindow), keyWindow=\(app.keyWindow?.windowNumber ?? -1)")
            }
            return event
        }
        require(monitor != nil, "Could not observe the real AppKit input stream")

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            let ready = await wait { app.isRunning && app.isActive && window.isKeyWindow
                && state.triggerView?.window === window && state.siblingView?.window === window }
            require(ready, "The parent and both real control targets did not become ready")
            if keyboard {
                guard app.isFullKeyboardAccessEnabled else {
                    print("INCONCLUSIVE: AppKit has not enabled keyboard navigation")
                    exit(2)
                }
                print("TRACE: AppKit keyboard navigation enabled")
            }
            let trigger = target(state.triggerView, in: window, name: "trigger")
            let sibling = target(state.siblingView, in: window, name: "sibling")
            require(abs(trigger.x - sibling.x) > 80, "The sibling needs its own distinct hit region")
            let pointerTrace = app as? PopoverPointerTraceApplication
            pointerTrace?.observeKeyWindows(parent: window)

            if passive {
                await verifyPassiveKeyboard(state, window: window, app: app, trigger: trigger, stock: stock)
                exit(0)
            }

            click(trigger, in: window)
            let opened = await wait { state.presented && panel(of: window)?.isKeyWindow == true
                && (!keyboard || state.panelFocused) }
            require(opened && state.mouseDowns == [trigger] && state.writes.map(\.presented) == [true],
                    "A native click on the stock PopoverTrigger did not open exactly one key panel")
            if stock {
                await verifyEscapeAndSpace(state, window: window, app: app)
                print("PASS: stock Button receives restored native Space after Escape")
                exit(0)
            }
            guard let firstPanel = panel(of: window) else { fail("Key child panel disappeared before the second click") }
            requireOutside(trigger, and: sibling, panel: firstPanel, parent: window)
            if let pointerTrace, scenario != .secondClick {
                pointerTrace.track(firstPanel)
                await verifyPointerScenario(scenario, trigger: trigger, sibling: sibling, initialPanel: firstPanel,
                                            state: state, window: window, trace: pointerTrace)
                exit(0)
            }

            click(trigger, in: window)
            let secondClickWrote = await wait { state.writes.count >= 2 }
            await settle()
            require(secondClickWrote && state.mouseDowns == [trigger, trigger],
                    "The physically delivered second click did not reach the mounted PopoverTrigger")
            let second = Array(state.writes.dropFirst())
            if isBaseline {
                require(second.first?.presented == false && second.first?.event == .leftMouseDown,
                        "The frozen before version did not reproduce an early mouse-down dismissal")
                print("PASS: before attempts dismissal on the trigger mouse down before button release")
                exit(0)
            }

            require(second.map(\.presented) == [false] && second.first?.event == .leftMouseUp,
                    "The second trigger click must request exactly one close at native button release")
            traceState("after second click", state: state, window: window, initialPanel: firstPanel)
            require(!state.presented && state.dismissals == 1 && panel(of: window) == nil
                    && window.isKeyWindow && (keyboard || state.triggerFocused),
                    "A second click did not close the panel once and restore its parent key window")
            print("PASS: second trigger click closes exactly once on release")

            if keyboard {
                let focused = await wait { state.triggerFocused }
                require(focused, "The native trigger did not regain focus after its second click closed the panel")
                await reopenWithSpace(state, window: window, app: app, after: "second click")
                await verifyEscapeAndSpace(state, window: window, app: app)
                print("PASS: PopoverTrigger receives restored native Space after second click and Escape")
                exit(0)
            }

            if let monitor { NSEvent.removeMonitor(monitor) }
            exit(0)
        }
        app.run()
    }

    private static func verifyPointerScenario(_ scenario: PointerScenario, trigger: NSPoint, sibling: NSPoint,
                                              initialPanel: NSPanel, state: TriggerAuditState, window: NSWindow,
                                              trace: PopoverPointerTraceApplication) async {
        traceState("before \(scenario.rawValue)", state: state, window: window, initialPanel: initialPanel)
        if scenario == .deactivation {
            await verifyInterruptedPress(state, window: window, trace: trace, trigger: trigger, releaseAt: sibling)
            return
        }
        let target = scenario == .outside ? sibling : trigger
        state.veto = scenario == .veto
        let tag = click(target, in: window, releaseAt: scenario == .dragOff ? sibling : nil)
        if scenario == .outside {
            _ = await wait { !state.presented && state.dismissals == 1 }
        } else if scenario == .veto {
            _ = await wait { state.writes.count > 1 }
        }
        await settle()
        let release = trace.summarize(tag)
        traceState("after \(scenario.rawValue)", state: state, window: window, initialPanel: initialPanel)
        require(state.mouseDowns == [trigger, target], "Expected exactly two physical mouse downs for \(scenario.rawValue)")
        let samePanelKey = state.presented && state.dismissals == 0 && panel(of: window) === initialPanel
            && NSApp.keyWindow === initialPanel && initialPanel.isKeyWindow

        switch scenario {
        case .dragOff:
            guard release == sibling else {
                print("INCONCLUSIVE: AppKit did not expose the tagged drag release at the sibling point")
                exit(2)
            }
            require(state.writes.map(\.presented) == [true], "Drag-off wrote to the binding")
            require(state.siblingActivations == 0, "Drag-off activated the sibling")
            require(samePanelKey, "Drag-off must leave the same visible panel key without dismissing")
            print("PASS: drag-off cancels activation and keeps the same key panel")
        case .veto:
            require(state.writes.map(\.presented) == [true, false] && state.writes.last?.event == .leftMouseUp,
                    "A controlled veto must receive exactly one release-time close request")
            require(samePanelKey, "A veto must leave the same visible panel key without dismissing")
            print("PASS: a controlled veto rejects one trigger activation and keeps the same key panel")
        case .outside:
            require(state.writes.map(\.presented) == [true, false], "Outside mouse down must request exactly one close")
            require(!state.presented && state.dismissals == 1 && panel(of: window) == nil && window.isKeyWindow,
                    "Clicking the distinct sibling must close once and return the parent key window")
            print("PASS: distinct outside sibling click closes once")
        case .secondClick, .deactivation:
            fail("This pointer scenario must run in its separate comparison lane")
        }
    }

    private static func verifyInterruptedPress(_ state: TriggerAuditState, window: NSWindow,
                                               trace: PopoverPointerTraceApplication, trigger: NSPoint,
                                               releaseAt outside: NSPoint) async {
        let arguments = CommandLine.arguments
        guard let helperArgument = arguments.firstIndex(of: "--activation-helper-pid"),
              let pid = arguments.dropFirst(helperArgument + 1).first.flatMap(Int32.init),
              let requestArgument = arguments.firstIndex(of: "--activation-request"),
              let requestPath = arguments.dropFirst(requestArgument + 1).first else {
            print("INCONCLUSIVE: Missing the isolated activation target and request path")
            exit(2)
        }
        let request = URL(fileURLWithPath: requestPath)
        guard await wait({
            guard let target = NSRunningApplication(processIdentifier: pid) else { return false }
            return target.isFinishedLaunching && target.activationPolicy == .regular
                && target.bundleIdentifier == "com.composefoundation.popover-activation-target"
        }), let target = NSRunningApplication(processIdentifier: pid), !target.isActive else {
            print("INCONCLUSIVE: The distinct AppKit activation target did not finish launching in the background")
            exit(2)
        }
        print("TRACE: isolated activation target ready, pid=\(pid)")
        let tag = trace.tag()
        let witness = ActivationWitness()
        // Observe the actual posting mode without changing the queued observer that qualifies the result.
        let lifecycleTrace = [NSApplication.willResignActiveNotification, NSApplication.didResignActiveNotification]
            .map { name in
                NotificationCenter.default.addObserver(forName: name, object: trace, queue: nil) { _ in
                    guard Thread.isMainThread else {
                        print("TRACE: activation synchronous \(name.rawValue) off main uptime=\(ProcessInfo.processInfo.systemUptime)")
                        return
                    }
                    MainActor.assumeIsolated {
                        witness.record("synchronous \(name.rawValue)", tag: tag, app: trace,
                                       frontmost: NSWorkspace.shared.frontmostApplication)
                    }
                }
            }
        defer { lifecycleTrace.forEach { NotificationCenter.default.removeObserver($0) } }
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: trace, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if witness.trackedInKeyParent && witness.requestedHandoff && !witness.postedRelease {
                    witness.resignedActive = true
                    print("TRACE: AppKit didResignActive before balancing tagged press \(tag) uptime=\(ProcessInfo.processInfo.systemUptime)")
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let deadline = ContinuousClock.now + .seconds(3)
        let balance = Timer(timeInterval: 0.025, repeats: true) { timer in
            let activationLoss = MainActor.assumeIsolated { () -> Bool? in
                let frontmost = NSWorkspace.shared.frontmostApplication
                if witness.requestedHandoff {
                    witness.record("sample", tag: tag, app: trace, frontmost: frontmost, changedOnly: true)
                }
                let lost = witness.resignedActive && !trace.isActive
                    && frontmost?.processIdentifier == pid && frontmost?.isActive == true
                guard (lost && !state.presented) || ContinuousClock.now >= deadline else { return nil }
                return lost
            }
            guard let lost = activationLoss else { return }
            // The Foundation callback owns its non-Sendable timer.
            timer.invalidate()
            MainActor.assumeIsolated {
                witness.handedOffBeforeRelease = lost
                witness.closedBeforeRelease = lost && !state.presented && state.writes.map(\.presented) == [true, false]
                witness.postedRelease = true
                print("TRACE: balancing mouse-up for tag \(tag) after activation loss=\(lost), closed=\(witness.closedBeforeRelease), callback=\(state.dismissals), panelVisible=\(panel(of: window) != nil) uptime=\(ProcessInfo.processInfo.systemUptime)")
                postMouse(.leftMouseUp, at: outside, in: window, tag: tag)
            }
        }
        // The native button drains releases in the tracking mode. The default
        // mode also balances this process-local event if AppKit cancels tracking.
        RunLoop.main.add(balance, forMode: .eventTracking)
        RunLoop.main.add(balance, forMode: .default)
        defer { balance.invalidate() }
        trace.whenTracking(tag) {
            let down = trace.currentEvent
            witness.trackedInKeyParent = trace.isActive && trace.keyWindow === window && panel(of: window) != nil
                && state.presented
                && state.writes.map(\.presented) == [true]
                && down?.type == .leftMouseDown && down?.window === window && down?.eventNumber == tag
            if witness.trackedInKeyParent {
                print("TRACE: actual parent key window \(window.windowNumber) is tracking trigger down \(tag) uptime=\(ProcessInfo.processInfo.systemUptime)")
                trace.yieldActivation(to: target)
                do {
                    try Data().write(to: request, options: .atomic)
                    witness.requestedHandoff = true
                    print("TRACE: requested cooperative activation for target pid=\(pid) during down \(tag) uptime=\(ProcessInfo.processInfo.systemUptime)")
                } catch {
                    print("TRACE: activation request failed: \(error)")
                }
            }
        }
        postMouse(.leftMouseDown, at: trigger, in: window, tag: tag)
        let balanced = await wait { witness.postedRelease }
        await settle()
        let release = trace.summarize(tag)
        guard balanced, release == outside, witness.trackedInKeyParent, witness.handedOffBeforeRelease else {
            print("INCONCLUSIVE: Did not observe tracking in the key parent, a frontmost activation target before release, and the balanced off-target release")
            exit(2)
        }
        let closed = await wait { state.dismissals == 1 && panel(of: window) == nil }
        require(witness.closedBeforeRelease && closed && !state.presented && state.writes.map(\.presented) == [true, false]
                && state.mouseDowns == [trigger, trigger] && state.siblingActivations == 0,
                "A tracked trigger must dismiss exactly once on activation loss before the balancing release")
        print("PASS: activation loss closes the tracked Popover before the balancing release")
    }

    private static func traceState(_ phase: String, state: TriggerAuditState, window: NSWindow, initialPanel: NSPanel) {
        let writes = state.writes.map { "\($0.presented)@\($0.event.map { Int($0.rawValue) } ?? -1)" }
        print("TRACE: \(phase) presented=\(state.presented) writes=\(writes) dismissals=\(state.dismissals) siblingActivations=\(state.siblingActivations) down=\(state.mouseDowns) parent=\(window.windowNumber) key=\(NSApp.keyWindow?.windowNumber ?? -1) initialPanel=\(initialPanel.windowNumber) visiblePanel=\(panel(of: window)?.windowNumber ?? -1) panelKey=\(initialPanel.isKeyWindow) panelVisible=\(initialPanel.isVisible)")
    }

    private static func verifyPassiveKeyboard(_ state: TriggerAuditState, window: NSWindow, app: NSApplication,
                                               trigger: NSPoint, stock: Bool) async {
        var observedAway = !state.triggerFocused
        for _ in 0..<4 {
            press(48, "\t", app: app)
            await settle()
            observedAway = observedAway || !state.triggerFocused
            if observedAway && state.triggerFocused { break }
        }
        require(observedAway && state.triggerFocused && state.writes.isEmpty && window.isKeyWindow,
                "Real Tab input did not focus the unopened native trigger")
        await reopenWithSpace(state, window: window, app: app, after: "Tab", requirePanelFocus: false)
        await verifyEscapeAndSpace(state, window: window, app: app, requirePanelFocus: false)
        if stock {
            print("PASS: stock Button reopens with Space after Escape without a focus callback")
            return
        }
        let writes = state.writes.count
        let dismissals = state.dismissals
        click(trigger, in: window)
        let closed = await wait { !state.presented && state.dismissals == dismissals + 1
            && state.triggerFocused && window.isKeyWindow && panel(of: window) == nil }
        require(closed && state.writes.dropFirst(writes).map(\.presented) == [false]
                && state.writes.last?.event == .leftMouseUp,
                "The native click did not close once and passively return focus to the trigger")
        await reopenWithSpace(state, window: window, app: app, after: "second click", requirePanelFocus: false)
        print("PASS: PopoverTrigger reopens with Space after Escape and second click without a focus callback")
    }

    private static func verifyEscapeAndSpace(_ state: TriggerAuditState, window: NSWindow, app: NSApplication,
                                             requirePanelFocus: Bool = true) async {
        let dismissals = state.dismissals
        press(53, "\u{1b}", app: app)
        let escaped = await wait { !state.presented && state.dismissals == dismissals + 1
            && window.isKeyWindow && state.triggerFocused && panel(of: window) == nil }
        require(escaped, "Native Escape did not dismiss once and restore the actual trigger")
        await reopenWithSpace(state, window: window, app: app, after: "Escape", requirePanelFocus: requirePanelFocus)
    }

    private static func reopenWithSpace(_ state: TriggerAuditState, window: NSWindow,
                                        app: NSApplication, after action: String, requirePanelFocus: Bool = true) async {
        let writeCount = state.writes.count
        press(49, " ", app: app)
        let reopened = await wait { state.presented && (!requirePanelFocus || state.panelFocused)
            && panel(of: window)?.isKeyWindow == true }
        require(reopened && state.writes.dropFirst(writeCount).map(\.presented) == [true],
                "Restored native Space did not reactivate the trigger exactly once after \(action)")
        print("TRACE: restored native Space reopened the Popover after \(action)")
    }

    private static func target(_ view: NSView?, in window: NSWindow, name: String) -> NSPoint {
        guard let view, view.window === window, !view.bounds.isEmpty else { fail("No mounted \(name) hit target") }
        let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let point = NSPoint(x: center.x.rounded(), y: center.y.rounded())
        require(window.contentView?.frame.contains(point) == true, "The \(name) lies outside the parent window")
        print("TRACE: \(name) mounted at \(point), window=\(window.windowNumber)")
        return point
    }

    private static func panel(of window: NSWindow) -> NSPanel? {
        window.childWindows?.compactMap { $0 as? NSPanel }.first { $0.isVisible }
    }

    private static func requireOutside(_ trigger: NSPoint, and sibling: NSPoint, panel: NSPanel, parent: NSWindow) {
        require(!panel.frame.contains(parent.convertPoint(toScreen: trigger))
                && !panel.frame.contains(parent.convertPoint(toScreen: sibling)),
                "Physical hit targets must not be underneath the separately rendered open panel")
    }

    @discardableResult private static func click(_ point: NSPoint, in window: NSWindow, releaseAt end: NSPoint? = nil) -> Int {
        let tag = (NSApp as? PopoverPointerTraceApplication)?.tag() ?? 0
        postMouse(.leftMouseDown, at: point, in: window, tag: tag)
        if let end { postMouse(.leftMouseDragged, at: end, in: window, tag: tag) }
        postMouse(.leftMouseUp, at: end ?? point, in: window, tag: tag)
        return tag
    }

    private static func postMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, tag: Int) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: tag, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ) else { fail("Could not create AppKit mouse event \(type)") }
        if tag != 0 { print("TRACE: queued tag=\(tag) type=\(type.rawValue) point=\(point)") }
        NSApp.postEvent(event, atStart: false)
    }

    private static func press(_ code: UInt16, _ text: String, app: NSApplication) {
        guard let keyWindow = app.keyWindow else { fail("No key window for native key \(code)") }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: keyWindow.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code
            ) else { fail("Could not create AppKit key event \(code)") }
            app.postEvent(event, atStart: false)
        }
    }

    private static func wait(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    private static func settle() async { try? await Task.sleep(for: .milliseconds(450)) }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
