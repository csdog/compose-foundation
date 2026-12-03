import AppKit
import SwiftUI

private struct SidebarHostMarkerKey: EnvironmentKey {
    static let defaultValue = "unforwarded"
}

private extension EnvironmentValues {
    var sidebarHostMarker: String {
        get { self[SidebarHostMarkerKey.self] }
        set { self[SidebarHostMarkerKey.self] = newValue }
    }
}

private struct OriginalSidebarTriggerKey: FocusedValueKey {
    typealias Value = Bool
}

private extension FocusedValues {
    var originalSidebarTrigger: Bool? {
        get { self[OriginalSidebarTriggerKey.self] }
        set { self[OriginalSidebarTriggerKey.self] = newValue }
    }
}

@MainActor
private final class ContrastState: ObservableObject {
    var parentEnvironment: EnvironmentValues?
    var railMarker = ""
    var railDirection: LayoutDirection?
    var originalTriggerFocused = false
    var backgroundFocused: String?
    var railFocused: String?
    var railVisits: [String] = []
    var backgroundDraft = ""
    var backgroundEnabled = false
    var backgroundMounts = 0
    var unrelatedActions = 0
    var accepted: [String] = []
    var requested: [String] = []
    var rejectClose = false
    @Published var hostMarker = "initial parent value"
    @Published var isOpen = false
    @Published var railFirst = ""
    @Published var railSecond = ""

    func binding(for trigger: String) -> Binding<Bool> {
        Binding(get: { self.isOpen }, set: { value in
            self.requested.append("\(trigger):\(value)")
            guard value || !self.rejectClose else { return }
            self.accepted.append("\(trigger):\(value)")
            self.isOpen = value
        })
    }
}

private struct BackgroundHost: View {
    @ObservedObject var state: ContrastState
    let rtl: Bool

    var body: some View {
        BackgroundFixture(state: state)
            .environment(\.sidebarHostMarker, state.hostMarker)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

private struct BackgroundFixture: View {
    @Environment(\.self) private var environment
    @Environment(\.isEnabled) private var enabled
    @FocusedValue(\.originalSidebarTrigger) private var originalTrigger
    @ObservedObject var state: ContrastState
    @FocusState private var focused: String?
    @State private var first = ""
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 12) {
            TextField("Background first", text: $first)
                .frame(height: 22)
                .focused($focused, equals: "first")
            TextField("Background second", text: $draft)
                .focused($focused, equals: "second")
            SidebarTrigger(isOpen: state.binding(for: "default")) { Text("Default trigger") }
                .focusedValue(\.originalSidebarTrigger, true)
            SidebarTrigger(isOpen: state.binding(for: "custom"), shortcut: KeyboardShortcut("j")) {
                Text("Custom trigger")
            }
            Button("Unrelated action") { state.unrelatedActions += 1 }
                .keyboardShortcut("l")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: focused) { _, target in state.backgroundFocused = target }
        .onChange(of: draft) { _, value in state.backgroundDraft = value }
        .onChange(of: enabled) { _, value in state.backgroundEnabled = value }
        .onChange(of: originalTrigger, initial: true) { _, value in
            state.originalTriggerFocused = value == true
        }
        .onChange(of: environment.sidebarHostMarker, initial: true) { _, _ in
            state.parentEnvironment = environment
        }
        .onAppear {
            state.backgroundMounts += 1
            state.backgroundDraft = draft
            state.backgroundEnabled = enabled
        }
    }
}

private struct RailFixture: View {
    @Environment(\.sidebarHostMarker) private var marker
    @Environment(\.layoutDirection) private var direction
    @ObservedObject var state: ContrastState
    @FocusState private var focused: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.38)
            VStack(alignment: .leading, spacing: 12) {
                Text("Sidebar").font(.headline)
                TextField("Rail first", text: $state.railFirst).focused($focused, equals: "first")
                TextField("Rail second", text: $state.railSecond).focused($focused, equals: "second")
                Spacer()
            }
            .padding()
            .frame(width: 160)
            .background(.regularMaterial)
        }
        .overlay(alignment: .topLeading) {
            // The contrast fixture knows its two trigger registrations. Product-level discovery
            // and routing from a generic Sidebar content subtree are outside this experiment.
            ZStack {
                shortcutProxy(state.binding(for: "default"), KeyboardShortcut("b"))
                shortcutProxy(state.binding(for: "custom"), KeyboardShortcut("j"))
            }
        }
        .defaultFocus($focused, "first")
        .onChange(of: marker, initial: true) { _, value in state.railMarker = value }
        .onChange(of: direction, initial: true) { _, value in state.railDirection = value }
        .onChange(of: focused) { _, target in
            state.railFocused = target
            if let target { state.railVisits.append(target) }
        }
    }

    private func shortcutProxy(_ binding: Binding<Bool>, _ shortcut: KeyboardShortcut) -> some View {
        SidebarTrigger(isOpen: binding, shortcut: shortcut) { Color.clear.frame(width: 0, height: 0) }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .focusable(false)
    }
}

