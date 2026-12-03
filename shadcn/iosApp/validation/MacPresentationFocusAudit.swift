import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    @Published var pendingTriggerFocus = false
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var centeredFieldVisible = false
    weak var backgroundActionView: NSView?
    var restoresFocusOnLiveTrigger = false
    private let start = ProcessInfo.processInfo.systemUptime
    private var focusTrace: [String] = []

    func recordFocus(_ event: String) {
        let responder = NSApp.keyWindow?.firstResponder
        let responderName = responder.map { String(describing: type(of: $0)) } ?? "none"
        let fieldEditor = (responder as? NSTextView)?.isFieldEditor ?? false
        let elapsed = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - start)
        focusTrace.append("\(elapsed)s \(event), firstResponder=\(responderName), fieldEditor=\(fieldEditor)")
    }

    func printFocusTrace() {
        for entry in focusTrace { print("FOCUS \(entry)") }
    }
}

@available(macOS 14, *)
@MainActor
private struct TriggerFocusProbe: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject var state: PresentationResult
    let restoreFocus: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                state.recordFocus("trigger appeared, enabled=\(isEnabled)")
                restoreIfReady()
            }
            .onDisappear { state.recordFocus("trigger disappeared") }
            .onChange(of: isEnabled) { _, value in
                state.recordFocus("trigger enabled changed to \(value)")
                restoreIfReady()
            }
            .onChange(of: state.pendingTriggerFocus) { _, _ in restoreIfReady() }
    }

    private func restoreIfReady() {
        guard isEnabled, state.pendingTriggerFocus else { return }
        state.recordFocus("enabled trigger sets focus from live view")
        state.pendingTriggerFocus = false
        restoreFocus()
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
private struct BackgroundActionAnchor: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        let view = NoninteractiveAnchor()
        state.backgroundActionView = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        state.backgroundActionView = view
    }

    private final class NoninteractiveAnchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @Environment(\.foundationTheme) private var theme
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    let verifiesBackgroundHitTesting: Bool
    @FocusState private var focused: Bool

    @ViewBuilder var body: some View {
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
                    .onAppear { state.centeredFieldVisible = true }
                    .onDisappear {
                        state.centeredFieldVisible = false
                        state.recordFocus("dialog field disappeared")
                    }
            })
            .foundationTheme(verifiesBackgroundHitTesting ? FoundationTheme(preset: .nova) : theme)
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
                    state.recordFocus("triggerFocus changed to \(value)")
                }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.presented = true
                    return .handled
                }
                .modifier(TriggerFocusProbe(state: state) { focused = true })
            Button("Background action") { state.backgroundActivations += 1 }
                .background {
                    if verifiesBackgroundHitTesting {
                        BackgroundActionAnchor(state: state)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            Spacer()
        }
        .frame(width: 420, height: 330)
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private func dismissed() {
        state.dismissals += 1
        if state.restoresFocusOnLiveTrigger && state.dismissals == 3 {
            state.recordFocus("onDismiss #3 requests focus from live trigger")
            state.pendingTriggerFocus = true
            return
        }
        state.recordFocus("onDismiss #\(state.dismissals) before setting triggerFocus (\(focused))")
        focused = true
        state.recordFocus("onDismiss #\(state.dismissals) after setting triggerFocus (\(focused))")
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
        state.restoresFocusOnLiveTrigger = CommandLine.arguments.contains("--restore-on-live-trigger")
        let dismissesProgrammatically = CommandLine.arguments.contains("--dismiss-after-editing")
        let tracesFocus = CommandLine.arguments.contains("--trace-focus")
        let verifiesBackgroundHitTesting = CommandLine.arguments.contains("--check-centered-background-hit-testing")
        guard !verifiesBackgroundHitTesting || kind == .dialogCentered else {
            fail("Background hit testing requires dialog-centered", state)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        window.contentView = NSHostingView(rootView: PresentationProbe(
            state: state, kind: kind, verifiesBackgroundHitTesting: verifiesBackgroundHitTesting
        )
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

            if verifiesBackgroundHitTesting {
                await verifyCenteredBackgroundHitTesting(state, in: window, app: app)
                if tracesFocus { state.printFocusTrace() }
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
                if dismissesProgrammatically {
                    state.recordFocus("programmatically dismissing after editing")
                    foundationEndEditingBeforeBackdropDismissal()
                    state.presented = false
                } else {
                    state.recordFocus("posting backdrop click after editing")
                    click(NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10), app: app)
                }
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }) else {
                    fail("Dismissal after editing did not restore the trigger", state)
                }
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else {
                    fail("The trigger did not receive the keyboard after backdrop dismissal", state)
                }
                try? await Task.sleep(for: .milliseconds(350))
                press(53, "\u{1b}", app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 4 && state.triggerFocused }) else {
                    fail("The presentation did not restore focus after reopening and pressing Escape", state)
                }
                guard state.backgroundActivations == 0 else {
                    fail("The dismissal or reopening activated background content", state)
                }
                let dismissal = dismissesProgrammatically ? "programmatic dismissal" : "backdrop dismissal"
                print("PASS: \(kind.rawValue) accepts form input and \(dismissal)")
            }
            if tracesFocus { state.printFocusTrace() }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyCenteredBackgroundHitTesting(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication
    ) async {
        guard await waitUntil({ backgroundActionPoint(state, in: window) != nil }),
              let point = backgroundActionPoint(state, in: window) else {
            fail("Could not locate the Background action in the audit window", state)
        }
        print("Nova Dialog background action in window coordinates: \(point)")

        click(point, app: app)
        guard await waitUntil({ state.backgroundActivations == 1 && !state.presented && state.dismissals == 0 }) else {
            fail("The measured point did not activate the initially unshielded Background action", state)
        }

        state.presented = true
        guard await waitUntil({ state.presented && state.centeredFieldVisible && window.isKeyWindow }) else {
            fail("The centered Nova Dialog did not open", state)
        }
        guard backgroundActionPoint(state, in: window) == point else {
            fail("The open Dialog changed the Background action's measured window point", state)
        }
        click(point, app: app)
        guard await waitUntil({
            !state.presented && !state.centeredFieldVisible && state.dismissals == 1
                && state.backgroundActivations == 1 && state.triggerFocused && window.isKeyWindow
        }) else {
            fail("The backdrop did not close once without activating the covered Background action", state)
        }

        guard backgroundActionPoint(state, in: window) == point else {
            fail("Background action no longer occupies the original click point", state)
        }
        click(point, app: app)
        guard await waitUntil({
            state.backgroundActivations == 2 && !state.presented && state.dismissals == 1 && window.isKeyWindow
        }) else {
            fail("The same point did not activate the Background action exactly once after dismissal", state)
        }

        // A mouse click on another control may move focus. If it did, use keyboard navigation to return.
        if !state.triggerFocused {
            press(48, "\t", app: app)
            guard await waitUntil({ state.triggerFocused && window.isKeyWindow }) else {
                fail("Tab did not return focus from the Background action to the dialog trigger", state)
            }
        }
        press(2, "d", app: app)
        guard await waitUntil({ state.presented && state.centeredFieldVisible && window.isKeyWindow }) else {
            fail("The original trigger did not reopen Nova Dialog by keyboard", state)
        }
        press(53, "\u{1b}", app: app)
        guard await waitUntil({
            !state.presented && !state.centeredFieldVisible && state.dismissals == 2
                && state.backgroundActivations == 2 && state.triggerFocused && window.isKeyWindow
        }) else {
            fail("The reopened Nova Dialog did not close and restore focus once", state)
        }
        print("PASS: Nova Dialog backdrop protects the background only while open and allows keyboard reopening")
    }

    @MainActor
    private static func backgroundActionPoint(_ state: PresentationResult, in window: NSWindow) -> NSPoint? {
        guard let view = state.backgroundActionView, view.window === window, !view.bounds.isEmpty,
              let host = window.contentView else { return nil }
        let center = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let point = view.convert(center, to: nil)
        return host.convert(host.bounds, to: nil).contains(point) ? point : nil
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
        state.printFocusTrace()
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals), backgroundActivations=\(state.backgroundActivations), firstResponder=\(String(describing: NSApp.keyWindow?.firstResponder))")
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
