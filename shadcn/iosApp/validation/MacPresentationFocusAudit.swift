import AppKit
import QuartzCore
import SwiftUI

private enum DialogNativeControl: String, Hashable {
    case calibration, trigger
}

private struct DialogNativeControlKey: FocusedValueKey {
    typealias Value = DialogNativeControl
}

private extension FocusedValues {
    var dialogNativeControl: DialogNativeControl? {
        get { self[DialogNativeControlKey.self] }
        set { self[DialogNativeControlKey.self] = newValue }
    }
}

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    @Published var pendingTriggerFocus = false
    var triggerFocused = false
    var dismissals = 0
    var dialogCloseRequests = 0
    var rejectsDialogClose = true
    var verifiesNativeDialogTrigger = false
    var dialogNativeFocusedControl: DialogNativeControl?
    var dialogCalibrationActions = 0
    var dialogOpenRequests = 0
    weak var dialogTriggerView: NSView?
    weak var dialogDoneView: NSView?
    weak var dialogFieldView: NSView?
    var backgroundActivations = 0
    var underlyingActivations = 0
    var restoresFocusOnLiveTrigger = false
    var gapStarted: TimeInterval?
    var gapDismissedAt: TimeInterval?
    var gapPanelAtDismissal: SheetPanelSample?
    var gapPanelAtActivation: SheetPanelSample?
    var reduceMotion = false
    weak var panelMotionProbe: NSView?
    var verifiesSheetBackdropVeto = false
    var rejectsSheetClose = false
    var sheetCloseRequests = 0

    private let start = ProcessInfo.processInfo.systemUptime
    private var focusTrace: [String] = []

    var controlledSheetPresentation: Binding<Bool> {
        Binding(get: { self.presented }, set: { value in
            if !value {
                self.sheetCloseRequests += 1
                guard !self.rejectsSheetClose else { return }
            }
            self.presented = value
        })
    }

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
        gapPanelAtActivation = NSApp.keyWindow.flatMap { panelSample(in: $0) }
        let panel = gapPanelAtActivation?.description ?? "unobserved"
        print("Nova Sheet tap on \(control) at \(elapsed) ms, event \(String(describing: NSApp.currentEvent?.type)), panel \(panel)")
    }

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
    case dialogSlots = "dialog-slots"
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusedValue(\.dialogNativeControl) private var dialogNativeControl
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
        case .dialogSlots:
            let presented = Binding(get: { state.presented }, set: { value in
                if !value {
                    state.dialogCloseRequests += 1
                    guard !state.rejectsDialogClose else { return }
                } else if !state.presented {
                    state.dialogOpenRequests += 1
                }
                state.presented = value
            })
            dialogSlotTriggers(presented)
                .frame(width: 420, height: 330)
                .modifier(Dialog(
                    isPresented: presented, title: "Edit profile", presentation: .centered,
                    onDismiss: dismissed
                ) {
                    DialogClose("Done")
                        .background(DialogControlWitness { state.dialogDoneView = $0 })
                } content: {
                    TextField("Name", text: $state.name)
                        .textFieldStyle(.plain)
                        .frame(height: 44)
                        .background(DialogControlWitness { state.dialogFieldView = $0 })
                }.showCloseButton(false))
                .shadcnTheme(Theme(preset: .nova))
        case .sheetTrailing, .sheetTrailingNova, .sheetLeading, .sheetTop, .sheetBottom, .sheetRTL:
            trigger.modifier(Sheet(
                isPresented: state.verifiesSheetBackdropVeto ? state.controlledSheetPresentation : $state.presented,
                title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    Input("الاسم", text: $state.name)
                        .shadcnTheme(Theme(preset: .nova))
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
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    @ViewBuilder
    private func dialogSlotTriggers(_ presented: Binding<Bool>) -> some View {
        let trigger = DialogTrigger("Open dialog", isPresented: presented)
        if state.verifiesNativeDialogTrigger {
            HStack(spacing: 20) {
                Button("Keyboard control") { state.dialogCalibrationActions += 1 }
                    .focusedValue(\.dialogNativeControl, .calibration)
                // Observe and restore focus on the native Button without adding an outer focus target.
                trigger.focused($focused)
                    .focusedValue(\.dialogNativeControl, .trigger)
            }
            .onChange(of: dialogNativeControl, initial: true) { _, value in
                state.dialogNativeFocusedControl = value
                state.recordFocus("native Dialog focus changed to \(value?.rawValue ?? "none")")
            }
        } else {
            trigger.focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .background(DialogControlWitness { state.dialogTriggerView = $0 })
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
        .onAppear { state.reduceMotion = reduceMotion }
        .overlay(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova {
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

private struct DialogControlWitness: NSViewRepresentable {
    let observe: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NoninteractiveSheetPanelWitness()
        observe(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { observe(view) }
}

@available(macOS 14, *)
@main
struct MacPresentationFocusAudit {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--dialog-native-trigger") ||
            CommandLine.arguments.contains("--veto-backdrop-after-editing") {
            DispatchQueue.global().asyncAfter(deadline: .now() + 45) {
                FileHandle.standardError.write(Data("FAIL Native presentation audit did not exit within 45 seconds\n".utf8))
                exit(124)
            }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = PresentationResult()
        let kind = CommandLine.arguments.dropFirst().first.flatMap(PresentationKind.init(rawValue:)) ?? .drawer
        state.restoresFocusOnLiveTrigger = CommandLine.arguments.contains("--restore-on-live-trigger")
        let dismissesProgrammatically = CommandLine.arguments.contains("--dismiss-after-editing")
        let tracesFocus = CommandLine.arguments.contains("--trace-focus")
        state.verifiesSheetBackdropVeto = kind == .sheetRTL && CommandLine.arguments.contains("--veto-backdrop-after-editing")
        state.verifiesNativeDialogTrigger = kind == .dialogSlots && CommandLine.arguments.contains("--dialog-native-trigger")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        window.contentView = NSHostingView(rootView: ZStack(alignment: .bottomLeading) {
            if kind == .sheetTrailingNova {
                Button("Underlying action") {
                    state.underlyingActivations += 1
                    state.recordTap("underlying")
                }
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

            if kind == .dialogSlots {
                if state.verifiesNativeDialogTrigger {
                    await verifyNativeDialogTrigger(state, window: window, app: app)
                } else {
                    await verifyDialogSlots(state, window: window, app: app)
                }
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
            if kind == .sheetTrailingNova {
                await verifyNovaDismissalHitTesting(state, in: window, app: app)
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
                if state.verifiesSheetBackdropVeto {
                    await verifySheetBackdropVeto(state, window: window, app: app)
                } else if dismissesProgrammatically {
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
                let dismissal = dismissesProgrammatically && !state.verifiesSheetBackdropVeto
                    ? "programmatic dismissal" : "backdrop dismissal"
                print("PASS: \(kind.rawValue) accepts form input and \(dismissal)")
            }
            if tracesFocus { state.printFocusTrace() }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaDismissalHitTesting(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication
    ) async {
        let background = NSPoint(x: 72, y: 34)
        let underlying = NSPoint(x: 185, y: 34)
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
        guard hostResult == .blocked && underlyingResult == .blocked else {
            fail("The two-phase click window during actual panel exit was not observed", state)
        }
        print("PASS: sheet-trailing-nova blocks the background during panel exit and restores hit testing afterward")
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
            state.gapPanelAtActivation = nil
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
            if activated {
                if let openPanel,
                   state.gapPanelAtActivation?.isExiting(from: openPanel) == true ||
                    delivered.contains(where: { $0.panel?.isExiting(from: openPanel) == true }) {
                    return .activated
                }
                guard let dismissedAt = state.gapDismissedAt,
                      delivered.map(\.event) == [.leftMouseDown, .leftMouseUp],
                      delivered.allSatisfy({ $0.elapsed >= dismissedAt - closeStarted && $0.panel == nil }) else {
                    print("UNOBSERVED: Nova Sheet \(name) activated a control without proof that both phases followed the exit")
                    return .unobserved
                }
            }
            if let openPanel, openPanel.opacity > 0.5, delivered.map(\.event) == [.leftMouseDown, .leftMouseUp],
               delivered.allSatisfy({ deliveryWindow.contains($0.elapsed) && $0.panel?.isExiting(from: openPanel) == true }) {
                print("Nova Sheet accepted \(name) probe at \(delivered[0].elapsed * 1_000) ms, activated=\(activated)")
                return .blocked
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
    private static func verifySheetBackdropVeto(_ state: PresentationResult, window: NSWindow, app: NSApplication) async {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
            fail("The RTL Sheet must retain its native field editor after typing", state)
        }
        let requests = state.sheetCloseRequests
        let backdrop = NSPoint(x: 410, y: 10)
        state.rejectsSheetClose = true
        click(backdrop, app: app)
        guard await waitUntil({ state.sheetCloseRequests == requests + 1 }), state.presented,
              state.dismissals == 2, window.firstResponder === editor else {
            fail("Vetoing the RTL Sheet backdrop must retain its current native field editor", state)
        }
        press(11, "b", app: app)
        guard await waitUntil({ state.name == "Pedrabo" }), window.firstResponder === editor else {
            fail("The same RTL Sheet field editor did not receive the next key after the veto", state)
        }

        state.rejectsSheetClose = false
        click(backdrop, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }),
              state.sheetCloseRequests == requests + 2, window.isKeyWindow, window.firstResponder !== editor else {
            fail("The accepted RTL Sheet backdrop did not end editing and restore the trigger once", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard state.sheetCloseRequests == requests + 2, state.dismissals == 3 else {
            fail("The accepted RTL Sheet backdrop delivered a duplicate dismissal", state)
        }
        print("PASS: RTL Sheet backdrop veto retains native editing and an accepted click restores focus once")
    }

    @MainActor
    private static func capture(_ window: NSWindow, to path: String) {
        guard let host = window.contentView,
              let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    @MainActor
    private static func verifyDialogSlots(_ state: PresentationResult, window: NSWindow, app: NSApplication) async {
        func clickControl(_ control: NSView?) {
            guard let control, control.window === window, !control.bounds.isEmpty else {
                fail("The Dialog slot did not supply a mounted hit target", state)
            }
            let center = NSPoint(x: control.bounds.midX, y: control.bounds.midY)
            click(control.convert(center, to: nil), app: app)
        }

        clickControl(state.dialogTriggerView)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }) else {
            fail("The stock DialogTrigger did not open the Dialog with its custom footer", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        clickControl(state.dialogDoneView)
        guard await waitUntil({ state.dialogCloseRequests == 1 }), state.presented, state.dismissals == 0 else {
            fail("The controlled Dialog did not retain its presentation when Done was rejected", state)
        }
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ state.dialogCloseRequests == 2 }), state.presented, state.dismissals == 0 else {
            fail("The hidden close button did not preserve the Escape request and binding veto", state)
        }

        state.rejectsDialogClose = false
        clickControl(state.dialogDoneView)
        guard await waitUntil({ !state.presented && state.dismissals == 1 && state.triggerFocused }),
              state.dialogCloseRequests == 3, window.isKeyWindow else {
            fail("Custom Done did not close once and let the caller restore trigger focus", state)
        }
        clickControl(state.dialogTriggerView)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }) else {
            fail("The Dialog did not reopen using the caller-restored trigger", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 2 && state.triggerFocused }),
              state.dialogCloseRequests == 4, window.isKeyWindow else {
            fail("Escape did not close the reopened Dialog exactly once", state)
        }
        print("PASS: Dialog slots honor the controlled veto, custom Done, Escape and caller focus state")

        state.rejectsDialogClose = true
        clickControl(state.dialogTriggerView)
        guard await waitUntil({ state.presented && state.dialogFieldView?.window === window }) else {
            fail("The Dialog did not reopen for the backdrop editing check", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        clickControl(state.dialogFieldView)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }),
              let editor = window.firstResponder as? NSTextView else {
            fail("Clicking the Dialog field did not activate its native editor", state)
        }
        let initialName = state.name
        editor.setSelectedRange(NSRange(location: initialName.utf16.count, length: 0))
        press(0, "a", app: app)
        guard await waitUntil({ state.name == initialName + "a" }), window.firstResponder === editor else {
            fail("The Dialog field did not accept a native key before the rejected backdrop click", state)
        }

        let backdrop = NSPoint(x: 10, y: 10)
        click(backdrop, app: app)
        guard await waitUntil({ state.dialogCloseRequests == 5 }),
              state.presented, state.dismissals == 2, window.firstResponder === editor else {
            fail("A rejected backdrop click must leave the Dialog and its current field editor active", state)
        }
        press(11, "b", app: app)
        guard await waitUntil({ state.name == initialName + "ab" }), window.firstResponder === editor else {
            fail("The same field editor did not receive the next key after the backdrop veto", state)
        }

        state.rejectsDialogClose = false
        click(backdrop, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }),
              state.dialogCloseRequests == 6, window.isKeyWindow, window.firstResponder !== editor else {
            fail("The accepted backdrop click did not terminate editing and restore the trigger", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard state.dialogCloseRequests == 6, state.dismissals == 3 else {
            fail("The accepted backdrop click delivered a duplicate dismissal", state)
        }
        print("PASS: Dialog backdrop veto retains native editing and an accepted click restores focus once")
    }

    @MainActor
    private static func verifyNativeDialogTrigger(_ state: PresentationResult, window: NSWindow, app: NSApplication) async {
        func inconclusive(_ message: String) -> Never {
            state.printFocusTrace()
            print("INCONCLUSIVE: \(message)")
            exit(2)
        }

        func tab(to target: DialogNativeControl) async -> Bool {
            for _ in 0..<8 {
                press(48, "\t", app: app, queued: true)
                if await waitUntil(attempts: 10, { state.dialogNativeFocusedControl == target }) { return true }
            }
            return false
        }

        let keyboardNavigation = app.isFullKeyboardAccessEnabled
        print("AppKit isFullKeyboardAccessEnabled (Keyboard navigation): \(keyboardNavigation)")
        guard keyboardNavigation else {
            inconclusive("AppKit did not observe Keyboard navigation enabled")
        }
        guard await tab(to: .calibration) else {
            inconclusive("Native Tab could not reach the independent SwiftUI Button")
        }
        press(49, " ", app: app, queued: true)
        guard await waitUntil({ state.dialogCalibrationActions == 1 }), !state.presented, state.dialogOpenRequests == 0 else {
            inconclusive("Native Space did not activate the independent SwiftUI Button exactly once")
        }
        print("PASS: Native Dialog calibration Tab and Space activate the independent SwiftUI Button once")

        guard await tab(to: .trigger) else {
            fail("Calibrated native Tab could not reach DialogTrigger", state)
        }
        state.rejectsDialogClose = false
        press(49, " ", app: app, queued: true)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }),
              state.dialogOpenRequests == 1, state.dialogCalibrationActions == 1,
              let done = state.dialogDoneView, !done.bounds.isEmpty else {
            fail("Native Space did not open the Dialog from DialogTrigger exactly once", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        click(done.convert(NSPoint(x: done.bounds.midX, y: done.bounds.midY), to: nil), app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 1 && state.dialogNativeFocusedControl == .trigger }),
              state.dialogCloseRequests == 1, window.isKeyWindow else {
            fail("Done did not close once and return native focus to DialogTrigger", state)
        }
        press(49, " ", app: app, queued: true)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }),
              state.dialogOpenRequests == 2, state.dialogCalibrationActions == 1 else {
            fail("Native Space did not reopen the Dialog from restored focus without another Tab", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        press(53, "\u{1b}", app: app, queued: true)
        guard await waitUntil({ !state.presented && state.dismissals == 2 && state.dialogNativeFocusedControl == .trigger }),
              state.dialogCloseRequests == 2, window.isKeyWindow else {
            fail("Escape did not close once and return native focus to DialogTrigger", state)
        }
        print("PASS: Native DialogTrigger opens with Space and reopens after Done returns focus without another Tab")
    }

    @MainActor
    private static func waitUntil(attempts: Int = 150, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<attempts {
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
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication, queued: Bool = false) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            if queued {
                app.postEvent(event, atStart: false)
            } else {
                app.sendEvent(event)
            }
        }
    }
}