private struct RailHost: View {
    let state: ContrastState
    let parentEnvironment: EnvironmentValues?

    var body: some View {
        if let parentEnvironment {
            RailFixture(state: state).environment(\.self, parentEnvironment)
        } else {
            // Keep the child NSHostingView's own environment for the negative control.
            RailFixture(state: state)
        }
    }
}

private final class KeyRailPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main @MainActor
enum MacSidebarKeyPanelContrast {
    static func main() {
        let app = NSApplication.shared
        let state = ContrastState()
        let rtl = CommandLine.arguments.contains("--rtl")
        let forwardEnvironment = !CommandLine.arguments.contains("--without-environment")
        let parent = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.contentView = NSHostingView(rootView: BackgroundHost(state: state, rtl: rtl))
        app.setActivationPolicy(.regular)
        parent.center()
        parent.makeKeyAndOrderFront(nil)
        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            parent.makeKeyAndOrderFront(nil)
            await settle(450)
            await run(state, parent: parent, rtl: rtl, forwardEnvironment: forwardEnvironment)
            exit(0)
        }
        app.run()
    }

    private static func run(_ state: ContrastState, parent: NSWindow, rtl: Bool, forwardEnvironment: Bool) async {
        guard NSApp.isFullKeyboardAccessEnabled else {
            print("INCONCLUSIVE: enable macOS Keyboard navigation to test the actual SwiftUI Button")
            exit(2)
        }
        let bounds = parent.contentLayoutRect
        await click(CGPoint(x: bounds.midX, y: bounds.maxY - 43), window: parent)
        check(state.backgroundFocused == "first", "Background click calibration failed")
        await key(48, "\t", window: parent)
        await key(7, "x", window: parent)
        check(state.backgroundFocused == "second" && state.backgroundDraft == "x",
              "Background Tab and real edit calibration failed")
        await key(37, "l", modifiers: .command, window: parent)
        check(state.unrelatedActions == 1, "Background unrelated keyboard shortcut calibration failed")
        print("CALIBRATED: background Tab, editing, and unrelated shortcut")

        for _ in 0..<8 {
            if state.originalTriggerFocused { break }
            await key(48, "\t", window: parent)
        }
        check(state.originalTriggerFocused, "Native Tab did not reach the original SidebarTrigger")
        await key(49, " ", window: parent)
        check(state.isOpen && state.requested == ["default:true"] && state.accepted == ["default:true"],
              "Native Space must open through the original SidebarTrigger: \(state.requested)")

        guard let inherited = state.parentEnvironment else {
            fatalError("The parent hosting view did not capture its environment")
        }
        check(inherited.sidebarHostMarker == state.hostMarker, "Parent environment marker must be observed first")
        let environment = forwardEnvironment ? inherited : nil
        let panel = KeyRailPanel(contentRect: parent.convertToScreen(bounds), styleMask: [.borderless],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        let host = NSHostingView(rootView: RailHost(state: state, parentEnvironment: environment))
        panel.contentView = host
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        await settle(350)
        check(NSApp.keyWindow === panel && state.backgroundEnabled && state.backgroundMounts == 1,
              "Rail must become key without disabling or remounting the background")
        let expectedMarker = forwardEnvironment ? state.hostMarker : SidebarHostMarkerKey.defaultValue
        check(state.railMarker == expectedMarker,
              "Wrong inherited key in child AppKit panel: expected \(expectedMarker), observed \(state.railMarker)")
        print("ENVIRONMENT: initial marker=\(state.railMarker.debugDescription), forwarding=\(forwardEnvironment)")
        if forwardEnvironment {
            check(state.railDirection == (rtl ? .rightToLeft : .leftToRight),
                  "Child panel lost the inherited layout direction")
        }

        await key(46, "m", window: panel)
        for modifiers: NSEvent.ModifierFlags in [[], .shift] {
            for _ in 0..<4 {
                await key(48, modifiers.contains(.shift) ? "\u{19}" : "\t", modifiers: modifiers, window: panel)
                await key(6, "z", window: panel)
            }
        }
        await key(37, "l", modifiers: .command, window: panel)
        print("RAIL: visits=\(state.railVisits), values=\(state.railFirst),\(state.railSecond)")
        check(Set(state.railVisits) == Set(["first", "second"]) &&
              state.railFirst.contains("z") && state.railSecond.contains("z"),
              "Tab and Shift+Tab must traverse and edit both controls in the key rail")
        check(state.backgroundDraft == "x" && state.unrelatedActions == 1,
              "The key rail allowed editing or an unrelated shortcut in the background")

        // Updating the capture must preserve the open rail's actual text editing destination.
        guard let railFocus = state.railFocused, let editor = panel.firstResponder as? NSTextView,
              editor.isFieldEditor else {
            fatalError("The rail needs an active native field editor before changing its environment")
        }
        let firstBeforeUpdate = state.railFirst
        let secondBeforeUpdate = state.railSecond
        state.hostMarker = "updated parent value"
        await settle(200)
        guard let updated = state.parentEnvironment else {
            fatalError("The parent hosting view did not recapture its environment")
        }
        check(updated.sidebarHostMarker == state.hostMarker, "Parent did not observe the live environment update")
        if forwardEnvironment {
            host.rootView = RailHost(state: state, parentEnvironment: updated)
        }
        await settle(200)
        check(NSApp.keyWindow === panel && panel.firstResponder === editor && state.railFocused == railFocus,
              "Updating the root changed the key panel or interrupted rail focus")
        check(state.railFirst == firstBeforeUpdate && state.railSecond == secondBeforeUpdate,
              "Updating the root discarded rail input")
        let expectedUpdatedMarker = forwardEnvironment ? state.hostMarker : expectedMarker
        check(state.railMarker == expectedUpdatedMarker,
              "Child panel failed its live environment comparison: \(state.railMarker)")
        print("ENVIRONMENT: updated marker=\(state.railMarker.debugDescription), forwarding=\(forwardEnvironment)")
        await key(46, "m", window: panel)
        let firstDelta = state.railFirst.count - firstBeforeUpdate.count
        let secondDelta = state.railSecond.count - secondBeforeUpdate.count
        check(firstDelta == (railFocus == "first" ? 1 : 0) &&
              secondDelta == (railFocus == "second" ? 1 : 0) && state.backgroundDraft == "x",
              "The live environment update interrupted rail editing")

        state.rejectClose = true
        await key(11, "b", modifiers: .command, window: panel)
        check(state.isOpen && state.requested == ["default:true", "default:false"] && state.accepted == ["default:true"],
              "Default shortcut must call only its original setter and respect rejection: \(state.requested)")
        state.rejectClose = false
        await key(38, "j", modifiers: .command, window: panel)
        check(!state.isOpen && state.requested == ["default:true", "default:false", "custom:false"] &&
              state.accepted == ["default:true", "custom:false"],
              "Custom shortcut must close through its original setter exactly once: \(state.requested)")

        parent.removeChildWindow(panel)
        panel.orderOut(nil)
        parent.makeKeyAndOrderFront(nil)
        await settle(200)
        check(state.backgroundMounts == 1 && state.backgroundDraft == "x" && state.backgroundEnabled,
              "Closing must preserve draft, mounted state, and enabled environment")
        check(parent.isKeyWindow && state.originalTriggerFocused,
              "Parent key window did not resume the original trigger after the child closed")
        await key(49, " ", window: parent)
        check(state.isOpen && state.requested.last == "default:true" && state.requested.count == 4,
              "Space after child teardown must reactivate the original trigger without Tab or a click")
        state.isOpen = false
        await click(CGPoint(x: bounds.midX, y: bounds.maxY - 43), window: parent)
        await key(48, "\t", window: parent)
        await key(16, "y", window: parent)
        check(state.backgroundFocused == "second" && state.backgroundDraft.contains("y"),
              "Background Tab and edits must resume after the rail closes")
        print("PASS: child key panel, environment forwarding=\(forwardEnvironment), original trigger Space reopens, RTL=\(rtl)")
    }

    private static func click(_ point: CGPoint, window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else {
                fatalError("Could not create mouse event")
            }
            NSApp.postEvent(event, atStart: false)
            await settle(130)
        }
    }

    private static func key(
        _ code: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = [], window: NSWindow
    ) async {
        check(NSApp.keyWindow === window, "Key event \(code) requires its real key window")
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: text, charactersIgnoringModifiers: code == 48 ? "\t" : text,
                                               isARepeat: false, keyCode: code) else {
                fatalError("Could not create key event")
            }
            NSApp.postEvent(event, atStart: false)
        }
        await settle(130)
    }

    private static func settle(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static func check(_ result: Bool, _ message: String) {
        guard result else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
