import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var tracesDismissOrder = false
    var reduceMotion: Bool?
    var formMounted = false
    var nativePanelAttached = false
    var events: [(name: String, time: UInt64, routing: String)] = []

    func record(_ name: String) {
        guard tracesDismissOrder else { return }
        let time = DispatchTime.now().uptimeNanoseconds
        let window = NSApp.keyWindow
        let responder = window?.firstResponder
        let responderType = responder.map { String(describing: type(of: $0)) } ?? "none"
        let fieldEditor = (responder as? NSTextView)?.isFieldEditor == true
        let contentView = responder != nil && responder === window?.contentView
        let event: String
        switch NSApp.currentEvent?.type {
        case .leftMouseDown: event = "leftMouseDown"
        case .leftMouseUp: event = "leftMouseUp"
        case .keyDown: event = "keyDown"
        case .keyUp: event = "keyUp"
        case let type?: event = "\(type.rawValue)"
        case nil: event = "none"
        }
        let routing = "firstResponder=\(responderType), contentView=\(contentView), fieldEditor=\(fieldEditor), event=\(event)"
        events.append((name, time, routing))
    }

    func printDismissOrder() {
        guard let start = events.first?.time else { return }
        for event in events {
            print("DISMISS TRACE +\(Double(event.time - start) / 1_000_000) ms \(event.name), \(event.routing)")
        }
    }
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case drawerNova = "drawer-nova"
    case drawerRhea = "drawer-rhea"
    case dialogCentered = "dialog-centered"
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    let useNova: Bool
    @FocusState private var focused: Bool

    @ViewBuilder var body: some View {
        switch kind {
        case .drawer:
            trigger.modifier(Drawer(isPresented: $state.presented, title: "Audit drawer", onDismiss: dismissed) {
                content
            })
        case .drawerNova, .drawerRhea:
            trigger.modifier(Drawer(
                isPresented: $state.presented, title: "Audit drawer", description: "A footer-close layout",
                closeTitle: "Cancel", onDismiss: dismissed
            ) {
                content
            })
            .shadcnTheme(Theme(preset: kind == .drawerNova ? .nova : .rhea))
        case .dialog:
            trigger.modifier(Dialog(isPresented: $state.presented, title: "Audit dialog", onDismiss: dismissed) {
                content
            })
        case .dialogCentered:
            trigger.modifier(Dialog(
                isPresented: centeredBinding, title: "Audit dialog", description: "A centered layout",
                presentation: .centered, onDismiss: dismissed
            ) {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
                    .background {
                        if state.tracesDismissOrder {
                            DismissOrderPanelProbe(state: state)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .onAppear {
                                    state.formMounted = true
                                    state.record("SwiftUI form appeared")
                                }
                                .onDisappear {
                                    state.formMounted = false
                                    state.record("SwiftUI form disappeared")
                                }
                        }
                    }
            })
            .shadcnTheme(useNova ? Theme(preset: .nova) : theme)
            .onAppear { state.reduceMotion = reduceMotion }
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var trigger: some View {
        VStack {
            Button("Open \(kind.rawValue)") { state.presented = true }
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in
                    state.triggerFocused = value
                    state.record("trigger focused=\(value)")
                }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.record("opener received d")
                    state.presented = true
                    return .handled
                }
            Button("Background action") { state.backgroundActivations += 1 }
            Spacer()
        }
        .frame(width: 420, height: 330)
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private var centeredBinding: Binding<Bool> {
        guard state.tracesDismissOrder else { return $state.presented }
        return Binding(get: { state.presented }, set: { value in
            state.record("binding set to \(value)")
            state.presented = value
        })
    }

    private func dismissed() {
        state.dismissals += 1
        state.record("onDismiss #\(state.dismissals)")
        focused = true
        state.record("requested opener focus")
    }
}

