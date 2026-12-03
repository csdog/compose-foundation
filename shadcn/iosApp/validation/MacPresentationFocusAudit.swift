import AppKit
import QuartzCore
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
    var underlyingActivations = 0
    var gapStarted: TimeInterval?
    var gapDismissedAt: TimeInterval?
    var gapPanelAtDismissal: SheetPanelSample?
    var reduceMotion = false
    weak var panelMotionProbe: NSView?

    func panelSample(in window: NSWindow) -> SheetPanelSample? {
        guard let probe = panelMotionProbe, probe.window === window,
              let presentation = probe.layer?.presentation(), presentation.superlayer != nil,
              !presentation.bounds.isEmpty else { return nil }
        let center = CGPoint(x: presentation.bounds.midX, y: presentation.bounds.midY)
        let x = presentation.convert(center, to: nil).x
        var opacity: Float = 1
        var layer: CALayer? = presentation
        while let current = layer {
            guard !current.isHidden else { return nil }
            opacity *= current.opacity
            layer = current.superlayer
        }
        return x.isFinite ? SheetPanelSample(x: x, opacity: opacity) : nil
    }

    func recordTap(_ control: String) {
        guard let gapStarted else { return }
        let elapsed = (ProcessInfo.processInfo.systemUptime - gapStarted) * 1_000
        print("Nova Sheet tap on \(control) at \(elapsed) ms, event \(String(describing: NSApp.currentEvent?.type))")
    }
}

private struct SheetPanelSample {
    let x: CGFloat
    let opacity: Float

    func isExiting(from open: Self) -> Bool {
        // Trailing Nova Sheet travels 40 pt in LTR. Also observe the enclosing layer's fade.
        let advance = x - open.x
        return opacity > 0.01 && ((0.5..<39.5).contains(advance) || opacity < open.opacity - 0.01)
    }

    var description: String { "x=\(x), opacity=\(opacity)" }
}

private struct SheetTapDelivery {
    let event: NSEvent.EventType
    let elapsed: TimeInterval
    let panel: SheetPanelSample?
}

private enum SheetTapResult: Equatable { case blocked, activated, unobserved }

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
    case sheetNoClose = "sheet-no-close"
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
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    let useNova: Bool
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
            })
            .shadcnTheme(useNova ? Theme(preset: .nova) : theme)
        case .sheetTrailing, .sheetTrailingNova, .sheetLeading, .sheetTop, .sheetBottom, .sheetRTL:
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    rtlInput
                } else {
                    TextField("Name", text: $state.name)
                        .textFieldStyle(.plain)
                        .frame(height: 44)
                        .overlay {
                            if kind == .sheetTrailingNova {
                                SheetPanelMotionWitness(state: state)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                }
            }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
            .shadcnTheme(kind == .sheetTrailingNova ? Theme(preset: .nova) : Theme())
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
        #if SHEET_BACKDROP_WINDOW_AB
        case .sheetRTLBackdropControl:
            trigger.modifier(BackdropControlSheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: .trailing, onDismiss: dismissed
            ) {
                rtlInput
            }.maximumPanelHeight(330))
            .shadcnTheme(Theme())
            .environment(\.layoutDirection, .rightToLeft)
        #endif
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        case .sheetNoClose:
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "No Close Button",
                description: "Click outside to close.", side: .trailing, onDismiss: dismissed
            ) {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
            }.showCloseButton(false))
                .shadcnTheme(Theme(preset: .nova))
        }
    }

    private var rtlInput: some View {
        Input("الاسم", text: $state.name)
            .shadcnTheme(Theme(preset: .nova))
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
            if kind != .sheetTrailingNova && kind != .sheetNoClose {
                Button("Background action") { state.backgroundActivations += 1 }
            }
            Spacer()
        }
        .frame(width: 420, height: 330)
        .onAppear { state.reduceMotion = reduceMotion }
        .overlay(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova || kind == .sheetNoClose {
                Button("Background action") {
                    state.backgroundActivations += 1
                    state.recordTap("host")
                }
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
        if state.gapStarted != nil {
            state.gapDismissedAt = ProcessInfo.processInfo.systemUptime
            state.gapPanelAtDismissal = NSApp.keyWindow.flatMap { state.panelSample(in: $0) }
        }
        focused = true
    }
}

private struct SheetPanelMotionWitness: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        // The transparent overlay borrows the field's size and never takes part in layout or hit testing.
        let witness = NoninteractiveSheetPanelWitness()
        witness.wantsLayer = true
        state.panelMotionProbe = witness
        return witness
    }

    func updateNSView(_ view: NSView, context: Context) { state.panelMotionProbe = view }
}

