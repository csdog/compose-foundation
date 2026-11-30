import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    weak var panelMotionProbe: NSView?

    var panelPresentationX: CGFloat? {
        guard let probe = panelMotionProbe, let root = probe.window?.contentView?.layer,
              let layer = probe.layer?.presentation(), !layer.bounds.isEmpty else { return nil }
        var ancestor = layer.superlayer
        while let current = ancestor {
            if current.model() === root {
                let center = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                let x = layer.convert(center, to: current).x
                return x.isFinite ? x : nil
            }
            ancestor = current.superlayer
        }
        return nil
    }
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case drawerNova = "drawer-nova"
    case drawerRhea = "drawer-rhea"
    case dialogCentered = "dialog-centered"
    case sheetTrailing = "sheet-trailing"
    case sheetNova = "sheet-nova"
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
            edgeSheet
        case .sheetNova:
            edgeSheet.foundationTheme(FoundationTheme(preset: .nova))
        case .sheet:
            trigger.modifier(FoundationSheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var edgeSheet: some View {
        trigger.modifier(FoundationSheet(
            isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
            side: kind.sheetEdge, onDismiss: dismissed
        ) {
            TextField("Name", text: $state.name)
                .textFieldStyle(.plain)
                .frame(height: 44)
                .background {
                    if kind == .sheetNova {
                        PanelMotionProbe(state: state)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }.maximumPanelHeight(kind == .sheetTop || kind == .sheetBottom ? 220 : 330))
        .environment(\.layoutDirection, kind == .sheetRTL ? .rightToLeft : .leftToRight)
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

private struct PanelMotionProbe: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        state.panelMotionProbe = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        state.panelMotionProbe = view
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
            let testsBackdropRetaps = kind == .sheetTrailing || kind == .sheetNova
            if kind == .dialogCentered || testsBackdropRetaps {
                press(2, "d", app: app)
                guard await waitUntil({ state.presented }) else { fail("Could not reopen the presentation", state) }
                try? await Task.sleep(for: .milliseconds(300))
                let field = kind == .dialogCentered ? NSPoint(x: 85, y: 134) : NSPoint(x: 205, y: 225)
                click(field, app: app)
                try? await Task.sleep(for: .milliseconds(120))
                press(0, "a", app: app)
                guard await waitUntil({ state.presented && state.name.contains("a") }) else {
                    fail("The form did not accept typed text", state)
                }
                let backdrop = NSPoint(x: 10, y: 10)
                click(backdrop, app: app)
                if testsBackdropRetaps {
                    click(backdrop, app: app)
                }
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }) else {
                    fail("The backdrop did not dismiss and restore the trigger", state)
                }
                if testsBackdropRetaps {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard state.dismissals == 3 && state.backgroundActivations == 0 else {
                        fail("Repeated backdrop taps must dismiss once without activating the background", state)
                    }
                    press(2, "d", app: app)
                    guard await waitUntil({ state.presented }) else {
                        fail("The restored trigger did not reopen after repeated backdrop taps", state)
                    }
                    print("PASS: \(kind.rawValue) accepts form input, dismisses once on backdrop retaps and reopens by keyboard")
                    if kind == .sheetNova {
                        await verifyNovaDismissalReversal(state, app: app, backdrop: backdrop)
                    }
                } else {
                    print("PASS: \(kind.rawValue) accepts form input and backdrop dismissal")
                }
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaDismissalReversal(
        _ state: PresentationResult, app: NSApplication, backdrop: NSPoint
    ) async {
        try? await Task.sleep(for: .milliseconds(350))
        let openPosition = state.panelPresentationX
        let originalCount = state.dismissals
        click(backdrop, app: app)
        guard await waitUntil({ !state.presented }) else {
            fail("Nova Sheet did not start closing from the backdrop", state)
        }

        var intermediatePosition: CGFloat?
        if let openPosition {
            _ = await waitUntil {
                if state.dismissals != originalCount { return true }
                if let position = state.panelPresentationX, position > openPosition + 0.5,
                   position < openPosition + 39.5 {
                    intermediatePosition = position
                    return true
                }
                return false
            }
        }

        if let openPosition, let intermediatePosition {
            // Reverse only after observing movement in the live presentation layer.
            state.presented = true
            try? await Task.sleep(for: .milliseconds(350))
            guard state.presented && state.dismissals == originalCount && state.backgroundActivations == 0 else {
                fail("Reopening during Nova Sheet exit completed a stale dismissal", state)
            }
            press(53, "\u{1b}", app: app)
            guard await waitUntil({
                !state.presented && state.dismissals == originalCount + 1 && state.triggerFocused
            }) else {
                fail("Escape after reversal did not dismiss once and restore the trigger", state)
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !state.presented && state.dismissals == originalCount + 1 && state.triggerFocused else {
                fail("Nova Sheet did not remain closed with a single callback after reversal", state)
            }
            print("PASS: sheet-nova reversed an observed exit (\(openPosition) to \(intermediatePosition) pt) without a stale dismissal")
        } else {
            guard await waitUntil({
                !state.presented && state.dismissals == originalCount + 1 && state.triggerFocused
            }) else {
                fail("Nova Sheet fallback close did not dismiss once and restore the trigger", state)
            }
            print("UNOBSERVED: sheet-nova could not sample an intermediate presentation position. Reversal was not exercised.")
        }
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
