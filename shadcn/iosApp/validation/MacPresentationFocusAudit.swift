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
    var underlyingActivations = 0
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
    case sheetTrailingNova = "sheet-trailing-nova"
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
                isPresented: $state.presented, title: "Audit dialog", description: "A centered layout",
                presentation: .centered, onDismiss: dismissed
            ) {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
                    .onDisappear { state.recordFocus("dialog field disappeared") }
            })
        case .sheetTrailing, .sheetTrailingNova, .sheetLeading, .sheetTop, .sheetBottom, .sheetRTL:
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    Input("الاسم", text: $state.name)
                        .shadcnTheme(Theme(preset: .nova))
                } else {
                    TextField("Name", text: $state.name)
                        .textFieldStyle(.plain)
                        .frame(height: 44)
                }
            }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
            .shadcnTheme(kind == .sheetTrailingNova ? Theme(preset: .nova) : Theme())
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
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
                    state.recordFocus("triggerFocus changed to \(value)")
                }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.presented = true
                    return .handled
                }
                .modifier(TriggerFocusProbe(state: state) { focused = true })
            if kind != .sheetTrailingNova {
                Button("Background action") { state.backgroundActivations += 1 }
            }
            Spacer()
        }
        .frame(width: 420, height: 330)
        .overlay(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova {
                Button("Background action") { state.backgroundActivations += 1 }
                    .frame(width: 120, height: 44)
                    .padding(12)
            }
        }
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
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        window.contentView = NSHostingView(rootView: ZStack(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova {
                Button("Underlying action") { state.underlyingActivations += 1 }
                    .frame(width: 100, height: 44)
                    .padding(.leading, 135)
                    .padding(.bottom, 12)
            }
            PresentationProbe(state: state, kind: kind)
        }.transaction { transaction in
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
            if kind == .sheetTrailingNova {
                await verifyNovaDismissalHitTesting(state, app: app)
            }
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
                    if kind == .dialogCentered, (window.firstResponder as? NSTextView)?.isFieldEditor != true {
                        fail("The centered form must hold its AppKit field editor before the backdrop click", state)
                    }
                    state.recordFocus("posting backdrop click after editing")
                    let backdrop = NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10)
                    click(backdrop, app: app)
                    if kind == .sheetTrailing {
                        click(backdrop, app: app)
                    }
                }
                guard await waitUntil({
                    !state.presented && state.dismissals == 3 && state.triggerFocused &&
                        (kind != .dialogCentered || window.isKeyWindow)
                }) else {
                    fail("Dismissal after editing did not restore the trigger", state)
                }
                if kind == .sheetTrailing {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard state.dismissals == 3 && state.backgroundActivations == 0 else {
                        fail("Repeated backdrop taps must dismiss once without activating the background", state)
                    }
                }
                press(2, "d", app: app)
                guard await waitUntil({ state.presented && state.dismissals == 3 }) else {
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
    private static func verifyNovaDismissalHitTesting(_ state: PresentationResult, app: NSApplication) async {
        let background = NSPoint(x: 72, y: 34)
        let underlying = NSPoint(x: 185, y: 34)
        try? await Task.sleep(for: .milliseconds(230))
        click(background, app: app)
        click(underlying, app: app)
        guard await waitUntil({ state.backgroundActivations == 1 && state.underlyingActivations == 1 }) else {
            fail("The background and underlying controls were not both hittable before the next open", state)
        }
        state.presented = true
        try? await Task.sleep(for: .milliseconds(300))
        let closeStarted = ProcessInfo.processInfo.systemUptime
        state.presented = false
        try? await Task.sleep(for: .milliseconds(170))
        var deliveryTimes: [TimeInterval] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if event.locationInWindow == background || event.locationInWindow == underlying {
                deliveryTimes.append(ProcessInfo.processInfo.systemUptime - closeStarted)
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        // AppKit may wait for mouse-up while handling mouse-down. Queue the complete clicks first.
        click(background, app: app)
        click(underlying, app: app)
        guard await waitUntil({ deliveryTimes.count == 2 }),
              deliveryTimes.allSatisfy({ (0.15..<0.195).contains($0) }) else {
            fail("AppKit did not deliver both taps in the scrim/panel interval: \(deliveryTimes)", state)
        }
        guard state.backgroundActivations == 1 && state.underlyingActivations == 1 else {
            fail("Nova Sheet taps reached the background or an underlying view during dismissal", state)
        }
        guard await waitUntil({ state.dismissals == 3 }) else {
            fail("The Nova Sheet did not call dismiss exactly once", state)
        }
        try? await Task.sleep(for: .milliseconds(230))
        guard state.backgroundActivations == 1 && state.underlyingActivations == 1 else {
            fail("A queued dismissal tap reached a background control", state)
        }
        click(background, app: app)
        click(underlying, app: app)
        guard await waitUntil({ state.backgroundActivations == 2 && state.underlyingActivations == 2 }),
              state.dismissals == 3 else {
            fail("The background stayed blocked or a second dismiss callback fired after the exit", state)
        }
        print("PASS: sheet-trailing-nova blocks the background during panel exit and restores hit testing afterward")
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
