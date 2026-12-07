import AppKit
import SwiftUI

@MainActor
private final class SheetAuditState: ObservableObject {
    @Published var presented = false
    var veto = true
    var openings = 0
    var closeRequests = 0
    var dismissals = 0
    var neighborActivations = 0
    var nativePresented = false
    var openerFocused = false
    weak var closeAnchor: NSView?

    var binding: Binding<Bool> {
        Binding(get: { self.presented }, set: { requested in
            if requested {
                self.openings += 1
            } else {
                self.closeRequests += 1
                if self.veto { return }
            }
            self.presented = requested
        })
    }
}

@available(macOS 14, *)
private struct SheetAuditView: View {
    @ObservedObject var state: SheetAuditState
    let stock: Bool
    @FocusState private var openerFocused: Bool

    var body: some View {
        HStack {
            SheetTrigger(isPresented: state.binding) { Text("Open sheet") }
                .focused($openerFocused)
                .onChange(of: openerFocused) { _, focused in state.openerFocused = focused }
            Button("Neighbor") { state.neighborActivations += 1 }
        }
        .frame(width: 420, height: 300)
        .modifier(Sheet(isPresented: state.binding, title: "System Sheet", onDismiss: {
            state.dismissals += 1
        }) {
            SheetAuditPanel(state: state, stock: stock)
        })
    }
}

@available(macOS 14, *)
private struct SheetAuditPanel: View {
    @Environment(\.isPresented) private var nativePresented
    let state: SheetAuditState
    let stock: Bool

    var body: some View {
        Group {
            if stock {
                Shadcn.Button(variant: .ghost, size: .iconSmall, action: { state.binding.wrappedValue = false }) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel(Text("Close from content"))
            } else {
                SheetClose(accessibilityLabel: "Close from content") { Image(systemName: "xmark") }
            }
        }
        .background(SheetCloseAnchor(state: state).allowsHitTesting(false).accessibilityHidden(true))
        .onAppear { state.nativePresented = nativePresented }
        .onChange(of: nativePresented) { _, presented in state.nativePresented = presented }
        .onDisappear { state.nativePresented = false }
    }
}

private struct SheetCloseAnchor: NSViewRepresentable {
    let state: SheetAuditState

    func makeNSView(context: Context) -> NSView {
        let anchor = NSView()
        state.closeAnchor = anchor
        return anchor
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

@available(macOS 14, *)
@main
struct MacSystemSheetCloseAudit {
    @MainActor
    static func main() {
        let stock = CommandLine.arguments.contains("--stock")
        let lane = stock ? "stock" : "slot"
        guard UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode") & 2 != 0 else {
            print("INCONCLUSIVE: macOS Keyboard navigation is disabled")
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = SheetAuditState()
        let parent = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        parent.contentView = NSHostingView(rootView: SheetAuditView(state: state, stock: stock))
        parent.center()
        parent.makeKeyAndOrderFront(nil)
        app.activate()

        Task { @MainActor in
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            parent.makeKeyAndOrderFront(nil)
            guard await waitUntil({ parent.isKeyWindow }) else { fail(lane, "parent did not become key", state) }

            for _ in 0..<5 where !state.openerFocused {
                press(48, "\t", app: app)
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard state.openerFocused else {
                print("INCONCLUSIVE: \(lane) Tab did not reach the original opener")
                exit(2)
            }
            press(49, " ", app: app)
            guard await waitUntil({ state.nativePresented && state.closeAnchor?.window?.isKeyWindow == true }),
                  state.openings == 1 else { fail(lane, "initial Space did not open the native Sheet", state) }

            guard clickClose(state, app: app), await waitUntil({ state.closeRequests == 1 }) else {
                fail(lane, "native mouse click did not reach the close button", state)
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard state.presented, state.nativePresented, state.dismissals == 0, state.closeRequests == 1 else {
                fail(lane, "vetoed button click changed presentation or fired dismissal", state)
            }

            state.veto = false
            guard clickClose(state, app: app),
                  await waitUntil({ parent.isKeyWindow && !state.nativePresented && state.dismissals == 1 }),
                  !state.presented, state.closeRequests == 2 else {
                fail(lane, "accepted button click did not close the Sheet exactly once", state)
            }
            print("PASS: \(lane) button click respects veto and closes once when accepted")

            // Space is the next input after the native sheet restores the key window.
            press(49, " ", app: app)
            guard await waitUntil({ state.nativePresented && state.closeAnchor?.window?.isKeyWindow == true }),
                  state.openings == 2, state.neighborActivations == 0 else {
                fail(lane, "first Space failed to reactivate the original opener without Tab", state)
            }
            press(53, "\u{1b}", app: app)
            guard await waitUntil({ parent.isKeyWindow && !state.nativePresented && state.dismissals == 2 }),
                  !state.presented, state.closeRequests == 3 else {
                fail(lane, "Escape did not close the reopened Sheet exactly once", state)
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard state.dismissals == 2, state.closeRequests == 3, state.neighborActivations == 0 else {
                fail(lane, "late or duplicate close effects", state)
            }
            print("PASS: \(lane) original opener accepted first Space and Escape dismissed once")
            exit(0)
        }
        app.run()
    }

    @MainActor
    private static func clickClose(_ state: SheetAuditState, app: NSApplication) -> Bool {
        guard let anchor = state.closeAnchor, let window = anchor.window, window.isKeyWindow,
              anchor.bounds.width > 0, anchor.bounds.height > 0 else { return false }
        let center = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        for (type, pressure): (NSEvent.EventType, Float) in [(.leftMouseDown, 1), (.leftMouseUp, 0)] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: pressure
            ) else { return false }
            app.postEvent(event, atStart: false)
        }
        return true
    }

    @MainActor
    private static func press(_ code: UInt16, _ characters: String, app: NSApplication) {
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            app.sendEvent(event)
        }
    }

    @MainActor
    private static func waitUntil(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<120 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }

    @MainActor
    private static func fail(_ lane: String, _ message: String, _ state: SheetAuditState) -> Never {
        print("FAIL: \(lane) \(message) presented=\(state.presented) native=\(state.nativePresented) " +
              "openings=\(state.openings) requests=\(state.closeRequests) callbacks=\(state.dismissals) " +
              "openerFocused=\(state.openerFocused) neighbor=\(state.neighborActivations)")
        exit(1)
    }
}
