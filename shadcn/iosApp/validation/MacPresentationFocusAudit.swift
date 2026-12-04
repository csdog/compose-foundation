import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var dismissalRequests = 0
    var acceptsDismissal = true
    var reduceMotion: Bool?
    var tracesDrawerFocus = false
    var drawerFocusRecovery: DrawerFocusRecovery?
    var drawerDecoyFocused = false
    weak var auditWindow: NSWindow?
    var triggerKeyActivations = 0

    func traceFocus(_ event: String) {
        guard tracesDrawerFocus else { return }
        var chain: [String] = []
        var responder = auditWindow?.firstResponder
        while let current = responder, chain.count < 8 {
            chain.append("\(type(of: current))@\(ObjectIdentifier(current))")
            responder = current.nextResponder
        }
        let scene = "keyMatches=\(NSApp.keyWindow === auditWindow) mainMatches=\(NSApp.mainWindow === auditWindow)"
        print("DRAWER_FOCUS \(ProcessInfo.processInfo.systemUptime) \(event) \(scene) chain=\(chain.joined(separator: " -> "))")
    }
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case novaDrawer = "drawer-nova"
}

private enum DrawerFocusRecovery: String {
    case scopedAssignment = "--drawer-scoped-assignment"
    case scopedReset = "--drawer-scoped-reset"
}

