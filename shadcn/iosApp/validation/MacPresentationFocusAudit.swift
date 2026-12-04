import AppKit
import SwiftUI

@MainActor
private final class PresentationResult: ObservableObject {
    @Published var presented = false
    @Published var name = "Ada"
    var triggerFocused = false
    var dismissals = 0
    var backgroundActivations = 0
    var rejectsDialogClose = true
    var dialogCloseRequests = 0
    var dialogShortcutReopens = 0
    weak var dialogTriggerView: NSView?
    weak var dialogDoneView: NSView?
    weak var dialogFieldView: NSView?
}

private enum PresentationKind: String {
    case drawer, dialog, sheet
    case centeredDialog = "dialog-centered"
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
        case .dialog:
            trigger.modifier(Dialog(isPresented: $state.presented, title: "Audit dialog", onDismiss: dismissed) {
                content
            })
        case .centeredDialog:
            centeredDialog
        case .sheet:
            trigger.modifier(Sheet(isPresented: $state.presented, title: "Audit sheet", onDismiss: dismissed) {
                content
            })
        }
    }

    private var centeredDialog: some View {
        let presented = Binding(get: { state.presented }, set: { value in
            if !value {
                state.dialogCloseRequests += 1
                guard !state.rejectsDialogClose else { return }
            }
            state.presented = value
        })
        return VStack {
            DialogTrigger("Open dialog", isPresented: presented)
                .focusable(interactions: [.edit, .activate])
                .focused($focused)
                .onChange(of: focused) { _, value in state.triggerFocused = value }
                .onKeyPress(keys: ["d"], phases: .down) { _ in
                    state.dialogShortcutReopens += 1
                    presented.wrappedValue = true
                    return .handled
                }
                .background(DialogControlWitness { state.dialogTriggerView = $0 })
            Spacer()
        }
        .frame(width: 420, height: 330)
        .modifier(Dialog(isPresented: presented, title: "Edit profile", presentation: .centered,
                         onDismiss: dismissed) {
            DialogClose("Done")
                .background(DialogControlWitness { state.dialogDoneView = $0 })
        } content: {
            TextField("Name", text: $state.name)
                .textFieldStyle(.plain)
                .frame(height: 44)
                .background(DialogControlWitness { state.dialogFieldView = $0 })
        }.showCloseButton(false))
        .shadcnTheme(Theme(preset: .nova))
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

private struct DialogControlWitness: NSViewRepresentable {
    let observe: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = UnobtrusiveDialogWitness()
        observe(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { observe(view) }
}

private final class UnobtrusiveDialogWitness: NSView {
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
        window.contentView = NSHostingView(rootView: PresentationProbe(state: state, kind: kind).transaction {
            if disablesAnimations { $0.disablesAnimations = true }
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

            if kind == .centeredDialog {
                await verifyDialogSlots(state, window: window, app: app)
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
        guard await waitUntil({ !state.presented && state.dismissals == 1 }),
              state.dialogCloseRequests == 3, window.isKeyWindow else {
            fail("Custom Done did not close once", state)
        }
        clickControl(state.dialogTriggerView)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }) else {
            fail("The Dialog did not reopen using the caller-restored trigger", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 2 }),
              state.dialogCloseRequests == 4, window.isKeyWindow else {
            fail("Escape did not close the reopened Dialog exactly once", state)
        }
        print("PASS: Dialog slots honor the controlled veto, custom Done, and Escape")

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

        press(2, "d", app: app)
        guard await waitUntil({ state.presented && state.dialogDoneView?.window === window }),
              state.dialogShortcutReopens == 1, state.dialogCloseRequests == 6, state.dismissals == 3 else {
            fail("The trigger restored by the accepted backdrop did not reopen with the focused D key", state)
        }
        try? await Task.sleep(for: .milliseconds(200))
        press(53, "\u{1b}", app: app)
        guard await waitUntil({ !state.presented && state.dismissals == 4 && state.triggerFocused }),
              state.dialogCloseRequests == 7, state.dialogShortcutReopens == 1 else {
            fail("Escape did not close the keyboard-reopened Dialog and restore the same trigger", state)
        }
        print("PASS: Focused D reopens the backdrop-dismissed Dialog and Escape closes it once")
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
