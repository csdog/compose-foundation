import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var dismissalRequests = 0
    var acceptsDismissal = true
    var reduceMotion: Bool?
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case novaDrawer = "drawer-nova"
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder var body: some View {
        switch kind {
        case .drawer:
            trigger.modifier(Drawer(isPresented: $state.presented, title: "Audit drawer", onDismiss: dismissed) {
                content
            })
        case .novaDrawer:
            trigger.modifier(Drawer(
                isPresented: novaPresentation, title: "Audit drawer", description: "Keyboard isolation",
                onDismiss: dismissed
            ) {
                content
            })
            .shadcnTheme(Theme(preset: .nova))
            .onAppear { state.reduceMotion = reduceMotion }
        case .dialog:
            trigger.modifier(Dialog(isPresented: $state.presented, title: "Audit dialog", onDismiss: dismissed) {
                content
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
                .keyboardShortcut("b", modifiers: [])
            Spacer()
        }
        .frame(width: 420, height: 330)
    }

    private var content: some View {
        Text("Presentation content").frame(height: 44)
    }

    private var novaPresentation: Binding<Bool> {
        Binding(get: { state.presented }, set: { next in
            if !next {
                state.dismissalRequests += 1
                guard state.acceptsDismissal else { return }
            }
            state.presented = next
        })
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

            if kind == .novaDrawer {
                await verifyNovaModalGate(state, app: app)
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
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaModalGate(_ state: PresentationResult, app: NSApplication) async {
        guard let reduceMotion = state.reduceMotion,
              reduceMotion == NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            fail("SwiftUI did not receive the system Reduce Motion setting", state)
        }
        print("macOS Reduce Motion=\(reduceMotion)")

        press(11, "b", app: app)
        guard await waitUntil({ state.backgroundActivations == 1 }) else {
            fail("The background shortcut failed while the Drawer was closed", state)
        }

        state.presented = true
        try? await Task.sleep(for: .milliseconds(500))
        state.acceptsDismissal = false
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ state.dismissalRequests == 1 }), state.presented, state.dismissals == 0 else {
            fail("The controlled binding failed to veto dismissal", state)
        }
        press(11, "b", app: app)
        await verifyBackgroundBlocked(state, during: "vetoed dismissal")
        state.acceptsDismissal = true

        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented }) else { fail("Could not start Drawer dismissal", state) }
        if !reduceMotion {
            try? await Task.sleep(for: .milliseconds(80))
            guard state.dismissals == 0 else { fail("The transition ended before the keyboard probe", state) }
            press(11, "b", app: app)
            await verifyBackgroundBlocked(state, during: "animated dismissal")
            guard state.dismissals == 0 else { fail("The keyboard probe missed the animated exit", state) }

            state.presented = true
            try? await Task.sleep(for: .milliseconds(550))
            guard state.presented, state.dismissals == 0 else {
                fail("Reopening did not cancel the interrupted dismissal", state)
            }
            press(11, "b", app: app)
            await verifyBackgroundBlocked(state, during: "reversed dismissal")
            press(53, "\u{1b}", app: app)
        }

        guard await waitUntil({ !state.presented && state.dismissals == 1 && state.triggerFocused }) else {
            fail("Final dismissal did not restore focus exactly once", state)
        }
        press(11, "b", app: app)
        guard await waitUntil({ state.backgroundActivations == 2 }) else {
            fail("The background shortcut failed after the dismissal", state)
        }
        print("PASS: Nova Drawer isolates background keyboard input and restores it after dismissal")
    }

    @MainActor
    private static func verifyBackgroundBlocked(_ state: PresentationResult, during phase: String) async {
        try? await Task.sleep(for: .milliseconds(45))
        guard state.backgroundActivations == 1 else {
            fail("The background shortcut fired during \(phase)", state)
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
        print("FAIL \(message): presented=\(state.presented), triggerFocused=\(state.triggerFocused), dismissals=\(state.dismissals)")
        exit(1)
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
