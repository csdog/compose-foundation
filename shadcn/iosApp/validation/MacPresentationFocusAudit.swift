import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false {
        didSet {
            #if DRAWER_WINDOW_KEY_GATE_AUDIT
            guard presented != oldValue, DrawerWindowCloseWitness.enabled,
                  let monitor = exitMonitor else { return }
            if presented {
                presentationEpisode += 1
                monitor.end()
            } else if reduceMotion == false {
                monitor.begin(episode: presentationEpisode)
            }
            print("DRAWER_WINDOW_EDGE episode=\(presentationEpisode) presented=\(presented) armed=\(monitor.exitEpisode != nil)")
            #endif
        }
    }
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var dismissalRequests = 0
    var acceptsDismissal = true
    var reduceMotion: Bool?
    var tracesDrawerFocus = false
    weak var auditWindow: NSWindow?
    var triggerKeyActivations = 0
    #if DRAWER_WINDOW_KEY_GATE_AUDIT
    var panelActivations = 0
    var backgroundEnabled: Bool?
    private(set) var presentationEpisode = 0
    var exitMonitor: DrawerExitMonitor?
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

#if DRAWER_WINDOW_KEY_GATE_AUDIT
@MainActor
private final class DrawerExitMonitor {
    let interceptsExitKeys = CommandLine.arguments.contains("--monitor-drawer-exit-window")
    private weak var owner: NSWindow?
    private var eventMonitor: Any?
    private(set) var exitEpisode: Int?
    private(set) var intercepted: [UInt16: Int] = [:]
    private var matchingKeyUps: Set<UInt16> = []

    var isInstalled: Bool { eventMonitor != nil }

    init(owner: NSWindow) {
        self.owner = owner
    }

    func begin(episode: Int) {
        end()
        exitEpisode = episode
        guard interceptsExitKeys, let owner else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak owner] event in
            guard let self, let owner, isInstalled, exitEpisode == episode else { return event }
            return filter(event, owner: owner, episode: episode)
        }
        print("DRAWER_WINDOW_MONITOR episode=\(episode) installed=\(isInstalled) window=\(owner.windowNumber)")
    }

    func end() {
        let episode = exitEpisode
        exitEpisode = nil
        matchingKeyUps.removeAll()
        if let eventMonitor {
            self.eventMonitor = nil
            NSEvent.removeMonitor(eventMonitor)
            print("DRAWER_WINDOW_MONITOR episode=\(episode ?? 0) removed=true")
        }
    }

    private func filter(_ event: NSEvent, owner: NSWindow, episode: Int) -> NSEvent? {
        guard event.type == .keyDown || event.type == .keyUp,
              [2, 11, 35, 36].contains(event.keyCode) else { return event }
        guard NSApp.keyWindow === owner, event.window === owner, event.windowNumber == owner.windowNumber else {
            if event.type == .keyDown {
                print("DRAWER_WINDOW_BYPASS episode=\(episode) reason=foreign owner=\(owner.windowNumber) event=\(event.windowNumber) code=\(event.keyCode)")
            }
            return event
        }
        let isUnmodified = event.modifierFlags.intersection([.command, .control, .option, .shift, .capsLock, .function]).isEmpty
        if event.type == .keyUp {
            let hadInterceptedKeyDown = matchingKeyUps.remove(event.keyCode) != nil
            return isUnmodified && hadInterceptedKeyDown ? nil : event
        }
        guard isUnmodified else {
            print("DRAWER_WINDOW_BYPASS episode=\(episode) reason=modified code=\(event.keyCode)")
            return event
        }
        matchingKeyUps.insert(event.keyCode)
        intercepted[event.keyCode, default: 0] += 1
        print("DRAWER_WINDOW_INTERCEPT episode=\(episode) window=\(owner.windowNumber) code=\(event.keyCode) route=localMonitor")
        return nil
    }
}