private struct DismissOrderPanelProbe: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        let view = DismissOrderNativeView()
        view.windowChanged = { attached in
            state.nativePanelAttached = attached
            state.record(attached ? "AppKit panel probe attached" : "AppKit panel probe detached")
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private final class DismissOrderNativeView: NSView {
    var windowChanged: ((Bool) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowChanged?(window != nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// Attached to the existing button label by the standalone audit build.
struct DismissOrderCloseFrameProbe: NSViewRepresentable {
    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) {}
}

@available(macOS 14, *)
@main
struct MacPresentationFocusAudit {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = PresentationResult()
        state.tracesDismissOrder = CommandLine.arguments.contains("--nova-dismiss-order")
        let kind = CommandLine.arguments.dropFirst().first.flatMap(PresentationKind.init(rawValue:)) ?? .drawer
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        let useNova = CommandLine.arguments.contains("--nova")
        window.contentView = NSHostingView(rootView: PresentationProbe(state: state, kind: kind, useNova: useNova)
            .transaction { transaction in
                if disablesAnimations { transaction.disablesAnimations = true }
            })
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            guard await waitUntil({ window.isKeyWindow }) else { fail("Parent window did not become key", state) }

            if state.tracesDismissOrder {
                guard kind == .dialogCentered && useNova else {
                    fail("The dismissal order audit requires the centered Nova Dialog", state)
                }
                await verifyNovaDismissOrder(state, window: window, app: app, disablesAnimations: disablesAnimations)
                exit(0)
            }

            state.presented = true
            try? await Task.sleep(for: .milliseconds(350))
            press(36, "\r", app: app)
            guard await waitUntil({ !state.presented && state.dismissals == 1 && state.triggerFocused && window.isKeyWindow }) else {
                fail("Return did not dismiss from initial focus or did not restore the trigger", state)
            }
            print("PASS: \(kind.rawValue) Return dismisses from initial focus and restores the trigger")
            try? await Task.sleep(for: .milliseconds(230))
            guard window.isKeyWindow else { fail("Parent window lost focus before reopening", state) }
            press(2, "d", app: app)
            guard await waitUntil({ state.presented }) else { fail("Could not reopen with the focused trigger", state) }
            try? await Task.sleep(for: .milliseconds(350))
            if let location = ProcessInfo.processInfo.environment["PRESENTATION_CAPTURE"] {
                capture(app.keyWindow ?? window, to: location)
            }
            press(53, "\u{1b}", app: app)
            guard await waitUntil({ !state.presented && state.dismissals == 2 && state.triggerFocused && window.isKeyWindow }) else {
                fail("Escape did not dismiss the reopened presentation or restore focus", state)
            }
            guard state.backgroundActivations == 0 else { fail("Keyboard activated background content", state) }
            print("PASS: \(kind.rawValue) Escape dismisses the reopened presentation and restores the trigger")
            if kind == .dialogCentered {
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else { fail("Could not reopen the centered dialog", state) }
                try? await Task.sleep(for: .milliseconds(300))
                click(NSPoint(x: 85, y: 134), app: app)
                try? await Task.sleep(for: .milliseconds(120))
                press(0, "a", app: app)
                guard await waitUntil({ state.presented && state.name.contains("a") }) else {
                    fail("The centered form did not accept typed text", state)
                }
                guard (window.firstResponder as? NSTextView)?.isFieldEditor == true else {
                    fail("The centered form must hold its AppKit field editor before the backdrop click", state)
                }
                click(NSPoint(x: 10, y: 10), app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused && window.isKeyWindow }) else {
                    fail("The centered backdrop did not dismiss and restore the trigger", state)
                }
                press(2, "d", app: app)
                guard await waitUntil({ state.presented && state.dismissals == 3 }) else {
                    fail("The trigger did not receive its key after backdrop dismissal", state)
                }
                try? await Task.sleep(for: .milliseconds(350))
                press(53, "\u{1b}", app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 4 && state.triggerFocused }),
                      state.backgroundActivations == 0 else {
                    fail("The reopened centered dialog did not dismiss once and restore its trigger", state)
                }
                print("PASS: Centered Dialog accepts form input, dismisses once on the backdrop and reopens by keyboard")
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaDismissOrder(
        _ state: PresentationResult, window: NSWindow, app: NSApplication, disablesAnimations: Bool
    ) async {
        let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        print("Nova dismiss native mode: systemReduceMotion=\(systemReduced), SwiftUI=\(String(describing: state.reduceMotion)), callerDisablesAnimations=\(disablesAnimations)")
        print("UNOBSERVED: compositor pixels are not measured. SwiftUI form disappearance and the independent AppKit attachment are lifecycle witnesses.")
        print("The audit build attaches a non-interactive frame probe to the existing Close label.")
        guard !systemReduced, state.reduceMotion == false else {
            fail("The order audit requires system Reduce Motion off", state)
        }
        state.presented = true
        var orderingFailures: [String] = []
        for (index, action) in ["Return", "Escape", "Close"].enumerated() {
            guard await waitUntil({ state.presented && state.formMounted && state.nativePanelAttached }) else {
                fail("The Nova panel and native witness did not open", state)
            }
            try? await Task.sleep(for: .milliseconds(350))
            let code: UInt16 = action == "Return" ? 36 : 53
            let close = action == "Close" ? closeButtonPoint(in: window) : nil
            if action == "Close", close == nil {
                fail("The Close label did not expose a unique frame inside the panel's upper trailing quadrant", state)
            }
            let terminalInput = action == "Close" ? "Close mouse-up" : "\(action) key-down"
            let expectedDelivery = action == "Close" ? ["Close mouse-down", terminalInput] : [terminalInput]
            let expectedDismissals = index + 1
            let callback = "onDismiss #\(expectedDismissals)"
            let start = state.events.count
            state.record("begin \(action)")
            var delivered: [String] = []
            let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp]) { event in
                guard event.window === window else { return event }
                let name: String
                if let close, event.locationInWindow == close {
                    name = event.type == .leftMouseDown ? "Close mouse-down" : "Close mouse-up"
                } else if close == nil, event.type == .keyDown, event.keyCode == code {
                    name = "\(action) key-down"
                } else {
                    return event
                }
                delivered.append(name)
                state.record(name)
                return event
            }
            if let close {
                print("Close label measured in the live window, mouse point \(close)")
                click(close, app: app)
            } else {
                press(code, action == "Return" ? "\r" : "\u{1b}", app: app, queued: true)
            }
            let closed = await waitUntil({ !state.presented && state.dismissals >= expectedDismissals &&
                !state.formMounted && !state.nativePanelAttached })
            if let monitor { NSEvent.removeMonitor(monitor) }
            guard closed, delivered == expectedDelivery, state.dismissals == expectedDismissals else {
                fail("\(action) did not deliver its native input and close once with both lifecycle signals (delivered \(delivered))", state)
            }
            let events = state.events[start...].map(\.name)
            guard let input = events.firstIndex(of: terminalInput),
                  let closedBinding = events.firstIndex(of: "binding set to false"),
                  let form = events.firstIndex(of: "SwiftUI form disappeared"),
                  let detached = events.firstIndex(of: "AppKit panel probe detached"),
                  let dismiss = events.firstIndex(of: callback) else {
                fail("\(action) is missing a timestamped transition signal", state)
            }
            let inOrder = input < closedBinding && closedBinding < form && closedBinding < detached &&
                max(form, detached) < dismiss
            if !inOrder { orderingFailures.append(action) }
            guard await waitUntil({ state.triggerFocused && window.isKeyWindow }) else {
                fail("\(action) did not restore trigger focus", state)
            }
            press(2, "d", app: app, queued: true)
            guard await waitUntil({ state.presented && state.formMounted && state.nativePanelAttached }),
                  state.events[start...].filter({ $0.name == "opener received d" }).count == 1,
                  state.dismissals == expectedDismissals, state.backgroundActivations == 0 else {
                fail("\(action) did not reopen from the actual trigger key with one dismissal", state)
            }
            print("Nova \(action): one callback and actual opener key; callback follows both lifecycle signals=\(inOrder)")
        }
        guard orderingFailures.isEmpty else {
            fail("Callback ordering differed from the form/panel lifecycle for \(orderingFailures)", state)
        }
        state.printDismissOrder()
        print("PASS: Nova Return, Escape and physical Close restore the trigger after both lifecycle removal signals")
    }

    @MainActor
    private static func closeButtonPoint(in window: NSWindow) -> NSPoint? {
        func markers(in view: NSView) -> [DismissOrderCloseFrameProbe.Marker] {
            if let marker = view as? DismissOrderCloseFrameProbe.Marker { return [marker] }
            return view.subviews.flatMap { markers(in: $0) }
        }
        guard let content = window.contentView else { return nil }
        let frames = markers(in: content).filter { $0.window === window && !$0.bounds.isEmpty }
        guard frames.count == 1, let marker = frames.first else { return nil }
        let button = marker.convert(marker.bounds, to: nil)
        let viewport = content.convert(content.bounds, to: nil)
        let point = NSPoint(x: button.midX, y: button.midY)
        guard viewport.contains(point), point.x > viewport.midX, point.y > viewport.midY else { return nil }
        return point
    }

    @MainActor
    private static func capture(_ window: NSWindow, to path: String) {
        guard let host = window.contentView,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    @MainActor
    private static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    @MainActor
    private static func fail(_ message: String, _ state: PresentationResult) -> Never {
        state.printDismissOrder()
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals)")
        exit(1)
    }

    @MainActor
    private static func click(_ point: NSPoint, app: NSApplication) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                app.postEvent(event, atStart: false)
            }
        }
    }

    @MainActor
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication, queued: Bool = false) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            if queued { app.postEvent(event, atStart: false) } else { app.sendEvent(event) }
        }
    }
}
