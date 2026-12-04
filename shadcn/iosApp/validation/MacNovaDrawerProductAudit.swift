import AppKit
import SwiftUI

@MainActor
private final class DrawerAuditState: ObservableObject {
    struct Actions: Equatable {
        var background = 0
        var panel = 0
        var closeRequests = 0
        var opener = 0

        func changes(since previous: Actions) -> String {
            "B=\(background - previous.background) P=\(panel - previous.panel) "
                + "returnWrites=\(closeRequests - previous.closeRequests) D=\(opener - previous.opener)"
        }
    }

    @Published var presented = false
    var acceptsClose = true
    var backgroundEnabled: Bool?
    var reduceMotion: Bool?
    var actions = Actions()
    var callbacks = 0
    var openerFocused = false
}

@available(macOS 14, *)
private struct DrawerAuditFixture: View {
    @ObservedObject var state: DrawerAuditState
    @FocusState private var openerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            Button("Open Drawer") { state.presented = true }
                .focusable(interactions: [.edit, .activate])
                .focused($openerFocused)
                .onChange(of: openerFocused) { _, focused in state.openerFocused = focused }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.actions.opener += 1
                    state.presented = true
                    return .handled
                }
                .modifier(BackgroundEnabledWitness(state: state))
            Button("Background action") { state.actions.background += 1 }
                .keyboardShortcut("b", modifiers: [])
            Spacer()
        }
        .frame(width: 420, height: 330)
        .modifier(Drawer(isPresented: presentation, title: "Audit Drawer", description: "Window exit audit",
                         onDismiss: {
                             state.callbacks += 1
                             openerFocused = true
                         }) {
            Button("Panel action") { state.actions.panel += 1 }
                .keyboardShortcut("p", modifiers: [])
                .frame(height: 44)
        })
        .shadcnTheme(Theme(preset: .nova))
        .onAppear { state.reduceMotion = reduceMotion }
    }

    private var presentation: Binding<Bool> {
        Binding(get: { state.presented }, set: { next in
            if !next {
                state.actions.closeRequests += 1
                guard state.acceptsClose else { return }
            }
            state.presented = next
        })
    }
}

@available(macOS 14, *)
private struct BackgroundEnabledWitness: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    let state: DrawerAuditState

    func body(content: Content) -> some View {
        content
            .onAppear { state.backgroundEnabled = enabled }
            .onChange(of: enabled) { _, value in state.backgroundEnabled = value }
    }
}

@MainActor
private final class DrawerAuditWindow: NSWindow {
    private(set) var keyReleases: [UInt16: Int] = [:]
    private(set) var keyRepeats: [UInt16: Int] = [:]

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyUp { keyReleases[event.keyCode, default: 0] += 1 }
        recordRepeat(event)
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        recordRepeat(event)
        return super.performKeyEquivalent(with: event)
    }

    private func recordRepeat(_ event: NSEvent) {
        if event.type == .keyDown && event.isARepeat { keyRepeats[event.keyCode, default: 0] += 1 }
    }
}

@MainActor
private final class DrawerAuditApplication: NSApplication {
    enum KeyPhase { case down, repeated, up }

    weak var auditWindow: NSWindow?
    private(set) var ingress: [UInt16: [KeyPhase]] = [:]

