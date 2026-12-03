import AppKit
import QuartzCore
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Pedro"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    @Published var standardSheetEdge = Edge.top
    var reduceMotion: Bool?
    weak var sheetWitness: NSView?

    func sheetCenterY(in window: NSWindow) -> CGFloat? {
        guard let witness = sheetWitness, witness.window === window,
              let layer = witness.layer?.presentation(), layer.superlayer != nil,
              !layer.bounds.isEmpty else { return nil }
        var ancestor: CALayer? = layer
        while let current = ancestor {
            guard !current.isHidden, current.opacity > 0 else { return nil }
            ancestor = current.superlayer
        }
        let center = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        let y = layer.convert(center, to: nil).y
        return y.isFinite ? y : nil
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
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    let useNova: Bool
    let measureStandardSheet: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    @ViewBuilder var body: some View {
        if measureStandardSheet {
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "Audit sheet", side: state.standardSheetEdge,
                onDismiss: dismissed
            ) {
                Text("Short standard panel")
                    .frame(height: 30)
                    .overlay(StandardSheetMotionWitness(state: state).allowsHitTesting(false).accessibilityHidden(true))
            })
            .shadcnTheme(Theme(preset: .vega))
            .onAppear { state.reduceMotion = reduceMotion }
        } else {
            focusPresentation
        }
    }

    @ViewBuilder private var focusPresentation: some View {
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
        case .sheetTrailing, .sheetLeading, .sheetTop, .sheetBottom:
            trigger.modifier(Sheet(
                isPresented: $state.presented, title: "Audit sheet", description: "An edge presentation",
                side: kind.sheetEdge, onDismiss: dismissed
            ) {
                TextField("Name", text: $state.name)
                    .textFieldStyle(.plain)
                    .frame(height: 44)
            })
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
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.presented = true
                    return .handled
                }
            Button("Background action") { state.backgroundActivations += 1 }
            Spacer()
        }
        .frame(width: 420, height: measureStandardSheet ? 520 : 330)
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private func dismissed() {
        state.dismissals += 1
        focused = true
    }
}

private struct StandardSheetMotionWitness: NSViewRepresentable {
    let state: PresentationResult

    func makeNSView(context: Context) -> NSView {
        let view = WitnessView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        state.sheetWitness = view
    }

