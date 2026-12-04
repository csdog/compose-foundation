import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var reduceMotion: Bool?
    var panelMounted = false
    var panelDisappearedAt: TimeInterval?
    var nativePanelDetachedAt: TimeInterval?
    weak var nativePanel: NSView?
    var backdropCallback: BackdropCallback?
    var triggerKeys = 0
    var rejectsSheetClose = false
    var sheetCloseRequests = 0

    var controlledSheetPresentation: Binding<Bool> {
        Binding(get: { self.presented }, set: { value in
            if !value {
                self.sheetCloseRequests += 1
                guard !self.rejectsSheetClose else { return }
            }
            self.presented = value
        })
    }
}

private struct BackdropCallback {
    let time: TimeInterval
    let panelMounted: Bool
    let nativePanelAttached: Bool
    let fieldEditorActive: Bool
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
    let traceBackdrop: Bool
    let verifiesBackdropVeto: Bool
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                isPresented: verifiesBackdropVeto ? state.controlledSheetPresentation : $state.presented,
                title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                sheetForm
            }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
            .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
        case .sheet:
            trigger.modifier(FoundationSheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var sheetForm: some View {
        Group {
            if kind == .sheetRTL {
                FoundationInput("الاسم", text: $state.name)
                    .foundationTheme(FoundationTheme(preset: .nova))
            } else {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
            }
        }
        .background {
            if traceBackdrop {
                SheetPanelWitness(state: state)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .onAppear { state.panelMounted = true }
                    .onDisappear {
                        state.panelMounted = false
                        state.panelDisappearedAt = ProcessInfo.processInfo.systemUptime
                    }
            }
        }
    }

    private var trigger: some View {
        VStack {
            Button("Open \(kind.rawValue)") { state.presented = true }
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.triggerKeys += 1
                    state.presented = true
                    return .handled
                }
            Button("Background action") { state.backgroundActivations += 1 }
            Spacer()
        }
        .frame(width: 420, height: 330)
        .onAppear { state.reduceMotion = reduceMotion }
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private func dismissed() {
        state.dismissals += 1
        if traceBackdrop {
            state.backdropCallback = BackdropCallback(
                time: ProcessInfo.processInfo.systemUptime,
                panelMounted: state.panelMounted,
                nativePanelAttached: state.nativePanel?.window != nil,
                fieldEditorActive: (NSApp.keyWindow?.firstResponder as? NSTextView)?.isFieldEditor == true
            )
        }
        focused = true
    }
}

private struct SheetPanelWitness: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        let witness = NativeSheetPanelWitness()
        witness.detached = { state.nativePanelDetachedAt = ProcessInfo.processInfo.systemUptime }
        state.nativePanel = witness
        return witness
    }

    func updateNSView(_ witness: NSView, context: Context) {}
}