    override func sendEvent(_ event: NSEvent) {
        if let auditWindow, keyWindow === auditWindow, event.window === auditWindow,
           event.windowNumber == auditWindow.windowNumber {
            switch event.type {
            case .keyDown: ingress[event.keyCode, default: []].append(event.isARepeat ? .repeated : .down)
            case .keyUp: ingress[event.keyCode, default: []].append(.up)
            default: break
            }
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class WindowControlInput: NSView {
    var ordinaryKeys = 0
    var modifiedCommands = 0

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 35 { ordinaryKeys += 1 } else { super.keyDown(with: event) }
    }

    @objc func modifiedCommand() { modifiedCommands += 1 }
}

@available(macOS 14, *)
@main
private struct MacNovaDrawerProductAudit {
    private enum Scenario: String {
        case normal, reversal, external, windowControls = "window-controls", heldKeys = "held-keys"
    }

    @MainActor
    static func main() {
        guard let scenario = CommandLine.arguments.dropFirst().first.flatMap(Scenario.init(rawValue:)) else {
            fail("Expected normal, reversal, external, window-controls, or held-keys")
        }
        let app = scenario == .heldKeys ? DrawerAuditApplication.shared : NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = DrawerAuditState()
        let owner = DrawerAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
        owner.title = "Nova Drawer product audit"
        if scenario == .heldKeys {
            guard let tracedApp = app as? DrawerAuditApplication else { fail("No application key ingress witness") }
            tracedApp.auditWindow = owner
        }
        owner.contentView = NSHostingView(rootView: DrawerAuditFixture(state: state))
        owner.center()
        app.activate()
        owner.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            owner.makeKeyAndOrderFront(nil)
            guard await wait({ app.keyWindow === owner && state.backgroundEnabled == true }),
                  state.reduceMotion == false, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                fail("Ordinary host never became key with normal motion")
            }
            await audit(scenario, state: state, owner: owner, app: app)
            print("PASS: Nova Drawer product \(scenario.rawValue)")
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func audit(_ scenario: Scenario, state: DrawerAuditState, owner: DrawerAuditWindow,
                              app: NSApplication) async {
        press(11, "b", in: owner, app: app)
        guard await wait({ state.actions.background == 1 }) else { fail("Closed background B did not activate") }
        state.presented = true
        try? await Task.sleep(for: .milliseconds(500))
        guard state.presented, state.backgroundEnabled == false else { fail("Open Drawer did not make its background modal") }
        press(35, "p", in: owner, app: app)
        guard await wait({ state.actions.panel == 1 }) else { fail("Open panel P did not activate") }
        state.acceptsClose = false
        press(36, "\r", in: owner, app: app)
        guard await wait({ state.actions.closeRequests == 1 }), state.presented, state.callbacks == 0 else {
            fail("Native Return did not request the vetoed close while the panel was open")
        }
        press(35, "p", in: owner, app: app)
        press(11, "b", in: owner, app: app)
        guard await wait({ state.actions.panel == 2 }), state.actions.background == 1 else {
            fail("Veto did not leave panel P available while its background stayed modal")
        }
        print("DRAWER_PRODUCT_VETO panelP=true backgroundB=false returnRequests=1")
        state.acceptsClose = true

        var immediateSafe = true
        if scenario == .external {
            let before = state.actions
            state.presented = false
            // No actor or run-loop hop between the caller write and the native events.
            press(36, "\r", in: owner, app: app)
            press(11, "b", in: owner, app: app)
            press(35, "p", in: owner, app: app)
            press(2, "d", in: owner, app: app)
            print("DRAWER_PRODUCT_IMMEDIATE \(state.actions.changes(since: before))")
            immediateSafe = state.actions == before && !state.presented && state.callbacks == 0
        } else {
            await startClose(state, owner: owner, app: app)
        }

        try? await Task.sleep(for: .milliseconds(80))
        if scenario == .windowControls {
            verifyOtherWindow(state, owner: owner, app: app)
            return
        }
        var exitSafe = await sampleExit("first", state: state, owner: owner, app: app)
        if scenario == .heldKeys {
            guard exitSafe, let tracedApp = app as? DrawerAuditApplication else {
                fail("The first exit did not expose the original guarded input interval")
            }
            await auditHeldKeys(state, owner: owner, app: tracedApp)
            return
        }
        if scenario == .reversal {
            let panelReleases = owner.keyReleases[35, default: 0]
            let backgroundReleases = owner.keyReleases[11, default: 0]
            let beforeHeldKeys = state.actions
            sendKey(.keyDown, 35, "p", in: owner, app: app)
            sendKey(.keyDown, 11, "b", in: owner, app: app)
            state.presented = true
            // Release one key before SwiftUI renders the reversal and the other after it rearms the owner.
            sendKey(.keyUp, 35, "p", in: owner, app: app)
            try? await Task.sleep(for: .milliseconds(500))
            guard state.presented, state.callbacks == 0, state.backgroundEnabled == false else {
                fail("Reopening did not cancel the first dismissal")
            }
            sendKey(.keyUp, 11, "b", in: owner, app: app)
            guard owner.keyReleases[35, default: 0] == panelReleases,
                  owner.keyReleases[11, default: 0] == backgroundReleases, state.actions == beforeHeldKeys else {
                fail("Reopening leaked a release from a key held during the exit")
            }
            let original = state.actions
            press(35, "p", in: owner, app: app)
            press(11, "b", in: owner, app: app)
            guard await wait({ state.actions.panel == original.panel + 1 }),
                  state.actions.background == original.background,
                  owner.keyReleases[35, default: 0] == panelReleases + 1,
                  owner.keyReleases[11, default: 0] == backgroundReleases + 1 else {
                fail("Reopened Drawer did not receive fresh native key pairs")
            }
            print("DRAWER_PRODUCT_RELEASES beforeRender=false afterRender=false fresh=true")
            print("DRAWER_PRODUCT_REVERSED panelP=true backgroundB=false callbacks=0")
            await startClose(state, owner: owner, app: app)
            try? await Task.sleep(for: .milliseconds(80))
            let finalSafe = await sampleExit("final", state: state, owner: owner, app: app)
            exitSafe = exitSafe && finalSafe
        }

        let restoredFocus = await wait({ !state.presented && state.callbacks == 1 && state.openerFocused && app.keyWindow === owner })
        let backgroundBefore = state.actions.background
        press(11, "b", in: owner, app: app)
        let restoredBackground = await wait({ state.actions.background == backgroundBefore + 1 })
        let openerBefore = state.actions.opener
        press(2, "d", in: owner, app: app)
        let nativeReopen = await wait({ state.actions.opener == openerBefore + 1 && state.presented })
        print("DRAWER_PRODUCT_RESULT focus=\(restoredFocus) reopenedByD=\(nativeReopen) backgroundB=\(restoredBackground) "
              + "callbacks=\(state.callbacks) immediateSafe=\(immediateSafe) exitSafe=\(exitSafe)")
        guard restoredFocus, nativeReopen, restoredBackground, state.callbacks == 1, immediateSafe, exitSafe else {
            fail("Product Drawer did not isolate exit input and restore the exact opener")
        }
    }

    @MainActor
    private static func auditHeldKeys(_ state: DrawerAuditState, owner: DrawerAuditWindow,
                                      app: DrawerAuditApplication) async {
        let initial = state.actions
        let panelIngress = app.ingress[35, default: []].count
        let panelReleases = owner.keyReleases[35, default: 0]
        let panelRepeats = owner.keyRepeats[35, default: 0]
        guard !state.presented, state.callbacks == 0 && state.backgroundEnabled == true else {
            fail("Cannot hold P during a live exit")
        }
        sendKey(.keyDown, 35, "p", in: owner, app: app)
        state.presented = true
        guard await wait({ state.backgroundEnabled == false }) else { fail("Drawer reversal did not mount") }
        try? await Task.sleep(for: .milliseconds(500))
        guard state.presented, state.callbacks == 0, state.actions == initial else {
            fail("Reversal did not preserve the original modal presentation")
        }
        sendKey(.keyDown, 35, "p", in: owner, app: app, isRepeat: true)
        sendKey(.keyUp, 35, "p", in: owner, app: app)
        guard Array(app.ingress[35, default: []].dropFirst(panelIngress)) == [.down, .repeated, .up] else {
            fail("Reversal P pair did not enter the AppKit event pipeline")
        }
        guard owner.keyRepeats[35, default: 0] == panelRepeats,
              owner.keyReleases[35, default: 0] == panelReleases, state.actions == initial else {
            fail("Held P repeat or release leaked to the reopened Drawer")
        }
        press(35, "p", in: owner, app: app)
        guard await wait({ state.actions.panel == initial.panel + 1 }),
              Array(app.ingress[35, default: []].dropFirst(panelIngress)) == [.down, .repeated, .up, .down, .up],
              owner.keyReleases[35, default: 0] == panelReleases + 1 else {
            fail("The reopened Drawer did not deliver a fresh P pair after the old release")
        }
        print("DRAWER_PRODUCT_HELD_REOPEN ingress=true repeat=false release=false fresh=true callbacks=0")

        await startClose(state, owner: owner, app: app)
        guard !state.presented, state.callbacks == 0 else { fail("Cannot hold B before native dismissal") }
        let beforeCompletion = state.actions
        let backgroundIngress = app.ingress[11, default: []].count
        let backgroundReleases = owner.keyReleases[11, default: 0]
        let backgroundRepeats = owner.keyRepeats[11, default: 0]
        sendKey(.keyDown, 11, "b", in: owner, app: app)
        guard await wait({ !state.presented && state.callbacks == 1 && state.openerFocused &&
                           state.backgroundEnabled == true && app.keyWindow === owner }),
              state.actions == beforeCompletion else { fail("Drawer did not complete with the caller's trigger focused") }
        sendKey(.keyDown, 11, "b", in: owner, app: app, isRepeat: true)
        sendKey(.keyUp, 11, "b", in: owner, app: app)
        guard Array(app.ingress[11, default: []].dropFirst(backgroundIngress)) == [.down, .repeated, .up] else {
            fail("Completed-close B pair did not enter the AppKit event pipeline")
        }
        guard owner.keyRepeats[11, default: 0] == backgroundRepeats,
              owner.keyReleases[11, default: 0] == backgroundReleases, state.actions == beforeCompletion else {
            fail("Held B repeat or release leaked after the Drawer finished closing")
        }
        press(11, "b", in: owner, app: app)
        guard await wait({ state.actions.background == beforeCompletion.background + 1 }),
              Array(app.ingress[11, default: []].dropFirst(backgroundIngress)) == [.down, .repeated, .up, .down, .up],
              owner.keyReleases[11, default: 0] == backgroundReleases + 1 else {
            fail("The enabled background did not deliver a fresh B pair after the old release")
        }
        press(2, "d", in: owner, app: app)
        guard await wait({ state.actions.opener == beforeCompletion.opener + 1 && state.presented }),
              state.callbacks == 1 else { fail("The original trigger could not reopen directly after the callback") }
        print("DRAWER_PRODUCT_HELD_CLOSE ingress=true repeat=false release=false fresh=true focus=true callbacks=1")
    }

    @MainActor
    private static func startClose(_ state: DrawerAuditState, owner: NSWindow, app: NSApplication) async {
        let before = state.actions.closeRequests
        press(53, "\u{1b}", in: owner, app: app)
        guard await wait({ !state.presented }), state.callbacks == 0, state.actions.closeRequests == before + 1 else {
            fail("Native Escape did not start exactly one dismissal")
        }
    }

    @MainActor
    private static func sampleExit(_ phase: String, state: DrawerAuditState, owner: NSWindow, app: NSApplication) async -> Bool {
        let eligible = !state.presented && state.callbacks == 0 && app.keyWindow === owner
        let backgroundEnabled = state.backgroundEnabled == true
        let before = state.actions
        pressExitKeys(in: owner, app: app)
        try? await Task.sleep(for: .milliseconds(20))
        let stillExiting = !state.presented && state.callbacks == 0
        print("DRAWER_PRODUCT_SAMPLE phase=\(phase) eligible=\(eligible && stillExiting) "
              + "backgroundEnabled=\(backgroundEnabled) \(state.actions.changes(since: before))")
        return eligible && stillExiting && backgroundEnabled && state.actions == before
    }

    @MainActor
    private static func verifyOtherWindow(_ state: DrawerAuditState, owner: NSWindow, app: NSApplication) {
        let before = state.actions
        press(35, "p", in: owner, app: app)
        guard !state.presented, state.callbacks == 0, state.backgroundEnabled == true, state.actions == before else {
            fail("Owning window was not shielding P during its exit")
        }

        let previousMenu = app.mainMenu
        let input = WindowControlInput()
        let mainMenu = NSMenu()
        let menu = NSMenu()
        let parent = NSMenuItem(title: "Audit", action: nil, keyEquivalent: "")
        parent.submenu = menu
        mainMenu.addItem(parent)
        let command = NSMenuItem(title: "Audit command", action: #selector(WindowControlInput.modifiedCommand), keyEquivalent: "p")
        command.target = input
        command.keyEquivalentModifierMask = [.command]
        menu.addItem(command)
        app.mainMenu = mainMenu
        defer { app.mainMenu = previousMenu }
        press(35, "p", in: owner, app: app, modifiers: [.command])

        let other = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 160, height: 120),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        other.contentView = input
        defer { other.orderOut(nil) }
        other.makeKeyAndOrderFront(nil)
        guard other.makeFirstResponder(input), app.keyWindow === other else { fail("Other window could not receive keyboard events") }
        press(35, "p", in: other, app: app)
        guard input.modifiedCommands == 1, input.ordinaryKeys == 1, state.callbacks == 0, state.actions == before else {
            fail("Modified app command or unrelated key window was intercepted during the owning exit")
        }
        print("DRAWER_PRODUCT_WINDOW_CONTROL ownerP=false modifiedP=true foreignP=true")
    }

    @MainActor
    private static func pressExitKeys(in window: NSWindow, app: NSApplication) {
        press(11, "b", in: window, app: app)
        press(35, "p", in: window, app: app)
        press(36, "\r", in: window, app: app)
        press(2, "d", in: window, app: app)
    }

    @MainActor
    private static func press(_ code: UInt16, _ text: String, in window: NSWindow, app: NSApplication,
                              modifiers: NSEvent.ModifierFlags = []) {
        sendKey(.keyDown, code, text, in: window, app: app, modifiers: modifiers)
        sendKey(.keyUp, code, text, in: window, app: app, modifiers: modifiers)
    }

    @MainActor
    private static func sendKey(_ phase: NSEvent.EventType, _ code: UInt16, _ text: String,
                                in window: NSWindow, app: NSApplication, modifiers: NSEvent.ModifierFlags = [],
                                isRepeat: Bool = false) {
        guard app.keyWindow === window else { fail("Native event does not target the actual key window") }
        guard let event = NSEvent.keyEvent(with: phase, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil,
                                          characters: text, charactersIgnoringModifiers: text,
                                          isARepeat: isRepeat, keyCode: code) else { fail("Could not build AppKit key event") }
        app.sendEvent(event)
    }

    @MainActor
    private static func wait(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return predicate()
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