@MainActor
private final class DrawerOtherWindowInput: NSView {
    var keyCount = 0
    var modifiedCommandCount = 0

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 35 { keyCount += 1 } else { super.keyDown(with: event) }
    }

    @objc func recordModifiedCommand() { modifiedCommandCount += 1 }
}
#endif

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
            .onAppear {
                #if DRAWER_WINDOW_KEY_GATE_AUDIT
                state.backgroundEnabled = isEnabled
                #endif
                state.traceFocus("anchor appeared id=\(anchor) enabled=\(isEnabled)")
            }
            .onDisappear { state.traceFocus("anchor disappeared id=\(anchor)") }
            .onChange(of: isEnabled) { _, value in
                #if DRAWER_WINDOW_KEY_GATE_AUDIT
                state.backgroundEnabled = value
                #endif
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if DrawerWindowCloseWitness.enabled {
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if !state.presented { state.exitMonitor?.end() }
        #endif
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
        let contentRect = NSRect(x: 0, y: 0, width: 420, height: 330)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        state.auditWindow = window
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if DrawerWindowCloseWitness.enabled { state.exitMonitor = DrawerExitMonitor(owner: window) }
        #endif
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
                #if DRAWER_WINDOW_KEY_GATE_AUDIT
                state.exitMonitor?.end()
                #endif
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        let releasesDisabledState = CommandLine.arguments.contains("--enable-background-while-exiting")
        let usesWindowShield = state.exitMonitor?.interceptsExitKeys == true
        var initialMount: UUID?
        var exitEvidence = true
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if DrawerWindowCloseWitness.enabled {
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if DrawerWindowCloseWitness.enabled {
            guard let monitor = state.exitMonitor, monitor.exitEpisode == nil, !monitor.isInstalled,
                  monitor.intercepted.isEmpty else { fail("Veto incorrectly armed the window shield", state) }
            print("DRAWER_WINDOW_VETO armed=false")
        }
        #endif
        await probeBackground("vetoed dismissal")
        state.acceptsDismissal = true

        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented }) else { fail("Could not start Drawer dismissal", state) }
        if !reduceMotion {
            try? await Task.sleep(for: .milliseconds(80))
            guard state.dismissals == 0 else { fail("The transition ended before the keyboard probe", state) }
            #if DRAWER_WINDOW_KEY_GATE_AUDIT
            if CommandLine.arguments.contains("--verify-drawer-other-window") {
                await verifyWindowControls(state, app: app)
                return
            }
            #endif
            await probeBackground("animated dismissal")
            guard state.dismissals == 0 else { fail("The keyboard probe missed the animated exit", state) }
            #if DRAWER_WINDOW_KEY_GATE_AUDIT
            if let initialMount {
                exitEvidence = await probeWindowExit(state, app: app, phase: "first", opener: initialMount,
                                                     shouldEnableBackground: releasesDisabledState, shouldIntercept: usesWindowShield)
            }
            #endif

            if !skipReversal {
                state.presented = true
                try? await Task.sleep(for: .milliseconds(550))
                guard state.presented, state.dismissals == 0 else {
                    fail("Reopening did not cancel the interrupted dismissal", state)
                }
                await probeBackground("reversed dismissal")
                #if DRAWER_WINDOW_KEY_GATE_AUDIT
                let reopenedMount = DrawerWindowCloseWitness.focusedMount
                if DrawerWindowCloseWitness.enabled {
                    guard let monitor = state.exitMonitor, monitor.exitEpisode == nil, !monitor.isInstalled,
                          state.presentationEpisode == 2 else { fail("Reversal did not clear the first window gate", state) }
                    print("DRAWER_WINDOW_REVERSED armed=false episode=2")
                }
                #endif
                press(53, "\u{1b}", app: app)
                #if DRAWER_WINDOW_KEY_GATE_AUDIT
                if initialMount != nil {
                    guard await waitUntil({ !state.presented }) else { fail("Could not start the final Drawer dismissal", state) }
                    try? await Task.sleep(for: .milliseconds(80))
                    await probeBackground("final animated dismissal")
                    let finalEvidence = await probeWindowExit(state, app: app, phase: "final", opener: reopenedMount,
                                                               shouldEnableBackground: releasesDisabledState, shouldIntercept: usesWindowShield)
                    exitEvidence = exitEvidence && finalEvidence
                }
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
            #if DRAWER_WINDOW_KEY_GATE_AUDIT
            if DrawerWindowCloseWitness.enabled, let monitor = state.exitMonitor {
                print("DRAWER_WINDOW_FINAL eligible=\(exitEvidence) armed=\(monitor.exitEpisode != nil) panelActivations=\(state.panelActivations) requests=\(state.dismissalRequests) callbacks=\(state.dismissals) intercepted=\(monitor.intercepted.values.reduce(0, +))")
            }
            #endif
            guard isolationFailures.isEmpty, observedFocus, reopened else {
                fail("Drawer focus and isolation trace recorded a failed assertion", state)
            }
        }
        guard restoredBackground else {
            fail("The background shortcut failed after the dismissal", state)
        }
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        if DrawerWindowCloseWitness.enabled {
            let requests = !reduceMotion && !skipReversal ? 3 : 2
            guard exitEvidence, !usesWindowShield || (state.panelActivations == 1 && state.dismissalRequests == requests) else {
                fail("Window gate exit evidence or activation counts did not match", state)
            }
        }
        #endif
        print("PASS: Nova Drawer isolates background keyboard input and restores it after dismissal")
    }

    #if DRAWER_WINDOW_KEY_GATE_AUDIT
    @MainActor
    private static func vetoThroughFocusedPanelClose(_ state: PresentationResult, app: NSApplication) async -> UUID {
        guard await waitUntil({ DrawerWindowCloseWitness.focusedMount != nil }),
              let mount = DrawerWindowCloseWitness.focusedMount,
              let window = state.auditWindow, window === app.keyWindow else {
            fail("The real primary close button did not acquire keyboard focus", state)
        }
        press(35, "p", app: app)
        guard await waitUntil({ state.panelActivations == 1 }), DrawerWindowCloseWitness.focusedMount == mount else {
            fail("The live panel action did not respond while leaving the primary close button focused", state)
        }
        let beforeKey = DrawerWindowCloseWitness.keyMounts.count
        press(36, "\r", app: app)
        guard await waitUntil({ state.dismissalRequests == 1 }), state.presented, state.dismissals == 0,
              Array(DrawerWindowCloseWitness.keyMounts.dropFirst(beforeKey)) == [mount] else {
            fail("Return did not invoke the exact focused primary close button once", state)
        }
        print("DRAWER_WINDOW_PRECHECK activePanelKey=true exactPrimaryReturn=true mount=\(mount)")
        return mount
    }

    @MainActor
    private static func probeWindowExit(
        _ state: PresentationResult, app: NSApplication, phase: String, opener: UUID?,
        shouldEnableBackground: Bool, shouldIntercept: Bool
    ) async -> Bool {
        guard let window = state.auditWindow, app.keyWindow === window, let monitor = state.exitMonitor,
              !state.presented, state.dismissals == 0, monitor.exitEpisode == state.presentationEpisode,
              monitor.isInstalled == shouldIntercept else {
            print("DRAWER_WINDOW_SAMPLE phase=\(phase) eligible=false")
            return false
        }
        let backgroundEnabled = state.backgroundEnabled == true
        let priorPanel = state.panelActivations
        let priorRequests = state.dismissalRequests
        let priorPrimaryKeys = DrawerWindowCloseWitness.keyMounts.count
        press(35, "p", app: app)
        press(36, "\r", app: app)
        if shouldIntercept { press(2, "d", app: app) }
        try? await Task.sleep(for: .milliseconds(20))
        let eligible = !state.presented && state.dismissals == 0 && app.keyWindow === window
        let panelKeys = Array(DrawerWindowCloseWitness.keyMounts.dropFirst(priorPrimaryKeys))
        let exactPrimaryKey = opener.map { panelKeys == [$0] } ?? false
        let panelDelta = state.panelActivations - priorPanel
        let requestDelta = state.dismissalRequests - priorRequests
        print("DRAWER_WINDOW_SAMPLE phase=\(phase) eligible=\(eligible) backgroundEnabled=\(backgroundEnabled) exactPrimaryReturn=\(exactPrimaryKey) primaryKeys=\(panelKeys.count) panelActivations=\(panelDelta) falseWrites=\(requestDelta)")
        guard eligible, backgroundEnabled == shouldEnableBackground else { return false }
        return !shouldIntercept || (panelDelta == 0 && requestDelta == 0 && panelKeys.isEmpty)
    }

    @MainActor
    private static func verifyWindowControls(_ state: PresentationResult, app: NSApplication) async {
        guard let owner = state.auditWindow, let monitor = state.exitMonitor, monitor.isInstalled,
              monitor.exitEpisode == 1, owner === app.keyWindow else { fail("Missing armed owner at start of window controls", state) }
        let originalMenu = app.mainMenu
        let otherInput = DrawerOtherWindowInput()
        let mainMenu = NSMenu()
        let menu = NSMenu()
        let parent = NSMenuItem(title: "Audit", action: nil, keyEquivalent: "")
        parent.submenu = menu
        mainMenu.addItem(parent)
        let command = NSMenuItem(title: "Audit command", action: #selector(DrawerOtherWindowInput.recordModifiedCommand), keyEquivalent: "p")
        command.target = otherInput
        command.keyEquivalentModifierMask = [.command]
        menu.addItem(command)
        app.mainMenu = mainMenu
        defer { app.mainMenu = originalMenu }
        press(35, "p", app: app, modifiers: [.command])
        guard otherInput.modifiedCommandCount == 1, monitor.intercepted[35] == nil,
              monitor.isInstalled, monitor.exitEpisode == 1 else { fail("Owner window suppressed the modified menu shortcut", state) }
        let other = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 160, height: 120),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        other.contentView = otherInput
        defer { other.orderOut(nil) }
        other.makeKeyAndOrderFront(nil)
        guard other.makeFirstResponder(otherInput), other === app.keyWindow, monitor.isInstalled, monitor.exitEpisode == 1 else {
            fail("Second native window was not key during the same exit", state)
        }
        press(35, "p", app: app)
        guard otherInput.keyCount == 1, monitor.intercepted[35] == nil, monitor.exitEpisode == 1 else {
            fail("Identical unmodified key did not dispatch to the distinct window during exit", state)
        }
        print("PASS: owning window preserves a modified menu shortcut and the other window receives the same unmodified key")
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
        #if DRAWER_WINDOW_KEY_GATE_AUDIT
        state.exitMonitor?.end()
        #endif
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals)")
        exit(1)
    }

    @MainActor
    private static func press(
        _ code: UInt16, _ characters: String, app: NSApplication, modifiers: NSEvent.ModifierFlags = []
    ) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            app.sendEvent(event)
        }
    }
}
