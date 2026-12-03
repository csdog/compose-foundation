import AppKit
import QuartzCore
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    @Published var sheetCap = constrainedSheetHeight
    var sheetDraft = ""
    var sheetDraftMounts = 0
    weak var sheetDraftProbe: NSView?
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var sheetFooterActivations = 0
    var editedCloseStarted: TimeInterval?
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

    func recordEditedClose(_ event: String) {
        guard let editedCloseStarted else { return }
        let elapsed = (ProcessInfo.processInfo.systemUptime - editedCloseStarted) * 1_000
        let window = NSApp.keyWindow
        let firstResponder = window?.firstResponder
        let responder = firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        let fieldEditor = (firstResponder as? NSTextView)?.isFieldEditor == true
        let keyWindow = window.map { String($0.windowNumber) } ?? "none"
        print("Sheet focus trace +\(elapsed)ms \(event): presented=\(presented), dismissals=\(dismissals), " +
              "triggerMirror=\(triggerFocused), keyWindow=\(keyWindow), firstResponder=\(responder), " +
              "fieldEditor=\(fieldEditor), draftInWindow=\(sheetDraftProbe?.window != nil), " +
              "footerInWindow=\(panelMotionProbe?.window != nil)")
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

private let constrainedSheetHeight: CGFloat = 110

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
    case sheetTopConstrained = "sheet-top-constrained"
    case sheetBottomConstrained = "sheet-bottom-constrained"

    var hasConstrainedSheet: Bool { self == .sheetTopConstrained || self == .sheetBottomConstrained }

    var sheetEdge: Edge {
        switch self {
        case .sheetLeading: return .leading
        case .sheetTop, .sheetTopConstrained: return .top
        case .sheetBottom, .sheetBottomConstrained: return .bottom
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
        case .sheetTopConstrained, .sheetBottomConstrained:
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "Account settings",
                description: "Review your notification and privacy preferences.",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                Button {
                    state.sheetFooterActivations += 1
                } label: {
                    Text("Save preferences")
                        .frame(width: 160, height: 96)
                        .background(Color(red: 1, green: 0, blue: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay {
                    SheetPanelMotionWitness(state: state)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            } content: {
                ConstrainedSheetDraft(state: state)
            }.maximumPanelHeight(state.sheetCap))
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
                    state.recordEditedClose("trigger FocusState changed")
                }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.presented = true
                    return .handled
                }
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
        state.recordEditedClose("onDismiss before focus assignment: FocusState=\(focused)")
        focused = true
        state.recordEditedClose("onDismiss after focus assignment: FocusState=\(focused)")
    }
}

private struct ConstrainedSheetDraft: View {
    let state: PresentationResult
    @State private var draft = ""

    var body: some View {
        VStack {
            TextField("Draft", text: $draft)
                .textFieldStyle(.plain)
                .frame(height: 36)
                .onChange(of: draft) { _, text in state.sheetDraft = text }
                .onAppear { state.sheetDraftMounts += 1 }
                .overlay {
                    SheetPanelMotionWitness(state: state, tracksDraft: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            Text("Scrollable payload").frame(height: 180)
        }
        .onDisappear { state.recordEditedClose("draft onDisappear") }
    }
}

private struct SheetPanelMotionWitness: NSViewRepresentable {
    let state: PresentationResult
    var tracksDraft = false

    func makeNSView(context: Context) -> NSView {
        // The transparent overlay borrows the field's size and never takes part in layout or hit testing.
        let witness = NoninteractiveSheetPanelWitness()
        witness.wantsLayer = true
        updateNSView(witness, context: context)
        return witness
    }

    func updateNSView(_ view: NSView, context: Context) {
        if tracksDraft {
            state.sheetDraftProbe = view
        } else {
            state.panelMotionProbe = view
        }
    }
}

private final class NoninteractiveSheetPanelWitness: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@available(macOS 14, *)
@main
struct MacPresentationFocusAudit {
    private static var queuesFixedCapKeys: Bool {
        CommandLine.arguments.contains("--fixed-cap-edited")
    }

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
            if kind.hasConstrainedSheet {
                await verifyConstrainedSheet(kind, window: window, state: state, app: app,
                                             shouldResize: !queuesFixedCapKeys)
            }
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
                if kind == .dialogCentered, (window.firstResponder as? NSTextView)?.isFieldEditor != true {
                    fail("The centered form must hold its AppKit field editor before the backdrop click", state)
                }
                let backdrop = NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10)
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
                } else {
                    print("PASS: \(kind.rawValue) accepts form input and backdrop dismissal")
                }
            }
            exit(0)
        }
        app.run()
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
    private static func verifyConstrainedSheet(
        _ kind: PresentationKind, window: NSWindow, state: PresentationResult, app: NSApplication, shouldResize: Bool
    ) async {
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }), let host = window.contentView else {
            fail("Could not reopen the constrained Sheet", state)
        }
        try? await Task.sleep(for: .milliseconds(300))
        let bounds = host.bounds
        let isTop = kind.sheetEdge == .top
        let panelTop = isTop ? bounds.maxY : bounds.minY + constrainedSheetHeight
        let panelBottom = panelTop - constrainedSheetHeight
        let outsideStart = isTop ? bounds.minY : panelTop + 2
        let outsideEnd = isTop ? panelBottom - 2 : bounds.maxY
        // The center-left strip crosses the marked footer but excludes its button label.
        let strip = NSRect(x: bounds.minX + 36, y: outsideStart, width: 16, height: outsideEnd - outsideStart)
        guard let outside = host.bitmapImageRepForCachingDisplay(in: strip) else {
            fail("Could not sample outside the constrained Sheet", state)
        }
        host.cacheDisplay(in: strip, to: outside)
        var footerPixels = 0
        for y in 0..<outside.pixelsHigh {
            for x in 0..<outside.pixelsWide {
                if let color = outside.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   color.redComponent > 0.8, color.greenComponent < 0.2, color.blueComponent > 0.8 {
                    footerPixels += 1
                }
            }
        }
        print("Constrained Sheet \(kind.rawValue): cap=\(constrainedSheetHeight) pt, footer pixels outside=\(footerPixels)")

        // Click below the close glyph and within the lower part of the actual 44 pt hit region.
        let close = host.convert(NSPoint(x: bounds.maxX - 22, y: panelTop - 38), to: nil)
        click(close, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }) else {
            fail("The constrained Sheet's Close target did not dismiss and restore focus", state)
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard state.dismissals == 3, footerPixels == 0 else {
            fail("The constrained Sheet repeated its callback or rendered the marked footer outside its cap", state)
        }
        await verifyConstrainedSheetFooter(window: window, state: state, app: app)
        await verifyPinnedSheetResize(window: window, state: state, app: app, shouldResize: shouldResize)
        if shouldResize {
            await verifyUncappedSheet(window: window, state: state, app: app)
            print("PASS: \(kind.rawValue) confines footer drawing and preserves Close hit testing and focus")
        } else {
            print("PASS: \(kind.rawValue) edited fixed-cap Sheet closes once and accepts native keyboard reopening")
        }
    }

    @MainActor
    private static func verifyConstrainedSheetFooter(
        window: NSWindow, state: PresentationResult, app: NSApplication
    ) async {
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }) else {
            fail("Could not reopen the Sheet for the footer wheel probe", state)
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard await waitUntil({
            state.sheetDraftProbe?.window === window && state.sheetDraftProbe?.enclosingScrollView != nil
        }), let scrollView = state.sheetDraftProbe?.enclosingScrollView else {
            fail("The draft body must provide a native Sheet scroll viewport", state)
        }
        let visibleBefore = scrollView.documentVisibleRect
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: -480, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else {
            fail("Could not synthesize the native Sheet wheel event", state)
        }
        scrollView.scrollWheel(with: event)
        guard await waitUntil({ abs(scrollView.documentVisibleRect.minY - visibleBefore.minY) > 20 }) else {
            fail("The native wheel did not scroll the Sheet to the footer", state)
        }
        let clip = scrollView.contentView
        func visibleFooter() -> NSRect {
            guard let footer = state.panelMotionProbe, footer.window === window,
                  footer.enclosingScrollView === scrollView else { return .zero }
            return footer.convert(footer.bounds, to: nil).intersection(clip.convert(clip.bounds, to: nil))
        }
        guard await waitUntil({ visibleFooter().height > 20 }) else {
            fail("No usable footer action appeared in the scrolled viewport", state)
        }

        let target = visibleFooter()
        click(NSPoint(x: target.midX, y: target.midY), app: app)
        guard await waitUntil({ state.sheetFooterActivations == 1 }),
              state.presented, state.dismissals == 3 else {
            fail("The pointer did not activate the footer exactly once without dismissing the Sheet", state)
        }
        press(53, "\u{001b}", app: app)
        guard await waitUntil({ !state.presented && state.triggerFocused && state.dismissals == 4 }) else {
            fail("Escape did not restore focus after the scrolled footer action", state)
        }
        print("Native Sheet wheel exposed the footer; mouse activated it once and Escape restored focus")
    }

    @MainActor
    private static func verifyPinnedSheetResize(
        window: NSWindow, state: PresentationResult, app: NSApplication, shouldResize: Bool
    ) async {
        let expandedCap: CGFloat = 270
        state.sheetCap = expandedCap
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }) else { fail("Could not open the expanded Sheet", state) }
        try? await Task.sleep(for: .milliseconds(300))
        func visibleFooterHeight(in scroll: NSScrollView) -> CGFloat {
            guard let footer = state.panelMotionProbe, footer.window === window else { return 0 }
            return footer.convert(footer.bounds, to: nil)
                .intersection(scroll.contentView.convert(scroll.contentView.bounds, to: nil)).height
        }
        guard let scroll = state.panelMotionProbe?.enclosingScrollView,
              scroll.documentVisibleRect.height < (scroll.documentView?.bounds.height ?? 0),
              visibleFooterHeight(in: scroll) >= 80 else {
            fail("The footer was not already pinned while the expanded Sheet body overflowed", state)
        }
        let viewportBefore = scroll.documentVisibleRect
        guard let draft = state.sheetDraftProbe, draft.window === window,
              let footer = state.panelMotionProbe else {
            fail("Could not locate the expanded Sheet draft and footer", state)
        }
        let field = draft.convert(draft.bounds, to: nil)
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
        // The fixture draft is the body's first row. Remove the standard body inset and add the footer insets.
        let fixedRegionsHeight = viewport.maxY - field.maxY - 16 + footer.bounds.height + 32
        let thinCap = fixedRegionsHeight + 8
        guard constrainedSheetHeight < thinCap, thinCap < viewportBefore.height - 20 else {
            fail("The measured fixture did not produce a thin positive body viewport", state)
        }
        print("Sheet measured fixed regions at \(fixedRegionsHeight) pt and tests a thin \(thinCap) pt cap")
        click(NSPoint(x: field.midX, y: field.midY), app: app)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }),
              let editor = window.firstResponder as? NSTextView else {
            fail("The expanded Sheet draft did not become the native field editor", state)
        }
        press(0, "a", app: app)
        guard await waitUntil({ state.sheetDraft == "a" }) else { fail("The draft did not accept a", state) }
        let mounts = state.sheetDraftMounts

        if shouldResize {
            state.sheetCap = thinCap
            guard await waitUntil({
                abs(scroll.documentVisibleRect.height - thinCap) < 2 && visibleFooterHeight(in: scroll) < 4
            }), window.firstResponder === editor, state.sheetDraftMounts == mounts else {
                fail("The 8-point body remainder pinned the footer or replaced the active draft", state)
            }
            press(11, "b", app: app)
            guard await waitUntil({ state.sheetDraft == "ab" }) else {
                fail("The live draft did not stay editable at the thin positive cap", state)
            }

            state.sheetCap = constrainedSheetHeight
            guard await waitUntil({ scroll.documentVisibleRect.height < viewportBefore.height - 80 }),
                  window.firstResponder === editor, state.sheetDraftMounts == mounts else {
                fail("Shrinking the Sheet replaced the draft or lost its native field editor", state)
            }
            press(8, "c", app: app)
            guard await waitUntil({ state.sheetDraft == "abc" }) else {
                fail("The draft did not keep its local text across the shrink", state)
            }

            state.sheetCap = expandedCap
            guard await waitUntil({
                abs(scroll.documentVisibleRect.height - viewportBefore.height) < 2 && visibleFooterHeight(in: scroll) >= 80
            }), window.firstResponder === editor, state.sheetDraftMounts == mounts else {
                fail("Expanding the Sheet replaced the draft or lost its native field editor", state)
            }
            press(2, "d", app: app)
            guard await waitUntil({ state.sheetDraft == "abcd" }) else {
                fail("The draft did not keep its local text as the footer repinned", state)
            }
            print("Sheet resize preserved the same native editor, local draft abcd and footer repinning")
        } else {
            press(11, "b", app: app)
            press(8, "c", app: app)
            press(2, "d", app: app)
            guard await waitUntil({ state.sheetDraft == "abcd" }),
                  window.firstResponder === editor, state.sheetDraftMounts == mounts else {
                fail("The fixed-cap control did not establish the matching edited draft", state)
            }
        }
        await verifyEditedSheetClose(scroll: scroll, editor: editor, window: window, state: state, app: app,
                                     label: shouldResize ? "resized" : "fixed")
    }

    @MainActor
    private static func verifyEditedSheetClose(
        scroll: NSScrollView, editor: NSTextView, window: NSWindow,
        state: PresentationResult, app: NSApplication, label: String
    ) async {
        guard window.firstResponder === editor, window.isKeyWindow, scroll.window === window else {
            fail("The \(label) pre-click Sheet must still own the active native editor", state)
        }
        // The capped Sheet anchors Close to the outer viewport. Target its center using the mounted view.
        let viewport = scroll.convert(scroll.bounds, to: nil)
        let close = NSPoint(x: viewport.maxX - 22, y: viewport.maxY - 22)
        guard let host = window.contentView, host.convert(host.bounds, to: nil).contains(close) else {
            fail("The \(label) live Sheet Close location is outside the window", state)
        }
        let dismissals = state.dismissals
        state.editedCloseStarted = ProcessInfo.processInfo.systemUptime
        defer { state.editedCloseStarted = nil }
        var delivered: [NSEvent.EventType] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            let location = event.locationInWindow
            if event.window === window, abs(location.x - close.x) < 1, abs(location.y - close.y) < 1 {
                delivered.append(event.type)
                state.recordEditedClose("close click phase=\(event.type.rawValue), eventWindow=\(event.windowNumber), " +
                                        "currentPhase=\(String(describing: app.currentEvent?.type.rawValue)), " +
                                        "editingOriginal=\(window.firstResponder === editor)")
            }
            return event
        }
        guard let monitor else { fail("Could not observe the Sheet's native close click", state) }
        let closed: Bool
        do {
            defer { NSEvent.removeMonitor(monitor) }
            print("Sheet \(label) close mouse target \(close), viewport \(viewport)")
            click(close, app: app)
            closed = await waitUntil({ !state.presented && state.dismissals >= dismissals + 1 })
        }
        guard delivered == [.leftMouseDown, .leftMouseUp] else {
            fail("The \(label) close click did not deliver both mouse phases to the Sheet window", state)
        }
        guard closed, state.dismissals == dismissals + 1 else {
            fail("The \(label) close click did not dismiss exactly once", state)
        }
        let mirrorBeforeKey = await waitUntil({ state.triggerFocused })
        guard window.isKeyWindow else { fail("The \(label) Sheet owner stopped being key", state) }
        state.recordEditedClose("before native d: mirrorObserved=\(mirrorBeforeKey)")
        await pressEditedCloseKey(2, "d", name: "d reopen", window: window, state: state, app: app)
        state.recordEditedClose("after native d delivery")
        guard await waitUntil({ state.presented && state.sheetDraftProbe?.window === window }),
              state.dismissals == dismissals + 1 else {
            fail("Native d did not reopen the \(label) Sheet after edited Close (mirrorObserved=\(mirrorBeforeKey))", state)
        }
        print("Sheet \(label) native d reopened after edited Close; trigger mirror before d=\(mirrorBeforeKey)")
        state.editedCloseStarted = nil
        // Wait for the fresh panel and its default focus to settle before sending Escape.
        try? await Task.sleep(for: .milliseconds(300))
        await pressEditedCloseKey(53, "\u{001b}", name: "Escape after reopen", window: window, state: state, app: app)
        guard await waitUntil({ !state.presented && state.dismissals == dismissals + 2 }) else {
            fail("Escape did not close the keyboard-reopened \(label) Sheet exactly once", state)
        }
    }

    @MainActor
    private static func pressEditedCloseKey(
        _ code: UInt16, _ characters: String, name: String, window: NSWindow,
        state: PresentationResult, app: NSApplication
    ) async {
        guard queuesFixedCapKeys else {
            press(code, characters, app: app)
            return
        }
        guard window.isKeyWindow else { fail("The owner window is not key before \(name)", state) }
        let enqueuedAfter = ProcessInfo.processInfo.systemUptime
        var delivered: [NSEvent.EventType] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard event.keyCode == code, event.timestamp >= enqueuedAfter else { return event }
            let current = app.currentEvent
            let currentKey: UInt16? = current.flatMap {
                $0.type == .keyDown || $0.type == .keyUp ? $0.keyCode : nil
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - enqueuedAfter) * 1_000
            print("Sheet native key \(name) +\(elapsed)ms phase=\(event.type.rawValue) keyCode=\(event.keyCode), " +
                  "eventWindow=\(event.windowNumber), ownerWindow=\(window.windowNumber), ownerIsKey=\(window.isKeyWindow), " +
                  "currentPhase=\(String(describing: current?.type.rawValue)), " +
                  "currentKey=\(String(describing: currentKey)), currentWindow=\(String(describing: current?.windowNumber))")
            if event.window === window { delivered.append(event.type) }
            return event
        }
        guard let monitor else { fail("Could not observe queued native \(name) phases", state) }
        defer { NSEvent.removeMonitor(monitor) }
        press(code, characters, app: app)
        guard await waitUntil({ delivered.count >= 2 }), delivered == [.keyDown, .keyUp] else {
            fail("Queued native \(name) did not deliver one down/up pair to the owner window", state)
        }
    }

    @MainActor
    private static func verifyUncappedSheet(window: NSWindow, state: PresentationResult, app: NSApplication) async {
        // Passing zero leaves the cap unset through the public API. Open a new presentation for this control.
        let dismissals = state.dismissals
        state.sheetCap = 0
        press(2, "d", app: app)
        guard await waitUntil({ state.presented }) else { fail("Could not open the uncapped Sheet", state) }
        try? await Task.sleep(for: .milliseconds(300))
        guard let footer = state.panelMotionProbe, footer.window === window,
              let scroll = state.sheetDraftProbe?.enclosingScrollView, footer.enclosingScrollView !== scroll else {
            fail("The uncapped Sheet footer must stay outside the body scroll view", state)
        }
        let footerBefore = footer.convert(footer.bounds, to: nil)
        let bodyBefore = scroll.documentVisibleRect
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: -100, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else {
            fail("Could not synthesize the uncapped Sheet wheel event", state)
        }
        scroll.scrollWheel(with: event)
        guard await waitUntil({ abs(scroll.documentVisibleRect.minY - bodyBefore.minY) > 20 }),
              footer.convert(footer.bounds, to: nil) == footerBefore else {
            fail("The uncapped Sheet did not scroll its body independently of its footer", state)
        }
        click(NSPoint(x: footerBefore.midX, y: footerBefore.midY), app: app)
        guard await waitUntil({ state.sheetFooterActivations == 2 }), state.presented else {
            fail("The uncapped Sheet footer action did not remain clickable", state)
        }
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented && state.triggerFocused && state.dismissals == dismissals + 1 }) else {
            fail("The uncapped Sheet did not close once and return focus", state)
        }
        print("Uncapped Sheet body wheel moved independently and the fixed footer accepted a mouse click")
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
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            if queuesFixedCapKeys {
                app.postEvent(event, atStart: false)
            } else {
                app.sendEvent(event)
            }
        }
    }
}