@available(macOS 14, *)
private struct TriggerAnchorTrace: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var anchor = UUID()
    let state: PresentationResult

    func body(content: Content) -> some View {
        content
            .onAppear { state.traceFocus("anchor appeared id=\(anchor) enabled=\(isEnabled)") }
            .onDisappear { state.traceFocus("anchor disappeared id=\(anchor)") }
            .onChange(of: isEnabled) { _, value in
                state.traceFocus("anchor enabled id=\(anchor) enabled=\(value)")
            }
    }
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    @FocusState private var focused: Bool
    @FocusState private var decoyFocused: Bool
    @Namespace private var callerFocusScope
    @Environment(\.resetFocus) private var resetFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder var body: some View {
        switch kind {
        case .drawer:
            trigger.modifier(Drawer(isPresented: $state.presented, title: "Audit drawer", onDismiss: dismissed) {
                content
            })
        case .novaDrawer:
            trigger.modifier(Drawer(
                isPresented: novaPresentation, title: "Audit drawer", description: "Keyboard isolation",
                onDismiss: dismissed
            ) {
                content
            })
            .shadcnTheme(Theme(preset: .nova))
            .onAppear { state.reduceMotion = reduceMotion }
        case .dialog:
            trigger.modifier(Dialog(isPresented: $state.presented, title: "Audit dialog", onDismiss: dismissed) {
                content
            })
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    @ViewBuilder private var trigger: some View {
        if state.drawerFocusRecovery != nil {
            triggerLayout.focusScope(callerFocusScope)
        } else {
            triggerLayout
        }
    }

    private var triggerLayout: some View {
        VStack {
            if state.drawerFocusRecovery != nil {
                Button("Other caller control") {}
                    .focusable(interactions: [.edit, .activate])
                    .focused($decoyFocused)
                    .onChange(of: decoyFocused) { _, value in
                        state.drawerDecoyFocused = value
                        state.traceFocus("decoy FocusState onChange=\(value)")
                    }
                opener.prefersDefaultFocus(in: callerFocusScope)
            } else {
                opener
            }
            Button("Background action") { state.backgroundActivations += 1 }
                .keyboardShortcut("b", modifiers: [])
            Spacer()
        }
        .frame(width: 420, height: 330)
    }

    private var opener: some View {
        Button("Open \(kind.rawValue)") { state.presented = true }
            .focusable(interactions: [.edit, .activate])
            .focused($focused)
            .onChange(of: focused) { _, value in
                state.triggerFocused = value
                state.traceFocus("FocusState onChange=\(value)")
            }
            .onKeyPress(keys: ["d"], phases: .down) { _ in
                state.triggerKeyActivations += 1
                state.traceFocus("exact trigger handled D")
                state.presented = true
                return .handled
            }
            .modifier(TriggerAnchorTrace(state: state))
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private var novaPresentation: Binding<Bool> {
        Binding(get: { state.presented }, set: { next in
            if !next {
                state.dismissalRequests += 1
                guard state.acceptsDismissal else { return }
            }
            state.presented = next
        })
    }

    private func dismissed() {
        state.dismissals += 1
        if state.drawerFocusRecovery == .scopedReset {
            guard state.auditWindow?.isKeyWindow == true, !state.presented else { return }
            print("DRAWER_SCOPE resetFocus callback=\(state.dismissals) opener=\(focused) decoy=\(decoyFocused)")
            resetFocus(in: callerFocusScope)
            return
        }
        state.traceFocus("onDismiss #\(state.dismissals) before FocusState assignment=\(focused)")
        focused = true
        state.traceFocus("onDismiss #\(state.dismissals) after FocusState assignment=\(focused)")
    }
}

@available(macOS 14, *)
@main
struct MacPresentationFocusAudit {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = PresentationResult()
        let kind = CommandLine.arguments.dropFirst().first.flatMap(PresentationKind.init(rawValue:)) ?? .drawer
        state.tracesDrawerFocus = kind == .novaDrawer && CommandLine.arguments.contains("--trace-drawer-focus")
        if state.tracesDrawerFocus {
            state.drawerFocusRecovery = CommandLine.arguments.compactMap(DrawerFocusRecovery.init(rawValue:)).first
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        state.auditWindow = window
        window.contentView = NSHostingView(rootView: PresentationProbe(state: state, kind: kind))
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            guard await waitUntil({ window.isKeyWindow }) else { fail("Parent window did not become key", state) }

            if kind == .novaDrawer {
                await verifyNovaModalGate(state, app: app)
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
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaModalGate(_ state: PresentationResult, app: NSApplication) async {
        guard let reduceMotion = state.reduceMotion,
              reduceMotion == NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            fail("SwiftUI did not receive the system Reduce Motion setting", state)
        }
        print("macOS Reduce Motion=\(reduceMotion)")
        let skipReversal = state.tracesDrawerFocus && CommandLine.arguments.contains("--without-reversal")
        var isolationFailures: [String] = []

        func probeBackground(_ phase: String) async {
            let before = state.backgroundActivations
            state.traceFocus("before B during \(phase)")
            press(11, "b", app: app)
            try? await Task.sleep(for: .milliseconds(45))
            guard state.backgroundActivations == before else {
                let message = "The background shortcut fired during \(phase)"
                if !state.tracesDrawerFocus { fail(message, state) }
                isolationFailures.append(message)
                state.traceFocus(message)
                return
            }
            state.traceFocus("B blocked during \(phase)")
        }

        press(11, "b", app: app)
        guard await waitUntil({ state.backgroundActivations == 1 }) else {
            fail("The background shortcut failed while the Drawer was closed", state)
        }

        if let recovery = state.drawerFocusRecovery {
            guard let window = state.auditWindow,
                  await waitUntil({ app.keyWindow === window && !state.presented && state.drawerDecoyFocused && !state.triggerFocused }) else {
                fail("The scoped caller did not initially focus the control before the opener", state)
            }
            // Calibrate the caller's opener before presenting. The final reopen below uses D alone.
            press(48, "\t", app: app)
            guard await waitUntil({ app.keyWindow === window && !state.presented && state.triggerFocused && !state.drawerDecoyFocused }),
                  state.dismissals == 0, state.dismissalRequests == 0, state.triggerKeyActivations == 0 else {
                fail("A single calibration Tab did not move from the other control to the opener", state)
            }
            print("DRAWER_SCOPE initial Tab moved from decoy to exact opener mode=\(recovery.rawValue)")
            press(2, "d", app: app)
            guard await waitUntil({ app.keyWindow === window && state.triggerKeyActivations == 1 && state.presented }) else {
                fail("The calibrated caller opener did not receive the initial D", state)
            }
            print("DRAWER_SCOPE initial opener handled D mode=\(recovery.rawValue)")
        } else {
            state.presented = true
        }
        try? await Task.sleep(for: .milliseconds(500))
        state.acceptsDismissal = false
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ state.dismissalRequests == 1 }), state.presented, state.dismissals == 0 else {
            fail("The controlled binding failed to veto dismissal", state)
        }
        await probeBackground("vetoed dismissal")
        state.acceptsDismissal = true

        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented }) else { fail("Could not start Drawer dismissal", state) }
        if !reduceMotion {
            try? await Task.sleep(for: .milliseconds(80))
            guard state.dismissals == 0 else { fail("The transition ended before the keyboard probe", state) }
            await probeBackground("animated dismissal")
            guard state.dismissals == 0 else { fail("The keyboard probe missed the animated exit", state) }

            if !skipReversal {
                state.presented = true
                try? await Task.sleep(for: .milliseconds(550))
                guard state.presented, state.dismissals == 0 else {
                    fail("Reopening did not cancel the interrupted dismissal", state)
                }
                await probeBackground("reversed dismissal")
                press(53, "\u{1b}", app: app)
            }
        }

        let observedFocus = await waitUntil {
            !state.presented && state.dismissals == 1 && state.triggerFocused && !state.drawerDecoyFocused
        }
        if !observedFocus, !state.tracesDrawerFocus {
            fail("Final dismissal did not restore focus exactly once", state)
        }
        state.traceFocus("before post-dismiss B observedFocus=\(observedFocus) callbacks=\(state.dismissals)")
        let beforeB = state.backgroundActivations
        press(11, "b", app: app)
        let restoredBackground = await waitUntil { state.backgroundActivations == beforeB + 1 }
        if state.tracesDrawerFocus {
            let beforeD = state.triggerKeyActivations
            var reopened = false
            state.traceFocus("before post-dismiss D backgroundRestored=\(restoredBackground)")
            if let auditWindow = state.auditWindow, app.keyWindow === auditWindow {
                press(2, "d", app: app)
                reopened = await waitUntil { state.triggerKeyActivations == beforeD + 1 && state.presented }
            }
            state.traceFocus("result observedFocus=\(observedFocus) nativeReopen=\(reopened) backgroundRestored=\(restoredBackground) BLeaks=\(isolationFailures.count) reversal=\(!skipReversal && !reduceMotion)")
            guard isolationFailures.isEmpty, observedFocus, reopened else {
                if !observedFocus, !reopened, CommandLine.arguments.contains("--probe-drawer-tab") {
                    print("FAIL Drawer focus and isolation trace recorded a failed assertion: presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals)")
                    await probeDrawerTabRecovery(state, app: app)
                    exit(1)
                }
                fail("Drawer focus and isolation trace recorded a failed assertion", state)
            }
        }
        guard restoredBackground else {
            fail("The background shortcut failed after the dismissal", state)
        }
        print("PASS: Nova Drawer isolates background keyboard input and restores it after dismissal")
    }

    @MainActor
    private static func probeDrawerTabRecovery(_ state: PresentationResult, app: NSApplication) async {
        guard let window = state.auditWindow, app.keyWindow === window, !state.presented, state.dismissals == 1 else {
            print("DRAWER_TAB not run: the original window and completed dismissal are required")
            return
        }
        traceDrawerKeyViews(window, stage: "before Tab")
        let beforeD = state.triggerKeyActivations
        press(48, "\t", app: app)
        _ = await waitUntil { state.triggerFocused || app.keyWindow !== window }
        let tabFocused = state.triggerFocused && app.keyWindow === window
        traceDrawerKeyViews(window, stage: "after Tab")
        guard app.keyWindow === window else {
            print("DRAWER_TAB result triggerFocused=\(tabFocused) nativeReopen=false windowChanged=true")
            return
        }
        press(2, "d", app: app)
        let reopened = await waitUntil { state.triggerKeyActivations == beforeD + 1 && state.presented }
        print("DRAWER_TAB result triggerFocused=\(tabFocused) nativeReopen=\(reopened) windowChanged=\(app.keyWindow !== window)")
        if !reopened {
            traceDrawerKeyViews(window, stage: "after unsuccessful D", inspectValidLinks: true)
        }
    }

    @MainActor
    private static func traceDrawerKeyViews(_ window: NSWindow, stage: String, inspectValidLinks: Bool = false) {
        func describe(_ responder: NSResponder?) -> String {
            guard let responder else { return "nil" }
            let identity = "\(type(of: responder))@\(ObjectIdentifier(responder))"
            guard let view = responder as? NSView else { return identity }
            return "\(identity)(hidden=\(view.isHiddenOrHasHiddenAncestor),acceptsFirst=\(view.acceptsFirstResponder))"
        }

        func keyViews(from root: NSView?, next: (NSView) -> NSView?) -> String {
            var seen = Set<ObjectIdentifier>()
            var entries: [String] = []
            var current = root
            while let view = current, entries.count < 12 {
                if !seen.insert(ObjectIdentifier(view)).inserted {
                    entries.append("cycle:\(describe(view))")
                    break
                }
                entries.append(describe(view))
                current = next(view)
            }
            return entries.joined(separator: " -> ")
        }

        let first = window.firstResponder
        let initial = window.initialFirstResponder
        let roots = [("first", first as? NSView), ("initial", initial), ("content", window.contentView)]
        print("DRAWER_TAB \(stage) first=\(describe(first)) initial=\(describe(initial)) key=\(window.isKeyWindow) main=\(window.isMainWindow)")
        for (name, view) in roots {
            let next = keyViews(from: view, next: { $0.nextKeyView })
            let valid = inspectValidLinks ? keyViews(from: view, next: { $0.nextValidKeyView }) : nil
            print("DRAWER_TAB \(stage) \(name) next=[\(next)]" + (valid.map { " valid=[\($0)]" } ?? ""))
        }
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
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals)")
        exit(1)
    }

    @MainActor
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            app.sendEvent(event)
        }
    }
}
