import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    @Published var deferredTriggerFocus = false
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var swiftUIReduceMotion: Bool?
    var closeID: UUID?

    func trace(_ event: String) {
        let responder = NSApp.keyWindow?.firstResponder
        let respondent = responder.map { String(describing: type(of: $0)) } ?? "none"
        let fieldEditor = (responder as? NSTextView)?.isFieldEditor == true
        let time = ProcessInfo.processInfo.systemUptime
        print("RTL FOCUS \(time) \(event) presented=\(presented) focused=\(triggerFocused) " +
              "fieldEditor=\(fieldEditor) responder=\(respondent) dismissals=\(dismissals)")
    }
}

@available(macOS 14, *)
private struct BackdropTriggerProbe: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject var state: PresentationResult
    let restore: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isEnabled, initial: true) { _, enabled in
                state.trace("trigger enabled=\(enabled)")
                restoreIfReady()
            }
            .onChange(of: state.deferredTriggerFocus) { _, _ in restoreIfReady() }
    }

    private func restoreIfReady() {
        guard isEnabled, !state.presented, state.deferredTriggerFocus else { return }
        state.deferredTriggerFocus = false
        state.trace("enabled trigger requests focus")
        restore()
    }
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case drawerNova = "drawer-nova"
    case drawerRhea = "drawer-rhea"
    case dialogCentered = "dialog-centered"
    case sheetTrailing = "sheet-trailing"
    case sheetLeading = "sheet-leading"
    case sheetTop = "sheet-top"
    case sheetBottom = "sheet-bottom"
    case sheetRTL = "sheet-rtl"

    var sheetEdge: Edge {
        switch self {
        case .sheetLeading: return .leading
        case .sheetTop: return .top
        case .sheetBottom: return .bottom
        default: return .trailing
        }
    }
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    #if PR57_CLOSE_FOCUS_TRACE
    @FocusedValue(\.pr57CloseID) private var closeID
    #endif

    var body: some View {
        #if PR57_CLOSE_FOCUS_TRACE
        presentation.onChange(of: closeID, initial: true) { _, id in
            state.closeID = id
            state.trace("native Close focus=\(String(describing: id))")
        }
        #else
        presentation
        #endif
    }

    @ViewBuilder private var presentation: some View {
        switch kind {
        case .drawer:
            trigger.modifier(FoundationDrawer(isPresented: $state.presented, title: "Audit drawer", onDismiss: dismissed) {
                content
            })
        case .drawerNova, .drawerRhea:
            trigger.modifier(FoundationDrawer(
                isPresented: $state.presented, title: "Audit drawer", description: "A footer-close layout",
                closeTitle: "Cancel", onDismiss: dismissed
            ) {
                content
            })
            .foundationTheme(FoundationTheme(preset: kind == .drawerNova ? .nova : .rhea))
        case .dialog:
            trigger.modifier(FoundationDialog(isPresented: $state.presented, title: "Audit dialog", onDismiss: dismissed) {
                content
            })
        case .dialogCentered:
            trigger.modifier(FoundationDialog(
                isPresented: $state.presented, title: "Audit dialog", description: "A centered layout",
                presentation: .centered, onDismiss: dismissed
            ) {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
            })
        case .sheetTrailing, .sheetLeading, .sheetTop, .sheetBottom, .sheetRTL:
            trigger.modifier(FoundationSheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    FoundationInput("الاسم", text: $state.name)
                        .foundationTheme(FoundationTheme(preset: .nova))
                } else {
                    TextField("Name", text: $state.name)
                        .textFieldStyle(.plain)
                        .frame(height: 44)
                }
            }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
        case .sheet:
            trigger.modifier(FoundationSheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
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
                    state.trace("trigger focus=\(value)")
                }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.presented = true
                    return .handled
                }
                .modifier(BackdropTriggerProbe(state: state, restore: { focused = true }))
            Button("Background action") { state.backgroundActivations += 1 }
            Spacer()
        }
        .frame(width: 420, height: 330)
        .onAppear { state.swiftUIReduceMotion = reduceMotion }
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private func dismissed() {
        state.dismissals += 1
        state.trace("caller onDismiss")
        if kind == .sheetRTL, state.dismissals == 3, CommandLine.arguments.contains("--live-trigger-focus") {
            state.deferredTriggerFocus = true
        } else {
            focused = true
        }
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
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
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
            let systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            print("macOS Reduce Motion system=\(systemReduceMotion), SwiftUI=\(String(describing: state.swiftUIReduceMotion))")
            guard state.swiftUIReduceMotion == systemReduceMotion else {
                fail("The AppKit and SwiftUI motion settings disagree", state)
            }

            state.presented = true
            let initialCloseOnly = CommandLine.arguments.contains("--initial-close-only")
            if CommandLine.arguments.contains("--wait-for-close-focus") {
                guard await waitUntil({ state.closeID != nil && window.isKeyWindow }) else {
                    fail("The initial Close did not acquire native focus", state)
                }
            } else {
                try? await Task.sleep(for: .milliseconds(350))
            }
            let initialReturnMonitor =
                initialCloseOnly ? NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                    if event.keyCode == 36, event.windowNumber == window.windowNumber {
                        let phase = event.type == .keyDown ? "down" : "up"
                        state.trace("initial Return delivered phase=\(phase) keyWindow=\(window.isKeyWindow)")
                    }
                    return event
                } : nil
            defer { if let initialReturnMonitor { NSEvent.removeMonitor(initialReturnMonitor) } }
            state.trace("before initial Return, Close focus=\(String(describing: state.closeID))")
            press(36, "\r", app: app, queuedTo: initialCloseOnly ? window : nil)
            guard await waitUntil({ !state.presented && state.dismissals == 1 && state.triggerFocused && window.isKeyWindow }) else {
                fail("Return did not dismiss from initial focus or did not restore the trigger", state)
            }
            print("PASS: \(kind.rawValue) Return dismisses from initial focus and restores the trigger")
            if initialCloseOnly { exit(0) }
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
            if kind == .dialogCentered || kind == .sheetTrailing || kind == .sheetRTL {
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else { fail("Could not reopen the presentation", state) }
                try? await Task.sleep(for: .milliseconds(300))
                let field = kind == .dialogCentered ? NSPoint(x: 85, y: 134) : NSPoint(x: 205, y: 225)
                click(field, app: app)
                try? await Task.sleep(for: .milliseconds(120))
                if kind == .sheetRTL {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                        fail("The RTL input did not activate its native field editor", state)
                    }
                    editor.setSelectedRange(NSRange(location: state.name.utf16.count, length: 0))
                    press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!), app: app)
                }
                press(0, "a", app: app)
                guard await waitUntil({
                    state.presented && (kind == .sheetRTL ? state.name == "Pedrao" : state.name.contains("a"))
                }) else {
                    fail("The form did not accept typed text at the expected cursor position", state)
                }
                let backdrop = NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10)
                state.trace("before backdrop")
                var backdropPhases: [NSEvent.EventType] = []
                let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                    if event.windowNumber == window.windowNumber, event.locationInWindow == backdrop {
                        backdropPhases.append(event.type)
                        state.trace("backdrop AppKit phase=\(event.type.rawValue) keyWindow=\(window.isKeyWindow)")
                    }
                    return event
                }
                defer { if let monitor { NSEvent.removeMonitor(monitor) } }
                click(backdrop, app: app)
                if kind == .sheetTrailing {
                    click(backdrop, app: app)
                }
                guard await waitUntil({ !state.presented && state.dismissals == 3 }),
                      backdropPhases.contains(.leftMouseDown), backdropPhases.contains(.leftMouseUp) else {
                    fail("The native backdrop click did not dismiss exactly once", state)
                }
                let focusObserved = await waitUntil({ state.triggerFocused })
                if kind == .sheetTrailing {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard state.dismissals == 3 && state.backgroundActivations == 0 else {
                        fail("Repeated backdrop taps must dismiss once without activating the background", state)
                    }
                }
                let queuedKey = CommandLine.arguments.contains("--queued-trigger-key")
                let reopenCode: UInt16 = 2
                var receivedKeyPhases: [NSEvent.EventType] = []
                let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                    if event.keyCode == reopenCode, event.windowNumber == window.windowNumber {
                        receivedKeyPhases.append(event.type)
                        let phase = event.type == .keyDown ? "down" : "up"
                        state.trace("reopen AppKit key=\(event.keyCode) phase=\(phase) keyWindow=\(window.isKeyWindow)")
                    }
                    return event
                }
                defer { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }
                press(reopenCode, "d", app: app, queuedTo: queuedKey ? window : nil)
                let delivered = await waitUntil {
                    receivedKeyPhases.contains(.keyDown) && receivedKeyPhases.contains(.keyUp)
                }
                guard delivered else { fail("The native reopen key did not reach the owner window in both phases", state) }
                guard await waitUntil({ state.presented }) else {
                    fail("The trigger did not receive the keyboard after backdrop dismissal, focusObserved=\(focusObserved)", state)
                }
                state.trace("native D reopened, previous trigger focus observed=\(focusObserved)")
                guard focusObserved else { fail("The reopening trigger did not report restored focus", state) }
                try? await Task.sleep(for: .milliseconds(350))
                press(53, "\u{1b}", app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 4 && state.triggerFocused }) else {
                    fail("The presentation did not restore focus after reopening and pressing Escape", state)
                }
                print("PASS: \(kind.rawValue) accepts form input, dismisses by backdrop, reopens by keyboard, and closes again")
            }
            exit(0)
        }
        app.run()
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
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals), firstResponder=\(String(describing: NSApp.keyWindow?.firstResponder))")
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
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication, queuedTo owner: NSWindow? = nil) {
        guard let window = owner ?? app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            if owner == nil {
                app.sendEvent(event)
            } else {
                app.postEvent(event, atStart: false)
            }
        }
    }
}
