import AppKit
import QuartzCore
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    @Published var rtlPreset = StylePreset.nova
    var triggerFocused = false
    var dismissals = 0
    var vetoEdgeDismissal = false
    var vetoedEdgeDismissals = 0
    var backgroundActivations = 0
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
                isPresented: edgePresentation, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                if kind == .sheetRTL {
                    VStack(spacing: 0) {
                        Input("الاسم", text: $state.name)
                            .shadcnTheme(Theme(preset: useNova ? state.rtlPreset : .nova))
                            .overlay {
                                if useNova {
                                    SheetPanelMotionWitness(state: state)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                        if CommandLine.arguments.contains("--scroll-position") {
                            Color.clear.frame(height: 800).accessibilityHidden(true)
                        }
                    }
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
            .shadcnTheme(edgeTheme)
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var edgeTheme: Theme {
        if kind == .sheetTrailingNova { return Theme(preset: .nova) }
        if kind == .sheetRTL && useNova { return Theme(preset: state.rtlPreset) }
        return Theme()
    }

    private var edgePresentation: Binding<Bool> {
        Binding(get: { state.presented }, set: { presented in
            if !presented, state.vetoEdgeDismissal {
                state.vetoedEdgeDismissals += 1
            } else {
                state.presented = presented
            }
        })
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
            if kind != .sheetTrailingNova {
                Button("Background action") { state.backgroundActivations += 1 }
                    .keyboardShortcut("b", modifiers: [])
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
                    .keyboardShortcut("b", modifiers: [])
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
            if kind == .sheetRTL, useNova, CommandLine.arguments.contains("--scroll-position") {
                await verifyRTLThemeScrollPosition(state)
                print("PASS: The open RTL Sheet preserves its scroll position across themes")
                exit(0)
            }
            let rtlMotion = kind == .sheetRTL && useNova && !disablesAnimations && !state.reduceMotion
            let openPanel = rtlMotion ? state.panelSample(in: window) : nil
            if rtlMotion, openPanel == nil {
                fail("The RTL Nova Sheet must expose its settled panel before dismissal", state)
            }
            press(53, "\u{1b}", app: app)
            if kind.rawValue.hasPrefix("sheet-"), !disablesAnimations,
               !state.reduceMotion {
                guard await waitUntil({ !state.presented }), state.dismissals == 1 else {
                    fail("The edge Sheet did not enter its exit transition", state)
                }
                press(11, "b", app: app)
            }
            if let openPanel {
                guard await waitUntil({
                    guard let moving = state.panelSample(in: window), moving.opacity > 0.01 else { return false }
                    return (0.5..<40.5).contains(openPanel.x - moving.x)
                }) else {
                    fail("The RTL trailing Nova Sheet must exit toward the physical left edge", state)
                }
                print("PASS: The RTL trailing Nova Sheet exits toward the left edge")
            }
            guard await waitUntil({ !state.presented && state.dismissals == 2 && state.triggerFocused && window.isKeyWindow }) else {
                fail("Escape did not dismiss the reopened presentation or restore focus", state)
            }
            guard state.backgroundActivations == 0 else { fail("Keyboard activated background content", state) }
            print("PASS: \(kind.rawValue) Escape dismisses the reopened presentation and restores the trigger")
            if kind.rawValue.hasPrefix("sheet-") {
                press(11, "b", app: app)
                guard await waitUntil({ state.backgroundActivations == 1 }) else {
                    fail("The background shortcut did not return after the edge Sheet exited", state)
                }
                state.backgroundActivations = 0
                print("PASS: \(kind.rawValue) isolates background shortcuts until the exit completes")
            }
            if kind == .sheetTrailingNova {
                await verifyNovaDismissalHitTesting(state, in: window, app: app)
            }
            if kind == .sheetTop || kind == .sheetBottom {
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else { fail("Could not reopen the short Sheet", state) }
                try? await Task.sleep(for: .milliseconds(300))
                let bounds = window.contentLayoutRect
                click(NSPoint(x: bounds.midX, y: bounds.midY), app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }) else {
                    fail("The short Sheet must leave the center backdrop available for dismissal", state)
                }
                print("PASS: \(kind.rawValue) fits short content under the height cap")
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
                    if useNova {
                        let selection = NSRange(location: 1, length: 2)
                        editor.setSelectedRange(selection)
                        for preset in [StylePreset.vega, .nova] {
                            state.rtlPreset = preset
                            try? await Task.sleep(for: .milliseconds(140))
                            guard state.presented, state.dismissals == 2,
                                  window.firstResponder === editor, editor.selectedRange() == selection else {
                                fail("Changing the open RTL Sheet theme must preserve the editor and its selection", state)
                            }
                        }
                        print("PASS: The open RTL Sheet preserves its editor and selection across themes")
                        if CommandLine.arguments.contains("--marked-text") {
                            let composition = "入力"
                            editor.setMarkedText(
                                composition,
                                selectedRange: NSRange(location: 0, length: 1),
                                replacementRange: NSRange(location: state.name.utf16.count, length: 0)
                            )
                            guard editor.hasMarkedText() else {
                                fail("The field editor did not begin marked-text composition", state)
                            }
                            let range = editor.markedRange()
                            let selection = editor.selectedRange()
                            for preset in [StylePreset.vega, .nova] {
                                state.rtlPreset = preset
                                try? await Task.sleep(for: .milliseconds(140))
                                let text = editor.string as NSString
                                guard state.presented, state.dismissals == 2,
                                      window.firstResponder === editor, editor.hasMarkedText(),
                                      editor.markedRange() == range, editor.selectedRange() == selection,
                                      NSMaxRange(range) <= text.length, text.substring(with: range) == composition else {
                                    fail("Changing the open RTL Sheet theme must preserve marked text and its selection", state)
                                }
                            }
                            editor.unmarkText()
                            print("PASS: The open RTL Sheet preserves marked text across themes")
                            exit(0)
                        }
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
                if kind == .sheetTrailing {
                    guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                        fail("The trailing Sheet must have an active field editor before a vetoed close", state)
                    }
                    state.vetoEdgeDismissal = true
                    click(backdrop, app: app)
                    guard await waitUntil({ state.vetoedEdgeDismissals == 1 }),
                          window.firstResponder === editor, state.presented, state.dismissals == 2 else {
                        fail("Vetoing backdrop dismissal must leave the field editor and Sheet active", state)
                    }
                    state.vetoEdgeDismissal = false
                }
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
            print("PASS: \(kind.rawValue) presentation focus audit completed")
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyRTLThemeScrollPosition(_ state: PresentationResult) async {
        guard let scroll = state.panelMotionProbe?.enclosingScrollView, let document = scroll.documentView else {
            fail("The taller RTL Sheet did not create a native scroll view", state)
        }
        let clip = scroll.contentView
        let original = clip.bounds.origin
        let low = document.frame.minY
        let high = document.frame.maxY - clip.bounds.height
        guard high - low >= 180 else { fail("The RTL Sheet must have a scrollable area", state) }
        let target = original.y < (low + high) / 2 ? original.y + 90 : original.y - 90
        clip.scroll(to: CGPoint(x: original.x, y: target))
        scroll.reflectScrolledClipView(clip)
        try? await Task.sleep(for: .milliseconds(140))
        let applied = clip.bounds.origin.y
        guard abs(applied - original.y) > 40 else { fail("The RTL Sheet did not scroll", state) }
        for preset in [StylePreset.vega, .nova] {
            state.rtlPreset = preset
            try? await Task.sleep(for: .milliseconds(160))
            guard state.presented, state.dismissals == 1,
                  let current = state.panelMotionProbe?.enclosingScrollView,
                  abs(current.contentView.bounds.origin.y - applied) <= 1 else {
                fail("Changing the open RTL Sheet theme moved its scroll position", state)
            }
        }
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
            fail("Inconclusive Nova Sheet exit probe: both taps must be observed within the measured window. " +
                 "host=\(hostResult), underlying=\(underlyingResult)", state)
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
            if let first = delivered.first, let last = delivered.last {
                // Center both phases in the interval so a late mouse-up does not
                // keep missing the window after a correctly timed mouse-down.
                let midpoint = first.elapsed + (last.elapsed - first.elapsed) / 2
                delay = min(max(delay + target - midpoint, 0.105), 0.190)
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
            app.sendEvent(event)
        }
    }
}