    private final class WitnessView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
        let measureStandardSheet = CommandLine.arguments.contains("--check-standard-sheet-distance")
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: measureStandardSheet ? 520 : 330),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "\(kind.rawValue.capitalized) Focus Audit"
        let disablesAnimations = CommandLine.arguments.contains("--no-animation")
        let useNova = CommandLine.arguments.contains("--nova")
        window.contentView = NSHostingView(rootView: PresentationProbe(
            state: state, kind: kind, useNova: useNova, measureStandardSheet: measureStandardSheet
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

            if measureStandardSheet {
                await verifyStandardSheetDistance(state, in: window, app: app, disablesAnimations: disablesAnimations)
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
            if kind == .dialogCentered || kind == .sheetTrailing {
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
                if kind == .dialogCentered, (window.firstResponder as? NSTextView)?.isFieldEditor != true {
                    fail("The centered form must hold its AppKit field editor before the backdrop click", state)
                }
                click(NSPoint(x: 10, y: 10), app: app)
                guard await waitUntil({ !state.presented && state.dismissals == 3 && state.triggerFocused }),
                      kind != .dialogCentered || window.isKeyWindow else {
                    fail("The backdrop did not dismiss and restore the trigger", state)
                }
                if kind == .dialogCentered {
                    await verifyCenteredDialogReopens(state, app: app)
                } else {
                    print("PASS: \(kind.rawValue) accepts form input and backdrop dismissal")
                }
            }
            exit(0)
        }
        app.run()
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

    private struct SheetSample {
        let milliseconds: Double
        let centerY: CGFloat
    }

    private struct SheetTrace {
        let edge: Edge
        let settledY: CGFloat
        let opening: [SheetSample]
        let closing: [SheetSample]
    }

    @MainActor
    private static func verifyStandardSheetDistance(
        _ state: PresentationResult, in window: NSWindow, app: NSApplication, disablesAnimations: Bool
    ) async {
        guard state.reduceMotion == false, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !disablesAnimations, let viewportHeight = window.contentView?.bounds.height else {
            fail("The standard Sheet distance probe requires native animations", state)
        }
        var traces: [SheetTrace] = []
        for edge in [Edge.top, .bottom] {
            state.standardSheetEdge = edge
            let priorDismissals = state.dismissals
            let openStart = ProcessInfo.processInfo.systemUptime
            state.presented = true
            let opening = await sampleStandardSheet(state, in: window, since: openStart)
            guard let settled = opening.last, settled.milliseconds >= 280,
                  opening.suffix(3).allSatisfy({ abs($0.centerY - settled.centerY) < 1 }) else {
                fail("The standard Sheet witness did not reach a stable dock", state)
            }
            let closeStart = ProcessInfo.processInfo.systemUptime
            press(53, "\u{1b}", app: app)
            let closing = await sampleStandardSheet(state, in: window, since: closeStart)
            guard !state.presented, state.dismissals == priorDismissals + 1, state.triggerFocused,
                  state.sheetCenterY(in: window) == nil, state.backgroundActivations == 0 else {
                fail("The standard Sheet Escape did not finish one dismissal and restore focus", state)
            }
            traces.append(SheetTrace(edge: edge, settledY: settled.centerY, opening: opening, closing: closing))
        }

        // The same witness has an identical position within both panels. Only the docking edge changes.
        let topToBottom = traces[0].settledY - traces[1].settledY
        let panelHeight = viewportHeight - abs(topToBottom)
        print("Standard Sheet Vega viewport=\(viewportHeight) pt panel=\(panelHeight) pt docks=\(traces.map(\.settledY))")
        guard panelHeight >= 60, panelHeight < viewportHeight / 3 else {
            fail("The witness did not measure two opposite short-panel docks", state)
        }
        // Derive outward polarity from the docks because AppKit layer hierarchies can flip their Y axis.
        let towardsTop: CGFloat = topToBottom > 0 ? 1 : -1
        var failures: [String] = []
        for trace in traces {
            let outward = trace.edge == .top ? towardsTop : -towardsTop
            for (phase, samples) in [("opening", trace.opening), ("closing", trace.closing)] {
                let offsets = samples.map { outward * ($0.centerY - trace.settledY) }
                let peak = offsets.max() ?? 0
                print("Standard Sheet \(trace.edge) \(phase) peak=\(peak) pt")
                for (sample, offset) in zip(samples, offsets) {
                    print("Standard Sheet \(trace.edge) \(phase) t=\(sample.milliseconds) ms offset=\(offset) pt")
                }
                guard samples.count >= 3, let first = samples.first, first.milliseconds <= 65,
                      offsets.contains(where: { $0 > panelHeight * 0.1 && $0 < panelHeight * 0.6 }) else {
                    failures.append("\(trace.edge) \(phase) did not observe the moving part")
                    continue
                }
                guard (offsets.min() ?? 0) >= -3, peak >= panelHeight * 0.6, peak <= panelHeight + 8 else {
                    failures.append("\(trace.edge) \(phase) moved \(peak) pt instead of \(panelHeight) pt toward its edge")
                    continue
                }
            }
        }
        guard failures.isEmpty else { fail(failures.joined(separator: ", "), state) }
        print("PASS: Standard Sheet top and bottom travel follows the panel height")
    }

    @MainActor
    private static func sampleStandardSheet(
        _ state: PresentationResult, in window: NSWindow, since start: TimeInterval
    ) async -> [SheetSample] {
        var samples: [SheetSample] = []
        let deadline = start + 0.34
        repeat {
            if let y = state.sheetCenterY(in: window) {
                let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1_000
                samples.append(SheetSample(milliseconds: milliseconds, centerY: y))
            }
            try? await Task.sleep(for: .milliseconds(8))
        } while ProcessInfo.processInfo.systemUptime < deadline
        return samples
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