private final class NativeSheetPanelWitness: NSView {
    var detached: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detached?() }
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
        let backdropMode = CommandLine.arguments.dropFirst(2).first
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let probe = PresentationProbe(state: state, kind: kind, traceBackdrop: backdropMode != nil,
                                      verifiesBackdropVeto: backdropMode == "rtl-veto")
        if backdropMode == "caller-disabled" {
            window.contentView = NSHostingView(rootView: probe.transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            })
        } else {
            window.contentView = NSHostingView(rootView: probe)
        }
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            guard await waitUntil({ window.isKeyWindow }) else { fail("Parent window did not become key", state) }

            if let backdropMode {
                await verifySheetBackdrop(state, kind: kind, mode: backdropMode, app: app, window: window)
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
                let backdrop = NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10)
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
    private static func verifySheetBackdrop(
        _ state: PresentationResult, kind: PresentationKind, mode: String, app: NSApplication, window: NSWindow
    ) async {
        let verifiesBackdropVeto = mode == "rtl-veto"
        let acceptsDismissal = (kind == .sheetTrailing || kind == .sheetRTL)
            && ["normal", "reduced", "caller-disabled"].contains(mode)
        guard acceptsDismissal || (kind == .sheetRTL && verifiesBackdropVeto) else {
            fail("Use sheet-trailing or sheet-rtl with a supported backdrop mode", state)
        }
        let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        print("macOS Reduce Motion system=\(systemReduced), SwiftUI=\(String(describing: state.reduceMotion))")
        print("Sheet caller disables animations: \(mode == "caller-disabled")")
        guard systemReduced == (mode == "reduced") && state.reduceMotion == systemReduced else {
            fail("System Reduce Motion and SwiftUI did not enter the requested mode", state)
        }

        state.presented = true
        guard await waitUntil({ state.panelMounted && state.nativePanel?.window === window }) else {
            fail("The Sheet panel and its native view were never attached", state)
        }
        try? await Task.sleep(for: .milliseconds(300))
        click(NSPoint(x: 205, y: 225), app: app)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }) else {
            fail("The form did not receive a native field editor before backdrop dismissal", state)
        }
        if kind == .sheetRTL, let editor = window.firstResponder as? NSTextView {
            editor.setSelectedRange(NSRange(location: state.name.utf16.count, length: 0))
            press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!), app: app)
        }
        press(0, "a", app: app)
        guard await waitUntil({ kind == .sheetRTL ? state.name == "Pedrao" : state.name.contains("a") }) else {
            fail("The focused form did not accept text", state)
        }

        let backdrop = NSPoint(x: kind == .sheetRTL ? 410 : 10, y: 10)
        if verifiesBackdropVeto {
            await verifyRetainedFieldEditor(state, backdrop: backdrop, app: app, window: window)
        }
        var backdropDelivery: TimeInterval?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            if event.windowNumber == window.windowNumber && event.locationInWindow == backdrop && backdropDelivery == nil {
                backdropDelivery = ProcessInfo.processInfo.systemUptime
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        click(backdrop, app: app)
        if !verifiesBackdropVeto { click(backdrop, app: app) }
        guard await waitUntil({ !state.presented && state.backdropCallback != nil }),
              let delivered = backdropDelivery, let callback = state.backdropCallback else {
            fail("The delivered backdrop clicks did not close the Sheet and call onDismiss", state)
        }
        guard await waitUntil({ !state.panelMounted && state.nativePanel?.window == nil }) else {
            fail("The Sheet form stayed attached after backdrop dismissal", state)
        }
        print("Sheet backdrop timeline in ms from mouse up: onDismiss=\((callback.time - delivered) * 1_000), " +
              "SwiftUI disappearance=\(relativeMilliseconds(state.panelDisappearedAt, from: delivered)), " +
              "AppKit detachment=\(relativeMilliseconds(state.nativePanelDetachedAt, from: delivered)), " +
              "at callback: mounted=\(callback.panelMounted), nativeAttached=\(callback.nativePanelAttached), " +
              "fieldEditor=\(callback.fieldEditorActive)")
        guard await waitUntil({ state.triggerFocused && window.isKeyWindow }) else {
            fail("Backdrop dismissal did not restore focus to the opener", state)
        }
        press(2, "d", app: app)
        guard await waitUntil({ state.presented && state.triggerKeys == 1 && state.nativePanel?.window === window }) else {
            fail("The restored opener did not receive its key and reopen the Sheet", state)
        }
        print("Sheet backdrop restored opener: hardware key deliveries=\(state.triggerKeys)")
        try? await Task.sleep(for: .milliseconds(300))
        guard state.dismissals == 1 && state.backgroundActivations == 0 && state.presented else {
            fail("Repeated backdrop clicks must dismiss once and keep the keyboard-reopened Sheet presented", state)
        }
        if verifiesBackdropVeto && state.sheetCloseRequests != 2 {
            fail("Expected one rejected and one accepted backdrop request, got \(state.sheetCloseRequests)", state)
        }
        guard !callback.panelMounted && !callback.nativePanelAttached && !callback.fieldEditorActive else {
            fail("onDismiss ran before the Sheet form and its field editor were removed", state)
        }
        print("PASS: \(kind.rawValue) \(mode) Sheet backdrop removes the form before one callback and restores keyboard opening")
    }

    @MainActor
    private static func verifyRetainedFieldEditor(
        _ state: PresentationResult, backdrop: NSPoint, app: NSApplication, window: NSWindow
    ) async {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
            fail("The RTL Sheet must retain its native field editor after typing", state)
        }
        state.rejectsSheetClose = true
        click(backdrop, app: app)
        guard await waitUntil({ state.sheetCloseRequests == 1 }), state.presented, state.dismissals == 0,
              state.nativePanel?.window === window, window.firstResponder === editor else {
            fail("Vetoing the RTL Sheet backdrop must retain its current native field editor (requests=\(state.sheetCloseRequests))", state)
        }
        press(11, "b", app: app)
        guard await waitUntil({ state.name == "Pedrabo" }), window.firstResponder === editor else {
            fail("The same RTL Sheet field editor did not receive the next key after the veto", state)
        }
        state.rejectsSheetClose = false
        print("PASS: RTL Sheet backdrop veto keeps the same native field editor and subsequent typing")
    }

    private static func relativeMilliseconds(_ time: TimeInterval?, from start: TimeInterval) -> String {
        guard let time else { return "unobserved" }
        return String(format: "%.3f", (time - start) * 1_000)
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
