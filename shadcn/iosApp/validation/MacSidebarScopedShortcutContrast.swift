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

// A test-only variant of Sheet's transaction marker. The host accepts the shortcut only
// when its own binding actually presents in the same transaction as this trigger.
@MainActor
private struct SidebarOpening {
    let owner: ObjectIdentifier
    let shortcut: KeyboardShortcut
    let close: @MainActor () -> Void
}

private struct SidebarOpeningKey: TransactionKey {
    static let defaultValue: SidebarOpening? = nil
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
    var isOpen = false
    var renderedPresentations: [Bool] = []
    var opening: SidebarOpening?
    var setPresented: ((Bool) -> Void)?
    @Published var railFirst = ""
    @Published var railSecond = ""

    func requestClose(_ source: String) {
        requested.append("\(source):false")
        guard !rejectClose else { return }
        accepted.append("\(source):false")
        setPresented?(false)
    }

    func binding(
        for trigger: String, shortcut: KeyboardShortcut? = nil, presenting presented: Binding<Bool>
    ) -> Binding<Bool> {
        let original = Binding(get: { presented.wrappedValue }, set: { value, transaction in
            self.requested.append("\(trigger):\(value)")
            guard value || !self.rejectClose else { return }
            self.accepted.append("\(trigger):\(value)")
            presented.transaction(transaction).wrappedValue = value
        })
        return Binding(get: { original.wrappedValue }, set: { value, transaction in
            if value, let shortcut {
                let opening = SidebarOpening(owner: ObjectIdentifier(self), shortcut: shortcut) {
                    original.wrappedValue = false
                }
                var transaction = transaction
                transaction[SidebarOpeningKey.self] = opening
                withTransaction(transaction) {
                    original.transaction(transaction).wrappedValue = true
                }
            } else {
                original.transaction(transaction).wrappedValue = value
            }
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
    @State private var presented = false

    var body: some View {
        VStack(spacing: 12) {
            TextField("Background first", text: $first)
                .frame(height: 22)
                .focused($focused, equals: "first")
            TextField("Background second", text: $draft)
                .focused($focused, equals: "second")
            SidebarTrigger(isOpen: state.binding(for: "default", shortcut: KeyboardShortcut("b"),
                                                  presenting: $presented)) {
                Text("Default trigger")
            }
            .focusedValue(\.originalSidebarTrigger, true)
            SidebarTrigger(isOpen: state.binding(for: "custom", shortcut: KeyboardShortcut("j"),
                                                  presenting: $presented), shortcut: KeyboardShortcut("j")) {
                Text("Custom trigger")
            }
            Button("Unrelated action") { state.unrelatedActions += 1 }
                .keyboardShortcut("l")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transaction(value: presented) { transaction in
            let opening = transaction[SidebarOpeningKey.self]
            state.opening = presented && opening?.owner == ObjectIdentifier(state) ? opening : nil
        }
        .onChange(of: presented) { _, value in
            state.isOpen = value
            state.renderedPresentations.append(value)
            // A closed presentation owns no shortcut, even when its subtree's transaction
            // transform is skipped. The transaction marker is only needed for attribution.
            if !value { state.opening = nil }
        }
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
            let presented = $presented
            state.setPresented = { presented.wrappedValue = $0 }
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
    let opening: SidebarOpening?
    let start: Bool

    var body: some View {
        ZStack(alignment: start ? .leading : .trailing) {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture { state.requestClose("backdrop") }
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
            ZStack {
                shortcutProxy(KeyboardShortcut.cancelAction) { state.requestClose("escape") }
                if let opening {
                    shortcutProxy(opening.shortcut, action: opening.close)
                }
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

    private func shortcutProxy(_ shortcut: KeyboardShortcut, action: @escaping @MainActor () -> Void) -> some View {
        Button { action() } label: { Color.clear.frame(width: 0, height: 0) }
            .keyboardShortcut(shortcut)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .focusable(false)
    }
}

private struct RailHost: View {
    let state: ContrastState
    let parentEnvironment: EnvironmentValues
    let opening: SidebarOpening?
    let start: Bool

    var body: some View {
        RailFixture(state: state, opening: opening, start: start)
            .environment(\.self, parentEnvironment)
    }
}

private final class KeyRailPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main @MainActor
enum MacSidebarScopedShortcutContrast {
    static func main() {
        let app = NSApplication.shared
        let state = ContrastState()
        let rtl = CommandLine.arguments.contains("--rtl")
        let start = CommandLine.arguments.contains("--start")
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
            await run(state, parent: parent, rtl: rtl, start: start)
            exit(0)
        }
        app.run()
    }

    private static func run(_ state: ContrastState, parent: NSWindow, rtl: Bool, start: Bool) async {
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
        guard let opening = state.opening else {
            fatalError("The presentation did not receive the real default trigger's transaction marker")
        }
        let panel = KeyRailPanel(contentRect: parent.convertToScreen(bounds), styleMask: [.borderless],
                                 backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        let host = NSHostingView(rootView: RailHost(state: state, parentEnvironment: inherited, opening: opening, start: start))
        panel.contentView = host
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        await settle(350)
        check(NSApp.keyWindow === panel && state.backgroundEnabled && state.backgroundMounts == 1,
              "Rail must become key without disabling or remounting the background")
        let expectedMarker = state.hostMarker
        check(state.railMarker == expectedMarker,
              "Wrong inherited key in child AppKit panel: expected \(expectedMarker), observed \(state.railMarker)")
        check(state.railDirection == (rtl ? .rightToLeft : .leftToRight),
              "Child panel lost the inherited layout direction")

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
        host.rootView = RailHost(state: state, parentEnvironment: updated, opening: opening, start: start)
        await settle(200)
        check(NSApp.keyWindow === panel && panel.firstResponder === editor && state.railFocused == railFocus,
              "Updating the root changed the key panel or interrupted rail focus")
        check(state.railFirst == firstBeforeUpdate && state.railSecond == secondBeforeUpdate,
              "Updating the root discarded rail input")
        check(state.railMarker == state.hostMarker,
              "Child panel failed its live environment comparison: \(state.railMarker)")
        await key(46, "m", window: panel)
        let firstDelta = state.railFirst.count - firstBeforeUpdate.count
        let secondDelta = state.railSecond.count - secondBeforeUpdate.count
        check(firstDelta == (railFocus == "first" ? 1 : 0) &&
              secondDelta == (railFocus == "second" ? 1 : 0) && state.backgroundDraft == "x",
              "The live environment update interrupted rail editing")

        parent.setContentSize(NSSize(width: 392, height: 324))
        let resized = parent.contentLayoutRect
        panel.setFrame(parent.convertToScreen(resized), display: true)
        await settle(200)
        check(panel.contentView?.bounds.width == resized.width && panel.contentView?.bounds.height == resized.height,
              "The panel must track the resized compact content bounds")
        check(NSApp.keyWindow === panel && panel.firstResponder === editor && state.railFocused == railFocus &&
              state.backgroundMounts == 1 && state.backgroundDraft == "x",
              "Resizing within compact width changed the key window, editing control, or mounted background")

        await key(38, "j", modifiers: .command, window: panel)
        check(state.isOpen && state.requested == ["default:true"],
              "An unopened shortcut reached another parent trigger: \(state.requested)")
        state.rejectClose = true
        await key(11, "b", modifiers: .command, window: panel)
        check(state.isOpen && state.requested == ["default:true", "default:false"] && state.accepted == ["default:true"],
              "Default shortcut must call only its original setter and respect rejection: \(state.requested)")
        await key(53, "\u{1b}", window: panel)
        check(state.isOpen && state.requested.last == "escape:false" && state.accepted == ["default:true"],
              "Escape must respect rejection by the presentation setter: \(state.requested)")
        check(NSApp.keyWindow === panel && panel.firstResponder === editor,
              "A vetoed dismissal must preserve the native rail editor")
        state.rejectClose = false
        await key(53, "\u{1b}", window: panel)
        check(state.requested == ["default:true", "default:false", "escape:false", "escape:false"] &&
              state.accepted == ["default:true", "escape:false"],
              "Accepted Escape must reach the original presentation setter exactly once: " +
              "requested=\(state.requested), accepted=\(state.accepted)")
        await assertClosed(state, from: "Escape", rendered: [true, false])

        detach(panel, from: parent)
        await settle(200)
        check(state.backgroundMounts == 1 && state.backgroundDraft == "x" && state.backgroundEnabled,
              "Closing must preserve draft, mounted state, and enabled environment")
        check(parent.isKeyWindow && state.originalTriggerFocused,
              "The parent did not return focus to the real opening trigger")
        await key(49, " ", window: parent)
        check(state.isOpen && state.requested.last == "default:true" && state.requested.count == 5,
              "Space after Escape must reactivate the original trigger without Tab or a click")
        guard let reopened = state.opening else { fatalError("Space did not supply a fresh opening marker") }
        host.rootView = RailHost(state: state, parentEnvironment: updated, opening: reopened, start: start)
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        await settle(220)

        // The panel fills the resized host. Physical placement must follow logical start/end.
        let railOnLeft = start != rtl
        let y = resized.height - 64
        await click(CGPoint(x: railOnLeft ? 36 : resized.width - 36, y: y), window: panel)
        check(state.isOpen && state.requested.count == 5, "Clicking the rail reached its backdrop")
        await click(CGPoint(x: railOnLeft ? resized.width - 36 : 36, y: y), window: panel)
        check(state.requested.count == 6 && state.requested.last == "backdrop:false" &&
              state.accepted == ["default:true", "escape:false", "default:true", "backdrop:false"],
              "Clicking the logical backdrop must reach the presentation setter exactly once: " +
              "requested=\(state.requested), accepted=\(state.accepted)")
        await assertClosed(state, from: "Backdrop", rendered: [true, false, true, false])
        detach(panel, from: parent)
        await settle(230)
        check(parent.isKeyWindow && state.originalTriggerFocused,
              "Closing by backdrop did not return focus to the real trigger")

        await key(38, "j", modifiers: .command, window: parent)
        guard state.isOpen, state.requested.last == "custom:true", let customOpening = state.opening else {
            fatalError("The custom trigger did not supply its own fresh marker")
        }
        host.rootView = RailHost(state: state, parentEnvironment: updated, opening: customOpening, start: start)
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        await settle(220)
        let requestCount = state.requested.count
        await key(11, "b", modifiers: .command, window: panel)
        check(state.isOpen && state.requested.count == requestCount, "The last default shortcut leaked into a new opening")
        await key(38, "j", modifiers: .command, window: panel)
        check(state.requested.last == "custom:false" && state.requested.count == requestCount + 1 &&
              state.accepted == ["default:true", "escape:false", "default:true", "backdrop:false",
                                 "custom:true", "custom:false"],
              "The custom shortcut must use its original setter exactly once: " +
              "requested=\(state.requested), accepted=\(state.accepted)")
        await assertClosed(state, from: "Custom shortcut", rendered: [true, false, true, false, true, false])
        detach(panel, from: parent)
        await settle(200)

        state.setPresented?(true)
        await settle(200)
        check(state.isOpen && state.opening == nil, "A programmatic open inherited an old trigger marker")
        state.setPresented?(false)
        await settle(180)
        await click(CGPoint(x: resized.midX, y: resized.maxY - 43), window: parent)
        await key(48, "\t", window: parent)
        await key(16, "y", window: parent)
        check(state.backgroundFocused == "second" && state.backgroundDraft.contains("y"),
              "Background Tab and edits must resume after the rail closes")
        print("PASS: scoped real trigger, original setter, backdrop/Escape, compact resize, RTL=\(rtl), start=\(start)")
    }

    private static func assertClosed(_ state: ContrastState, from source: String, rendered expected: [Bool]) async {
        // The AppKit action can finish before the parent SwiftUI graph observes its update.
        for _ in 0..<15 {
            guard state.isOpen else { break }
            await settle(50)
        }
        check(!state.isOpen && state.renderedPresentations == expected,
              "\(source) setter was accepted, but the parent did not render one close: " +
              "isOpen=\(state.isOpen), rendered=\(state.renderedPresentations), " +
              "presentationBinding=\(state.setPresented != nil), keyWindow=\(String(describing: NSApp.keyWindow))")
        check(state.opening == nil, "\(source) rendered a close, but the shortcut marker remained")
        print("CLOSED: \(source), rendered=\(state.renderedPresentations), shortcut captured=\(state.opening != nil)")
    }

    private static func detach(_ panel: NSPanel, from parent: NSWindow) {
        parent.removeChildWindow(panel)
        panel.orderOut(nil)
        parent.makeKeyAndOrderFront(nil)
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
