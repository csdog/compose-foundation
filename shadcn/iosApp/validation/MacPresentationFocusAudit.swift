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
    weak var auditWindow: NSWindow?
    var triggerKeyActivations = 0
    #if DRAWER_CLOSE_REQUEST_AUDIT
    var panelActivations = 0
    var reenterOnVeto = false
    var reenteredVeto = false
    #endif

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
                novaContent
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

    private var trigger: some View {
        VStack {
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
            Button("Background action") { state.backgroundActivations += 1 }
                .keyboardShortcut("b", modifiers: [])
            Spacer()
        }
        .frame(width: 420, height: 330)
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    @ViewBuilder private var novaContent: some View {
        #if DRAWER_CLOSE_REQUEST_AUDIT
        if DrawerCloseRequestWitness.enabled {
            Button("Inside Drawer action") { state.panelActivations += 1 }
                .keyboardShortcut("p", modifiers: [])
                .frame(height: 44)
        } else {
            content
        }
        #else
        content
        #endif
    }

    private var novaPresentation: Binding<Bool> {
        Binding(get: {
            #if DRAWER_CLOSE_REQUEST_AUDIT
            if DrawerCloseRequestWitness.enabled {
                state.traceFocus("fixture Binding getter actualPresented=\(state.presented)")
            }
            #endif
            return state.presented
        }, set: { next in
            if !next {
                state.dismissalRequests += 1
                #if DRAWER_CLOSE_REQUEST_AUDIT
                if state.reenterOnVeto, !state.acceptsDismissal {
                    state.reenterOnVeto = false
                    state.reenteredVeto = DrawerCloseRequestWitness.reenterPrimary()
                }
                #endif
                guard state.acceptsDismissal else { return }
            }
            state.presented = next
        })
    }

    private func dismissed() {
        state.dismissals += 1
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
        #if DRAWER_CLOSE_REQUEST_AUDIT
        let guardsClose = CommandLine.arguments.contains("--drawer-close-interlock")
        var initialMount: UUID?
        var requestEvidence = true
        #endif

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

        state.presented = true
        try? await Task.sleep(for: .milliseconds(500))
        state.acceptsDismissal = false
        #if DRAWER_CLOSE_REQUEST_AUDIT
        if DrawerCloseRequestWitness.enabled {
            initialMount = await vetoThroughFocusedPanelClose(state, app: app)
        } else {
            press(53, "\u{1b}", app: app)
        }
        #else
        press(53, "\u{1b}", app: app)
        #endif
        guard await waitUntil({ state.dismissalRequests == 1 }), state.presented, state.dismissals == 0 else {
            fail("The controlled binding failed to veto dismissal", state)
        }
        #if DRAWER_CLOSE_REQUEST_AUDIT
        if let initialMount {
            let keyCount = DrawerCloseRequestWitness.keyMounts.count
            state.reenterOnVeto = true
            press(36, "\r", app: app)
            let nestedWrites = state.dismissalRequests - 1
            press(36, "\r", app: app)
            let retryWrites = state.dismissalRequests - 1 - nestedWrites
            let exact = Array(DrawerCloseRequestWitness.keyMounts.dropFirst(keyCount)) == [initialMount, initialMount]
            let stillPresented = state.presented && state.dismissals == 0
            print("DRAWER_INTERLOCK_VETO exact=\(exact) reentered=\(state.reenteredVeto) nestedWrites=\(nestedWrites) retryWrites=\(retryWrites) stillPresented=\(stillPresented)")
            requestEvidence = exact && state.reenteredVeto && nestedWrites == (guardsClose ? 1 : 2) && retryWrites == 1 && stillPresented
        }
        #endif
        await probeBackground("vetoed dismissal")
        state.acceptsDismissal = true

        #if DRAWER_CLOSE_REQUEST_AUDIT
        if let initialMount, !skipReversal, !reduceMotion {
            let beforeRequests = state.dismissalRequests
            let beforeKey = DrawerCloseRequestWitness.keyMounts.count
            state.presented = false
            press(36, "\r", app: app)
            let exact = Array(DrawerCloseRequestWitness.keyMounts.dropFirst(beforeKey)) == [initialMount]
            let writes = state.dismissalRequests - beforeRequests
            print("DRAWER_INTERLOCK_EXTERNAL exact=\(exact) immediateWrites=\(writes)")
            requestEvidence = requestEvidence && exact && (!guardsClose || writes == 0)
        } else {
            press(53, "\u{1b}", app: app)
        }
        #else
        press(53, "\u{1b}", app: app)
        #endif
        guard await waitUntil({ !state.presented }) else { fail("Could not start Drawer dismissal", state) }
        if !reduceMotion {
            try? await Task.sleep(for: .milliseconds(80))
            guard state.dismissals == 0 else { fail("The transition ended before the keyboard probe", state) }
            await probeBackground("animated dismissal")
            guard state.dismissals == 0 else { fail("The keyboard probe missed the animated exit", state) }
            #if DRAWER_CLOSE_REQUEST_AUDIT
            if let initialMount {
                let sample = await probeExitingPrimary(state, app: app, phase: "first", opener: initialMount, guardsClose: guardsClose)
                requestEvidence = requestEvidence && sample
            }
            #endif

            if !skipReversal {
                state.presented = true
                try? await Task.sleep(for: .milliseconds(550))
                guard state.presented, state.dismissals == 0 else {
                    fail("Reopening did not cancel the interrupted dismissal", state)
                }
                await probeBackground("reversed dismissal")
                #if DRAWER_CLOSE_REQUEST_AUDIT
                let reopenedMount = DrawerCloseRequestWitness.focusedMount
                if initialMount != nil {
                    let beforeRequests = state.dismissalRequests
                    let beforeKey = DrawerCloseRequestWitness.keyMounts.count
                    press(36, "\r", app: app)
                    let exact = reopenedMount.map { Array(DrawerCloseRequestWitness.keyMounts.dropFirst(beforeKey)) == [$0] } ?? false
                    let writes = state.dismissalRequests - beforeRequests
                    print("DRAWER_INTERLOCK_REOPEN exact=\(exact) newCloseWrites=\(writes)")
                    requestEvidence = requestEvidence && exact && writes == 1
                    guard await waitUntil({ !state.presented }) else { fail("Could not start the final Drawer dismissal", state) }
                    try? await Task.sleep(for: .milliseconds(80))
                    let sample = await probeExitingPrimary(state, app: app, phase: "final", opener: reopenedMount, guardsClose: guardsClose)
                    requestEvidence = requestEvidence && sample
                } else {
                    press(53, "\u{1b}", app: app)
                }
                #else
                press(53, "\u{1b}", app: app)
                #endif
            }
        }

        let observedFocus = await waitUntil { !state.presented && state.dismissals == 1 && state.triggerFocused }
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
            #if DRAWER_CLOSE_REQUEST_AUDIT
            if DrawerCloseRequestWitness.enabled {
                print("DRAWER_INTERLOCK_FINAL requestEvidence=\(requestEvidence) panelActivations=\(state.panelActivations) requests=\(state.dismissalRequests) callbacks=\(state.dismissals)")
            }
            #endif
            guard isolationFailures.isEmpty, observedFocus, reopened else {
                fail("Drawer focus and isolation trace recorded a failed assertion", state)
            }
        }
        guard restoredBackground else {
            fail("The background shortcut failed after the dismissal", state)
        }
        #if DRAWER_CLOSE_REQUEST_AUDIT
        if DrawerCloseRequestWitness.enabled {
            guard requestEvidence else {
                fail("The close request verification failed", state)
            }
        }
        #endif
        print("PASS: Nova Drawer isolates background keyboard input and restores it after dismissal")
    }

    #if DRAWER_CLOSE_REQUEST_AUDIT
    @MainActor
    private static func vetoThroughFocusedPanelClose(_ state: PresentationResult, app: NSApplication) async -> UUID {
        guard await waitUntil({ DrawerCloseRequestWitness.focusedMount != nil }),
              let mount = DrawerCloseRequestWitness.focusedMount,
              let window = state.auditWindow, window === app.keyWindow else {
            fail("The real primary close button did not acquire keyboard focus", state)
        }
        press(35, "p", app: app)
        guard await waitUntil({ state.panelActivations == 1 }), DrawerCloseRequestWitness.focusedMount == mount else {
            fail("The live panel action did not respond while leaving the primary close button focused", state)
        }
        let beforeKey = DrawerCloseRequestWitness.keyMounts.count
        press(36, "\r", app: app)
        guard await waitUntil({ state.dismissalRequests == 1 }), state.presented, state.dismissals == 0,
              Array(DrawerCloseRequestWitness.keyMounts.dropFirst(beforeKey)) == [mount] else {
            fail("Return did not invoke the exact focused primary close button once", state)
        }
        print("DRAWER_INTERLOCK_PRECHECK activePanelKey=true exactPrimaryReturn=true mount=\(mount)")
        return mount
    }

    @MainActor
    private static func probeExitingPrimary(
        _ state: PresentationResult, app: NSApplication, phase: String, opener: UUID?, guardsClose: Bool
    ) async -> Bool {
        guard let window = state.auditWindow, app.keyWindow === window, !state.presented, state.dismissals == 0 else {
            print("DRAWER_INTERLOCK_SAMPLE phase=\(phase) eligible=false")
            return false
        }
        let focusStillHeld = opener != nil && opener == DrawerCloseRequestWitness.focusedMount
        let priorPanel = state.panelActivations
        let priorRequests = state.dismissalRequests
        let priorPrimaryKeys = DrawerCloseRequestWitness.keyMounts.count
        press(35, "p", app: app)
        press(36, "\r", app: app)
        try? await Task.sleep(for: .milliseconds(20))
        let afterSampleStillExiting = !state.presented && state.dismissals == 0
        let panelActivations = state.panelActivations - priorPanel
        let falseWrites = state.dismissalRequests - priorRequests
        let exactPrimaryKey = opener.map { Array(DrawerCloseRequestWitness.keyMounts.dropFirst(priorPrimaryKeys)) == [$0] } ?? false
        print("DRAWER_INTERLOCK_SAMPLE phase=\(phase) eligible=\(afterSampleStillExiting) sameCloseFocused=\(focusStillHeld) exactPrimaryReturn=\(exactPrimaryKey) panelActivations=\(panelActivations) falseWrites=\(falseWrites)")
        return afterSampleStillExiting && focusStillHeld && exactPrimaryKey && panelActivations == 1 && falseWrites == (guardsClose ? 0 : 1)
    }
    #endif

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
