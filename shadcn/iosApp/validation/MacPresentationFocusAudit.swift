import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var drawerPresetOverride: StylePreset?
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var siblingActivations = 0
    var reduceMotion = false
    var backgroundIdentity: UUID?
    var backgroundPreset: StylePreset?
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case drawerNova = "drawer-nova"
    case drawerRhea = "drawer-rhea"
}

@available(macOS 14, *)
@MainActor
private struct BackgroundIdentityProbe: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @State private var identity = UUID()
    let state: PresentationResult

    func body(content: Content) -> some View {
        content.onChange(of: theme.preset, initial: true) { _, preset in
            state.backgroundIdentity = identity
            state.backgroundPreset = preset
        }
    }
}

@available(macOS 14, *)
private struct PresentationProbe: View {
    @ObservedObject var state: PresentationResult
    let kind: PresentationKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    @ViewBuilder var body: some View {
        switch kind {
        case .drawer:
            trigger.modifier(Drawer(isPresented: $state.presented, title: "Audit drawer", onDismiss: dismissed) {
                content
            })
        case .drawerNova, .drawerRhea:
            trigger.modifier(BackgroundIdentityProbe(state: state)).modifier(Drawer(
                isPresented: $state.presented, title: "Audit drawer", description: "A footer-close layout",
                closeTitle: "Cancel", onDismiss: dismissed
            ) {
                content
            })
            .shadcnTheme(Theme(preset: state.drawerPresetOverride ?? (kind == .drawerNova ? .nova : .rhea)))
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
            if kind != .drawerNova {
                Button("Background action") { state.backgroundActivations += 1 }
            }
            Spacer()
        }
        .frame(width: 420, height: 330)
        .onAppear { state.reduceMotion = reduceMotion }
        .overlay(alignment: .topLeading) {
            if kind == .drawerNova {
                Button("Background action") { state.backgroundActivations += 1 }
                    .frame(width: 110, height: 40)
                    .padding(.leading, 20)
                    .padding(.top, 55)
            }
        }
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
        window.contentView = NSHostingView(rootView: ZStack(alignment: .topTrailing) {
            if kind == .drawerNova {
                Button("Sibling action") { state.siblingActivations += 1 }
                    .frame(width: 110, height: 40)
                    .padding(.trailing, 20)
                    .padding(.top, 55)
            }
            PresentationProbe(state: state, kind: kind)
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
            if kind == .drawerNova {
                await verifyNovaBackground(state, window: window, app: app)
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func verifyNovaBackground(_ state: PresentationResult, window: NSWindow, app: NSApplication) async {
        let points = [NSPoint(x: 75, y: 255), NSPoint(x: 345, y: 255)]
        let systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        print("macOS Reduce Motion system=\(systemReduceMotion), SwiftUI=\(state.reduceMotion)")
        guard state.reduceMotion == systemReduceMotion else { fail("Reduce Motion settings did not agree", state) }
        var expectedDismissals = 2
        if !state.reduceMotion {
            press(2, "d", app: app)
            guard await waitUntil({ state.presented }) else { fail("Could not reopen Nova Drawer", state) }
            try? await Task.sleep(for: .milliseconds(500))
            press(53, "\u{1b}", app: app)
            guard await waitUntil({ !state.presented }) else { fail("Could not start Nova Drawer dismissal", state) }
            try? await Task.sleep(for: .milliseconds(120))
            guard state.dismissals == expectedDismissals else {
                fail("The Nova Drawer exit finished before the keyboard probe", state)
            }
            press(2, "d", app: app)
            guard !state.presented, state.dismissals == expectedDismissals else {
                fail("The background trigger received its shortcut during Nova Drawer exit", state)
            }
            var deliveries: [Int] = []
            let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                if points.contains(event.locationInWindow) { deliveries.append(state.dismissals) }
                return event
            }
            click(points, window: window, app: app)
            let receivedClicks = await waitUntil({ deliveries.count == points.count })
            if let monitor { NSEvent.removeMonitor(monitor) }
            guard receivedClicks, deliveries.allSatisfy({ $0 == 2 }) else {
                fail("AppKit did not deliver both clicks before Nova Drawer dismissal completed", state)
            }
            print("Nova Drawer delivered both pointer probes before its exit callback")
            expectedDismissals += 1
            guard await waitUntil({ state.dismissals == expectedDismissals && state.triggerFocused }),
                  state.backgroundActivations == 0, state.siblingActivations == 0 else {
                fail("A pointer probe reached the background during Nova Drawer exit", state)
            }
        }
        click(points, window: window, app: app)
        guard await waitUntil({ state.backgroundActivations == 1 && state.siblingActivations == 1 }),
              state.dismissals == expectedDismissals else { fail("Nova Drawer did not restore background hit testing", state) }
        if !state.reduceMotion {
            state.presented = true
            try? await Task.sleep(for: .milliseconds(500))
            let started = ProcessInfo.processInfo.systemUptime
            state.presented = false
            try? await Task.sleep(for: .milliseconds(90))
            guard ProcessInfo.processInfo.systemUptime - started < 0.3, state.dismissals == expectedDismissals else {
                fail("Could not reverse the Drawer before its ordinary dismissal completed", state)
            }
            state.presented = true
            try? await Task.sleep(for: .milliseconds(500))
            guard state.presented, state.dismissals == expectedDismissals else {
                fail("Reopening Nova Drawer must cancel the pending dismissal callback", state)
            }
            state.presented = false
            guard await waitUntil({ state.dismissals == expectedDismissals + 1 && state.triggerFocused }) else {
                fail("The final Drawer closing must restore focus and report one dismissal", state)
            }
            print("Nova Drawer reverses before removal and reports only its final dismissal")
            expectedDismissals += 1
        }
        guard let backgroundIdentity = state.backgroundIdentity, state.backgroundPreset == .nova else {
            fail("Could not observe the Nova background's local state", state)
        }
        for preset in [StylePreset.rhea, .nova] {
            state.drawerPresetOverride = preset
            guard await waitUntil({ state.backgroundPreset == preset }),
                  !state.presented, state.backgroundIdentity == backgroundIdentity else {
                fail("Changing the closed Drawer preset replaced caller-owned background state", state)
            }
        }
        state.presented = true
        try? await Task.sleep(for: .milliseconds(500))
        for preset in [StylePreset.rhea, .nova, .rhea] {
            state.drawerPresetOverride = preset
            try? await Task.sleep(for: .milliseconds(250))
            guard await waitUntil({ state.backgroundPreset == preset }),
                  state.presented, state.backgroundIdentity == backgroundIdentity,
                  state.dismissals == expectedDismissals else {
                fail("Changing the open Drawer preset must keep the caller state and one presentation", state)
            }
        }
        state.presented = false
        expectedDismissals += 1
        guard await waitUntil({ state.dismissals == expectedDismissals }) else {
            fail("The Drawer must dismiss once after changing presets", state)
        }
        state.drawerPresetOverride = .nova
        try? await Task.sleep(for: .milliseconds(150))
        guard await waitUntil({ state.backgroundPreset == .nova }),
              state.backgroundIdentity == backgroundIdentity else {
            fail("Returning to the Nova preset replaced caller-owned background state", state)
        }
        click(points, window: window, app: app)
        guard await waitUntil({ state.backgroundActivations == 2 && state.siblingActivations == 2 }),
              state.dismissals == expectedDismissals else {
            fail("Returning to the closed Nova preset must leave background hit testing enabled", state)
        }
        print("Nova Drawer preserves background state across closed and open preset changes and restores input")
        print("PASS: drawer-nova restores background hit testing \(state.reduceMotion ? "with Reduce Motion" : "after blocking both exit clicks")")
    }

    @MainActor
    private static func click(_ points: [NSPoint], window: NSWindow, app: NSApplication) {
        for point in points {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                ) else { continue }
                app.postEvent(event, atStart: false)
            }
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
