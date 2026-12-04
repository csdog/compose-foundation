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
    var veto = false
    weak var triggerView: NSView?
    weak var siblingView: NSView?

    var binding: Binding<Bool> {
        Binding(get: { self.presented }, set: { self.accept($0) })
    }

    private func accept(_ value: Bool) {
        let event = NSApp.currentEvent
        writes.append(Write(presented: value, event: event?.type))
        print("TRACE: binding requested \(value) during \(String(describing: event?.type)); eventWindow=\(event?.windowNumber ?? -1) veto=\(veto)")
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

@MainActor
private struct TriggerAuditFixture: View {
    @ObservedObject var state: TriggerAuditState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            PopoverTrigger("Popover trigger", isPresented: state.binding)
                .buttonStyle(.bordered)
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .background(NativeHitTarget { state.triggerView = $0 })
                .modifier(Popover(isPresented: state.binding, arrowEdge: .top, onDismiss: {
                    state.dismissals += 1
                    focused = true
                    print("TRACE: Popover onDismiss \(state.dismissals)")
                }) {
                    Button("Panel action") {}
                        .padding(20)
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
}

@main @MainActor
private enum MacPopoverTriggerAudit {
    static func main() {
        let isBaseline = CommandLine.arguments.contains("--expect-early-dismissal")
        let app = NSApplication.shared
        let state = TriggerAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 330),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "PopoverTrigger native click audit"
        window.contentView = NSHostingView(rootView: TriggerAuditFixture(state: state))
        window.center()
        app.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            if event.window === window {
                if event.type == .leftMouseDown { state.mouseDowns.append(event.locationInWindow) }
                print("TRACE: parent mouse \(event.type) at \(event.locationInWindow), keyWindow=\(app.keyWindow?.windowNumber ?? -1)")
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
            let trigger = target(state.triggerView, in: window, name: "trigger")
            let sibling = target(state.siblingView, in: window, name: "sibling")
            require(abs(trigger.x - sibling.x) > 80, "The sibling needs its own distinct hit region")

            click(trigger, in: window)
            let opened = await wait { state.presented && panel(of: window)?.isKeyWindow == true }
            require(opened && state.mouseDowns == [trigger] && state.writes.map(\.presented) == [true],
                    "A native click on the stock PopoverTrigger did not open exactly one key panel")
            guard let firstPanel = panel(of: window) else { fail("Key child panel disappeared before the second click") }
            requireOutside(trigger, and: sibling, panel: firstPanel, parent: window)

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
            require(!state.presented && state.dismissals == 1 && panel(of: window) == nil
                    && window.isKeyWindow && state.triggerFocused,
                    "A second click did not close the panel once and restore trigger focus")
            print("PASS: second trigger click closes exactly once on release and restores focus")

            press(49, " ", app: app)
            let reopened = await wait { state.presented && panel(of: window)?.isKeyWindow == true }
            require(reopened && state.writes.map(\.presented) == [true, false, true],
                    "Native Space on the restored trigger did not reopen the panel")
            press(53, "\u{1b}", app: app)
            let escaped = await wait { !state.presented && state.dismissals == 2 && window.isKeyWindow && state.triggerFocused }
            require(escaped && state.writes.map(\.presented) == [true, false, true, false],
                    "Native Escape did not close once and restore the trigger")
            press(49, " ", app: app)
            let reopenedAfterEscape = await wait { state.presented && panel(of: window)?.isKeyWindow == true }
            require(reopenedAfterEscape && state.writes.map(\.presented) == [true, false, true, false, true],
                    "Focused native Space did not reactivate the stock trigger after Escape")
            print("PASS: Escape restores the focused trigger and native Space reopens")

            guard let finalPanel = panel(of: window) else { fail("Expected the reopened panel before drag-off") }
            requireOutside(trigger, and: sibling, panel: finalPanel, parent: window)
            click(trigger, in: window, releaseAt: sibling)
            await settle()
            require(state.mouseDowns == [trigger, trigger, trigger] && state.writes.count == 5
                    && state.presented && state.dismissals == 2 && panel(of: window) === finalPanel
                    && finalPanel.isKeyWindow && state.siblingActivations == 0,
                    "Dragging from the trigger and releasing off it should keep the same panel open without writing")
            print("PASS: drag-off cancels activation and keeps the same panel")

            state.veto = true
            click(trigger, in: window)
            let vetoed = await wait { state.writes.count >= 6 }
            await settle()
            require(vetoed && state.mouseDowns == [trigger, trigger, trigger, trigger] && state.writes.count == 6
                    && state.writes.last?.presented == false && state.writes.last?.event == .leftMouseUp
                    && state.presented && state.dismissals == 2 && panel(of: window) === finalPanel && finalPanel.isKeyWindow,
                    "A controlled veto must receive one release-time write and keep the same open panel")
            state.veto = false
            print("PASS: a controlled veto rejects one actual trigger activation")

            click(sibling, in: window)
            let dismissedOutside = await wait { !state.presented && state.dismissals == 3 && window.isKeyWindow }
            await settle()
            require(dismissedOutside && state.mouseDowns == [trigger, trigger, trigger, trigger, sibling]
                    && state.writes.map(\.presented) == [true, false, true, false, true, false, false]
                    && state.dismissals == 3 && panel(of: window) == nil,
                    "Clicking the separate sibling must dismiss once with no immediate reopen")
            if let monitor { NSEvent.removeMonitor(monitor) }
            print("PASS: after preserves release-time close, native Escape and reopen, veto, drag-off, and outside dismissal")
            exit(0)
        }
        app.run()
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

    private static func click(_ point: NSPoint, in window: NSWindow, releaseAt end: NSPoint? = nil) {
        postMouse(.leftMouseDown, at: point, in: window)
        if let end { postMouse(.leftMouseDragged, at: end, in: window) }
        postMouse(.leftMouseUp, at: end ?? point, in: window)
    }

    private static func postMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ) else { fail("Could not create AppKit mouse event \(type)") }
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
