import AppKit
import SwiftUI

@MainActor
private final class HoverCardResult: ObservableObject {
    @Published var presented = false
    var triggerClicks = 0
    let interaction = FoundationHoverCardInteraction()

    var presentation: Binding<Bool> { Binding(get: { self.presented }, set: { self.presented = $0 }) }

    func hover(_ inside: Bool, trigger: Bool) {
        interaction.pointerChanged(inside, isTrigger: trigger, presented: presentation, closeDelay: 100_000_000)
    }
}

private struct HoverCardProbe: View {
    @ObservedObject var state: HoverCardResult

    var body: some View {
        Button {
            state.triggerClicks += 1
        } label: {
            Text("Hover Here")
                .frame(width: 100, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(FoundationHoverCard(presentation: state.presentation, interaction: state.interaction) {
            Text("Profile card").frame(height: 60)
        })
        .foundationTheme(FoundationTheme(preset: .nova))
        .frame(width: 420, height: 330)
    }
}

@main @MainActor
enum MacHoverCardAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = HoverCardResult()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 330),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: HoverCardProbe(state: state))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(380))
            require(window.isKeyWindow && !state.presented, "The parent starts key with no card")

            state.hover(true, trigger: true)
            state.hover(false, trigger: true)
            try? await Task.sleep(for: .milliseconds(300))
            require(!state.presented, "Leaving early cancels delayed open")

            state.hover(true, trigger: true)
            guard await waitUntil({ state.presented && window.childWindows?.first != nil }),
                  let card = window.childWindows?.first else { fail("The trigger hover handler did not open a card") }
            require(window.isKeyWindow && !card.isKeyWindow, "Pointer hover must keep the parent key")

            click(NSPoint(x: 210, y: 165), in: window)
            require(await waitUntil({ state.triggerClicks == 1 }), "Clicking the trigger still runs its action")
            try? await Task.sleep(for: .milliseconds(180))
            require(state.presented && card.isVisible && window.isKeyWindow,
                    "Clicking the hovered trigger must keep its card open")

            state.hover(false, trigger: true)
            try? await Task.sleep(for: .milliseconds(20))
            state.hover(true, trigger: false)
            try? await Task.sleep(for: .milliseconds(200))
            require(state.presented && card.isVisible && window.isKeyWindow, "Entering the card cancels delayed close")

            state.presented = false
            state.hover(true, trigger: true)
            state.hover(false, trigger: false)
            require(await waitUntil({
                guard let reopened = window.childWindows?.first else { return false }
                return state.presented && reopened !== card
            }), "Outgoing panel events must not cancel a new trigger hover")
            require(window.isKeyWindow, "Hover re-entry keeps the parent key")

            state.hover(false, trigger: false)
            require(await waitUntil({ !state.presented && window.childWindows?.isEmpty != false }),
                    "Leaving the card dismisses it")
            state.hover(true, trigger: true)
            require(await waitUntil({ state.presented && window.childWindows?.first != nil }),
                    "The card is available for outside-click verification")
            click(NSPoint(x: 20, y: 20), in: window)
            require(await waitUntil({ !state.presented && window.childWindows?.isEmpty != false }),
                    "Clicking outside the card and trigger still dismisses it")
            state.hover(true, trigger: true)
            require(await waitUntil({ state.presented && window.childWindows?.first != nil }),
                    "The card is available for Escape verification")
            pressEscape(in: window, modifiers: .shift)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.presented, "Modified Escape must leave the card open")

            let other = NSWindow(contentRect: NSRect(x: window.frame.minX, y: window.frame.maxY + 10, width: 120, height: 60),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            other.isReleasedWhenClosed = false
            other.makeKeyAndOrderFront(nil)
            require(await waitUntil({ other.isKeyWindow && state.presented }), "The unrelated window must be key")
            pressEscape(in: other)
            try? await Task.sleep(for: .milliseconds(100))
            require(state.presented, "Escape in an unrelated window must leave the card open")
            other.close()
            window.makeKeyAndOrderFront(nil)
            require(await waitUntil({ window.isKeyWindow }), "The original window must recover focus")
            pressEscape(in: window)
            require(await waitUntil({ !state.presented && window.childWindows?.isEmpty != false }),
                    "Unmodified Escape in the parent window dismisses the passive card")
            print("PASS: Hover Card preserves trigger clicks and re-entry, closes on exit, and scopes Escape")
            exit(0)
        }
        app.run()
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
    }

    private static func pressEscape(in window: NSWindow, modifiers: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
    }

    private static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<30 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return condition()
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