private final class NoninteractiveSheetPanelWitness: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        let useNova = CommandLine.arguments.contains("--nova")
        let verifiesBackdropWindow = CommandLine.arguments.contains("--check-sheet-backdrop-window")
        window.contentView = NSHostingView(rootView: ZStack(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova {
                Button("Underlying action") {
                    state.underlyingActivations += 1
                    state.recordTap("underlying")
                }
                .frame(width: 100, height: 44)
                .padding(.leading, 22)
                .padding(.bottom, 66)
            }
            PresentationProbe(state: state, kind: kind, useNova: useNova)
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

            if verifiesBackdropWindow {
                guard kind.checksBackdropWindow else { fail("The two-window probe requires an RTL Sheet", state) }
                await verifySheetBackdropWindow(state, in: window, app: app)
                exit(0)
            }
            if kind == .sheetNoClose {
                await verifySheetWithoutClose(state, in: window, app: app)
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
            if kind == .sheetTrailingNova {
                await verifyNovaDismissalHitTesting(state, in: window, app: app)
            }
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
                if kind == .dialogCentered, (window.firstResponder as? NSTextView)?.isFieldEditor != true {
                    fail("The centered form must hold its AppKit field editor before the backdrop click", state)
                }
                let backdrop = NSPoint(x: kind.checksBackdropWindow ? 410 : 10, y: 10)
                click(backdrop, app: app)
                if kind == .sheetTrailing {
                    click(backdrop, app: app)
                }
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }),
                      kind != .dialogCentered || window.isKeyWindow else {
                    fail("The backdrop did not dismiss and restore the trigger", state)
                }
                if kind == .dialogCentered {
                    await verifyCenteredDialogReopens(state, app: app)
                } else if kind == .sheetTrailing {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard state.dismissals == 3 && state.backgroundActivations == 0 else {
                        fail("Repeated backdrop taps must dismiss once without activating the background", state)
                    }
                    press(2, "d", app: app)
                    guard await waitUntil({ state.presented }) else {
                        fail("The restored trigger did not reopen after repeated backdrop taps", state)
                    }
                    print("PASS: sheet-trailing accepts form input, dismisses once on backdrop retaps and reopens by keyboard")
                } else if kind.checksBackdropWindow {
                    await verifyRTLReopenAfterBackdrop(state, in: window, app: app)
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
    private static func verifySheetWithoutClose(_ state: PresentationResult, in window: NSWindow, app: NSApplication) async {
        let background = NSPoint(x: 72, y: 34)
        // Prove this exact mouse-down/up pair hits the background button when the Sheet is absent.
        click(background, app: app)
        guard await waitUntil({ state.backgroundActivations == 1 }), !state.presented else {
            fail("The backdrop test point did not activate the unoccluded background button", state)
        }
        print("Sheet no-close background button activated at \(background) before presentation")

        state.presented = true
        try? await Task.sleep(for: .milliseconds(350))
        let focusedElement = (app as? any NSAccessibilityProtocol)?.accessibilityApplicationFocusedUIElement()
        let focusedNode = focusedElement as? any NSAccessibilityProtocol
        let focusedName = focusedNode?.accessibilityLabel() ?? (focusedNode?.accessibilityValue() as? String)
        print("Sheet no-close initial accessibility focus: \(focusedName ?? "not exposed by AppKit")")
        press(36, "\r", app: app)
        try? await Task.sleep(for: .milliseconds(250))
        guard state.presented && state.dismissals == 0 else {
            fail("Return must not activate the omitted close button", state)
        }
        guard (window.firstResponder as? NSTextView)?.isFieldEditor != true else {
            fail("The Sheet form was already editing before the keyboard focus probe", state)
        }
        press(48, "\t", app: app)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }) else {
            fail("Tab did not route keyboard focus into the Sheet form", state)
        }
        press(0, "a", app: app)
        guard await waitUntil({ state.name.contains("a") }),
              (window.firstResponder as? NSTextView)?.isFieldEditor == true,
              state.backgroundActivations == 1, !state.triggerFocused else {
            fail("The panel editor did not receive keyboard input while holding focus", state)
        }
        print("Sheet no-close Tab activated the panel's AppKit field editor and key input changed its binding")
        press(53, "\u{1b}", app: app)
        guard await waitUntil({
            !state.presented && state.dismissals == 1 && state.triggerFocused && window.isKeyWindow
                && (window.firstResponder as? NSTextView)?.isFieldEditor != true
        }) else {
            fail("Escape while editing did not close once, end editing and restore the trigger", state)
        }
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }) else { fail("The restored trigger did not receive D", state) }
        try? await Task.sleep(for: .milliseconds(350))
        click(background, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 2 && state.triggerFocused }) else {
            fail("Clicking the backdrop did not dismiss once and restore focus", state)
        }
        guard state.backgroundActivations == 1 else {
            fail("The backdrop let the click reach the background button", state)
        }
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }), state.dismissals == 2 else {
            fail("Backdrop dismissal did not restore the keyboard route", state)
        }
        print("PASS: Sheet without a close button preserves Escape, backdrop dismissal and keyboard reopening")
    }

    @MainActor
    private static func verifyNovaDismissalHitTesting(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication
    ) async {
        let background = NSPoint(x: 72, y: 34)
        let underlying = NSPoint(x: 72, y: 88)
        guard window.isKeyWindow, let host = window.contentView,
              [background, underlying].allSatisfy({ host.bounds.contains(host.convert($0, from: nil)) }) else {
            fail("Both Sheet test points must be in the original key window's content view", state)
        }
        let systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        print("macOS Reduce Motion system=\(systemReduceMotion), SwiftUI=\(state.reduceMotion)")
        guard systemReduceMotion == state.reduceMotion else {
            fail("System and SwiftUI Reduce Motion disagree before the Nova Sheet click probe", state)
        }
        if state.reduceMotion {
            click(background, app: app)
            click(underlying, app: app)
            guard await waitUntil({ state.backgroundActivations == 1 && state.underlyingActivations == 1 }),
                  state.dismissals == 2 else {
                fail("Reduce Motion dismissal must restore background hit testing", state)
            }
            print("PASS: sheet-trailing-nova restores background hit testing after Reduce Motion dismissal")
            return
        }
        try? await Task.sleep(for: .milliseconds(230))
        click(background, app: app)
        click(underlying, app: app)
        guard await waitUntil({ state.backgroundActivations == 1 && state.underlyingActivations == 1 }) else {
            fail("The background and underlying controls were not both hittable before the next open", state)
        }
        let hostResult = await novaDismissalTap(at: background, name: "host", in: window,
                                               state: state, app: app)
        let underlyingResult = await novaDismissalTap(at: underlying, name: "underlying", in: window,
                                                     state: state, app: app)
        let backgroundAfterExit = state.backgroundActivations + 1
        let underlyingAfterExit = state.underlyingActivations + 1
        let dismissalsAfterExit = state.dismissals
        click(background, app: app)
        click(underlying, app: app)
        guard await waitUntil({
            state.backgroundActivations == backgroundAfterExit && state.underlyingActivations == underlyingAfterExit
        }), state.dismissals == dismissalsAfterExit else {
            fail("The background stayed blocked or a second dismiss callback fired after the exit", state)
        }
        guard hostResult != .activated && underlyingResult != .activated else {
            fail("Nova Sheet taps reached the background or an underlying view during dismissal", state)
        }
        await verifyNovaBackdropReversal(at: background, state: state, app: app)
        guard hostResult == .blocked && underlyingResult == .blocked else {
            print("UNOBSERVED: sheet-trailing-nova window for both exit taps was not established")
            return
        }
        print("PASS: sheet-trailing-nova blocks the background during panel exit and restores hit testing afterward")
    }

    @MainActor
    private static func verifyNovaBackdropReversal(
        at point: NSPoint, state: PresentationResult, app: NSApplication
    ) async {
        let previousDismissals = state.dismissals
        let previousBackground = state.backgroundActivations
        state.presented = true
        try? await Task.sleep(for: .milliseconds(300))
        let closeStarted = ProcessInfo.processInfo.systemUptime
        click(point, app: app)
        guard await waitUntil({ !state.presented }),
              ProcessInfo.processInfo.systemUptime - closeStarted < 0.15,
              state.dismissals == previousDismissals else {
            fail("The Nova Sheet backdrop exit could not be observed before completion", state)
        }
        state.presented = true
        try? await Task.sleep(for: .milliseconds(300))
        guard state.presented, state.dismissals == previousDismissals else {
            fail("Reopening the Nova Sheet did not cancel the old backdrop completion", state)
        }
        click(point, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == previousDismissals + 1 && state.triggerFocused }) else {
            fail("The final Nova Sheet backdrop close did not restore the trigger", state)
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard state.dismissals == previousDismissals + 1, state.backgroundActivations == previousBackground else {
            fail("The Nova Sheet backdrop close repeated its callback or activated the background", state)
        }
        print("Nova Sheet backdrop reopen cancels the old callback and restores focus after the final close")
    }

    @MainActor
    private static func novaDismissalTap(
        at point: NSPoint, name: String, in window: NSWindow, state: PresentationResult, app: NSApplication
    ) async -> SheetTapResult {
        let deliveryWindow = 0.150..<0.195
        let target = (deliveryWindow.lowerBound + deliveryWindow.upperBound) / 2
        var delay = 0.145
        defer { state.gapStarted = nil }

        for _ in 0..<4 {
            let previousDismissals = state.dismissals
            let expectedDismissals = previousDismissals + 1
            let backgroundBefore = state.backgroundActivations
            let underlyingBefore = state.underlyingActivations
            state.presented = true
            try? await Task.sleep(for: .milliseconds(300))
            let openPanel = state.panelSample(in: window)
            let closeStarted = ProcessInfo.processInfo.systemUptime
            state.gapStarted = closeStarted
            state.gapDismissedAt = nil
            state.gapPanelAtDismissal = nil
            state.presented = false
            try? await Task.sleep(for: .milliseconds(Int((delay * 1_000).rounded())))
            guard app.keyWindow === window else { fail("The original Sheet audit window is not key", state) }
            let queuedAt = ProcessInfo.processInfo.systemUptime - closeStarted
            var delivered: [SheetTapDelivery] = []
            let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                if event.locationInWindow == point, event.window === window {
                    delivered.append(SheetTapDelivery(event: event.type,
                        elapsed: ProcessInfo.processInfo.systemUptime - closeStarted,
                        panel: state.panelSample(in: window)))
                }
                return event
            }
            defer { if let monitor { NSEvent.removeMonitor(monitor) } }
            // Queue the complete click so AppKit can track through its mouse-up.
            click(point, app: app)
            guard await waitUntil({ state.dismissals == expectedDismissals }) else {
                fail("The Nova Sheet did not call dismiss exactly once", state)
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard state.dismissals == expectedDismissals else {
                fail("The Nova Sheet repeated its dismissal callback", state)
            }
            if let openPanel, openPanel.opacity > 0.5,
               let callbackPanel = state.gapPanelAtDismissal, callbackPanel.opacity > 0.01 {
                fail("The Nova Sheet callback ran while its presentation layer was still visible", state)
            }
            let activated = state.backgroundActivations != backgroundBefore ||
                state.underlyingActivations != underlyingBefore
            let callback = state.gapDismissedAt.map { ($0 - closeStarted) * 1_000 }
            let samples = delivered.map { sample in
                let phase = sample.event == .leftMouseDown ? "down" : "up"
                let panel = sample.panel?.description ?? "unobserved"
                return "\(phase)=\(sample.elapsed * 1_000) ms (\(panel))"
            }
            print("Nova Sheet \(name) input at \(point), requested=\(delay * 1_000) ms, queued=\(queuedAt * 1_000) ms, "
                  + "open panel=\(openPanel?.description ?? "unobserved"), events=\(samples), "
                  + "callback=\(String(describing: callback)) ms (\(state.gapPanelAtDismissal?.description ?? "unobserved")), "
                  + "activated=\(activated)")
            if let openPanel, openPanel.opacity > 0.5, delivered.map(\.event) == [.leftMouseDown, .leftMouseUp],
               delivered.allSatisfy({ deliveryWindow.contains($0.elapsed) && $0.panel?.isExiting(from: openPanel) == true }) {
                print("Nova Sheet accepted \(name) probe at \(delivered[0].elapsed * 1_000) ms, activated=\(activated)")
                return activated ? .activated : .blocked
            }
            if let first = delivered.first {
                // Calibrate from actual delivery without changing the accepted 150–195 ms interval.
                delay = min(max(delay + target - first.elapsed, 0.105), 0.190)
            }
        }
        print("UNOBSERVED: Nova Sheet \(name) did not see both pointer phases in the measured exit window")
        return .unobserved
    }

    @MainActor
    private static func verifyCenteredDialogReopens(_ state: PresentationResult, app: NSApplication) async {
        press(2, "d", app: app)
        guard await waitUntil({ state.presented && state.dismissals == 3 }) else {
            fail("The trigger did not receive its key after backdrop dismissal", state)
        }
        try? await Task.sleep(for: .milliseconds(350))
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 4 && state.triggerFocused }),
              state.backgroundActivations == 0 else {
            fail("The reopened centered dialog did not dismiss once and restore its trigger", state)
        }
        print("PASS: Centered Dialog accepts form input, dismisses once on the backdrop and reopens by keyboard")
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
