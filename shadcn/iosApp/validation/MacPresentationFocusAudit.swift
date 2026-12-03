import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false {
        didSet { if oldValue && !presented { didWriteDismissal?() } }
    }
    var didWriteDismissal: (() -> Void)?
    @Published var name = "Pedro"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var rtlPanelAppearances = 0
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

    #if SHEET_BACKDROP_WINDOW_AB
    case sheetRTLBackdropControl = "sheet-rtl-backdrop-control"
    #endif

    var checksBackdropWindow: Bool {
        if self == .sheetRTL { return true }
        #if SHEET_BACKDROP_WINDOW_AB
        return self == .sheetRTLBackdropControl
        #else
        return false
        #endif
    }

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
            })
        case .sheetTrailing, .sheetLeading, .sheetTop, .sheetBottom, .sheetRTL:
            trigger.modifier(FoundationSheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    rtlInput
                } else {
                    TextField("Name", text: $state.name)
                        .textFieldStyle(.plain)
                        .frame(height: 44)
                }
            }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
        #if SHEET_BACKDROP_WINDOW_AB
        case .sheetRTLBackdropControl:
            trigger.modifier(BackdropControlSheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: .trailing, onDismiss: dismissed
            ) {
                rtlInput
            }.maximumPanelHeight(330))
            .environment(\.layoutDirection, .rightToLeft)
        #endif
        case .sheet:
            trigger.modifier(FoundationSheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var rtlInput: some View {
        FoundationInput("الاسم", text: $state.name)
            .foundationTheme(FoundationTheme(preset: .nova))
            .onAppear { state.rtlPanelAppearances += 1 }
    }

    private var trigger: some View {
        VStack {
            Button("Open \(kind.rawValue)") { state.presented = true }
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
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

    private func dismissed() {
        state.dismissals += 1
        focused = true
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
        let verifiesBackdropWindow = CommandLine.arguments.contains("--check-sheet-backdrop-window")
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

            if verifiesBackdropWindow {
                guard kind.checksBackdropWindow else { fail("The two-window probe requires an RTL Sheet", state) }
                await verifySheetBackdropWindow(state, in: window, app: app)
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
            if kind == .dialogCentered || kind == .sheetTrailing || kind.checksBackdropWindow {
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else { fail("Could not reopen the presentation", state) }
                try? await Task.sleep(for: .milliseconds(300))
                let field = kind == .dialogCentered ? NSPoint(x: 85, y: 134) : NSPoint(x: 205, y: 225)
                click(field, app: app)
                try? await Task.sleep(for: .milliseconds(120))
                if kind.checksBackdropWindow {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                        fail("The RTL input did not activate its native field editor", state)
                    }
                    editor.setSelectedRange(NSRange(location: state.name.utf16.count, length: 0))
                    press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!), app: app)
                }
                press(0, "a", app: app)
                guard await waitUntil({
                    state.presented && (kind.checksBackdropWindow ? state.name == "Pedrao" : state.name.contains("a"))
                }) else {
                    fail("The form did not accept typed text at the expected cursor position", state)
                }
                let backdrop = NSPoint(x: kind.checksBackdropWindow ? 410 : 10, y: 10)
                click(backdrop, app: app)
                if kind == .sheetTrailing {
                    click(backdrop, app: app)
                }
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }) else {
                    fail("The backdrop did not dismiss and restore the trigger", state)
                }
                if kind == .sheetTrailing {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard state.dismissals == 3 && state.backgroundActivations == 0 else {
                        fail("Repeated backdrop taps must dismiss once without activating the background", state)
                    }
                }
                if kind.checksBackdropWindow {
                    await verifyRTLReopenAfterBackdrop(state, in: window, app: app)
                    print("PASS: \(kind.rawValue) accepts form input, dismisses by backdrop and reopens by keyboard")
                } else if kind == .sheetTrailing {
                    press(2, "d", app: app)
                    guard await waitUntil({ state.presented }) else {
                        fail("The restored trigger did not reopen with the keyboard after backdrop dismissal", state)
                    }
                    print("PASS: \(kind.rawValue) accepts form input, dismisses by backdrop and reopens by keyboard")
                } else {
                    print("PASS: \(kind.rawValue) accepts form input and backdrop dismissal")
                }
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyRTLReopenAfterBackdrop(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication
    ) async {
        let previousAppearances = state.rtlPanelAppearances
        press(2, "d", app: app)
        guard await waitUntil({ state.presented && state.dismissals == 3 }) else {
            fail("The RTL Sheet trigger did not receive its key after backdrop dismissal", state)
        }
        guard await waitUntil({
            state.rtlPanelAppearances > previousAppearances && !state.triggerFocused && window.isKeyWindow
        }) else {
            fail("The reopened RTL Sheet did not mount and take focus from its trigger", state)
        }

        func focusedLabel() -> String? {
            let focus = (app as? any NSAccessibilityProtocol)?.accessibilityApplicationFocusedUIElement()
            return (focus as? any NSAccessibilityProtocol)?.accessibilityLabel()
        }

        if await waitUntil({ focusedLabel() == "Close" }, attempts: 25) {
            print("RTL_REOPEN_READY focus=close-button")
        } else {
            // Some AppKit sessions do not expose the SwiftUI focused node. Prove
            // native keyboard routing inside the mounted panel with its text editor.
            let label = focusedLabel() ?? "unavailable"
            press(48, "\t", app: app)
            guard await waitUntil({
                window.isKeyWindow && (window.firstResponder as? NSTextView)?.isFieldEditor == true
            }) else {
                fail("The reopened RTL Sheet did not expose Close or route Tab into its editor (AX focus: \(label))", state)
            }
            print("RTL_REOPEN_READY focus=panel-editor ax=\(label)")
        }
        guard state.presented && state.dismissals == 3 && window.isKeyWindow else {
            fail("The reopened RTL Sheet lost its active window before Escape", state)
        }
        press(53, "\u{1b}", app: app)
        guard await waitUntil({
            !state.presented && state.dismissals == 4 && state.triggerFocused && window.isKeyWindow
        }) else {
            fail("Escape did not close the focused RTL Sheet once and restore its trigger", state)
        }
    }

    @MainActor
    private final class SheetBackdropWindowTrace {
        var receivedMouseUp = false
        var switchedWhilePresented = false
        weak var secondaryEditor: NSTextView?
        var secondaryWasKeyAtDismissal = false
        var secondaryWasEditingAtDismissal = false
    }

    @MainActor
    private static func verifySheetBackdropWindow(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication
    ) async {
        let trace = SheetBackdropWindowTrace()
        let secondary = NSWindow(contentRect: NSRect(x: window.frame.maxX + 10, y: window.frame.midY,
                                                     width: 240, height: 100),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
        secondary.title = "Other window with native field editor"
        secondary.isReleasedWhenClosed = false
        let field = NSTextField(frame: NSRect(x: 16, y: 34, width: 208, height: 24))
        field.stringValue = "Window B"
        secondary.contentView?.addSubview(field)
        defer { secondary.close() }

        state.didWriteDismissal = {
            trace.secondaryWasKeyAtDismissal = app.keyWindow === secondary
            if let editor = trace.secondaryEditor {
                trace.secondaryWasEditingAtDismissal = secondary.firstResponder === editor
            }
        }
        defer { state.didWriteDismissal = nil }

        state.presented = true
        try? await Task.sleep(for: .milliseconds(320))
        click(NSPoint(x: 205, y: 225), app: app)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }),
              state.presented && window.isKeyWindow else {
            fail("Window A's Sheet field editor did not enter editing", state)
        }

        let point = NSPoint(x: 410, y: 10)
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            guard event.window === window, event.locationInWindow == point, !trace.receivedMouseUp else { return event }
            trace.receivedMouseUp = true
            // The monitor sees the real AppKit mouse-up before SwiftUI routes the gesture.
            // Queue the key-window handoff first, without replacing or swallowing the click.
            DispatchQueue.main.async {
                guard state.presented else { return }
                secondary.makeKeyAndOrderFront(nil)
                guard secondary.makeFirstResponder(field) else { return }
                field.selectText(nil)
                guard app.keyWindow === secondary, let editor = secondary.firstResponder as? NSTextView,
                      editor.isFieldEditor else { return }
                trace.switchedWhilePresented = true
                trace.secondaryEditor = editor
                editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            }
            return event
        }
        guard let monitor else { fail("Could not install the local mouse-up monitor", state) }
        defer { NSEvent.removeMonitor(monitor) }

        click(point, app: app)
        guard await waitUntil({ !state.presented && state.dismissals >= 1 }) else {
            fail("Window A did not dismiss from the monitored backdrop click", state)
        }
        print("TWO_WINDOW mouseUpA=\(trace.receivedMouseUp) switchedBeforeClose=\(trace.switchedWhilePresented) "
              + "keyBAtClose=\(trace.secondaryWasKeyAtDismissal) editingBAtClose=\(trace.secondaryWasEditingAtDismissal)")
        guard trace.receivedMouseUp, trace.switchedWhilePresented, trace.secondaryWasKeyAtDismissal,
              state.dismissals == 1, state.backgroundActivations == 0 else {
            fail("The AppKit handoff did not bracket exactly one Sheet dismissal", state)
        }
        guard trace.secondaryWasEditingAtDismissal else {
            fail("Window A backdrop dismissal ended Window B's native field editing", state)
        }
        guard let editor = trace.secondaryEditor, app.keyWindow === secondary, secondary.firstResponder === editor else {
            fail("Window B did not retain its native field editor after the Sheet callback", state)
        }
        press(0, "a", app: app)
        guard await waitUntil({ editor.string == "Window Ba" }), state.dismissals == 1 else {
            fail("Window B did not accept a real key after the single Sheet dismissal", state)
        }
        print("PASS: Sheet backdrop closes Window A without ending Window B's field editing")
    }

    @MainActor
    private static func capture(_ window: NSWindow, to path: String) {
        guard let host = window.contentView,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    @MainActor
    private static func waitUntil(_ condition: () -> Bool, attempts: Int = 150) async -> Bool {
        for _ in 0..<attempts {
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
