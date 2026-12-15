import AppKit
import CoreGraphics
import SwiftUI

@MainActor
private final class HoverCardResult: ObservableObject {
    @Published var presented = false
    var triggerClicks = 0
    var acceptsPresentationChanges = true
    let interaction = FoundationHoverCardInteraction()

    var presentation: Binding<Bool> {
        Binding(get: { self.presented }, set: { next in
            if self.acceptsPresentationChanges { self.presented = next }
        })
    }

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
        .modifier(HoverCard(presentation: state.presentation, interaction: state.interaction) {
            Text("Profile card").frame(height: 60)
        })
        .shadcnTheme(Theme(preset: .nova))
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

            await verifyRejectedBindingChanges()

            state.hover(true, trigger: true)
            state.hover(false, trigger: true)
            try? await Task.sleep(for: .milliseconds(300))
            require(!state.presented, "Leaving early cancels delayed open")

            state.hover(true, trigger: true)
            state.presented = true
            require(await waitUntil({ window.childWindows?.first != nil }), "A controlled presentation opens the card")
            state.presented = false
            try? await Task.sleep(for: .milliseconds(320))
            require(!state.presented && window.childWindows?.isEmpty != false,
                    "A delayed hover cannot reopen a dismissed controlled card")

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

            state.hover(true, trigger: true)
            state.hover(false, trigger: false)
            try? await Task.sleep(for: .milliseconds(160))
            require(state.presented, "A late panel exit must leave the card open over the trigger")
            state.hover(true, trigger: false)
            state.hover(false, trigger: true)
            try? await Task.sleep(for: .milliseconds(160))
            require(state.presented, "A late trigger exit must leave the hovered panel open")

            state.presented = false
            state.hover(true, trigger: true)
            state.hover(false, trigger: false)
            require(await waitUntil({
                guard let reopened = window.childWindows?.first else { return false }
                return state.presented && reopened !== card
            }), "Outgoing panel events must not cancel a new trigger hover")
            require(window.isKeyWindow, "Hover re-entry keeps the parent key")

            state.hover(true, trigger: false)
            state.hover(false, trigger: true)
            state.hover(false, trigger: false)
            require(await waitUntil({ !state.presented && window.childWindows?.isEmpty != false }),
                    "Leaving both hover regions dismisses the card")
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
            await verifyNativePointerTransfer(in: window, state: state)
            print("PASS: Hover Card preserves trigger clicks and re-entry, closes on exit, and scopes Escape")
            exit(0)
        }
        app.run()
    }

    private static func verifyRejectedBindingChanges() async {
        let state = HoverCardResult()
        state.acceptsPresentationChanges = false
        state.hover(true, trigger: true)
        try? await Task.sleep(for: .milliseconds(350))
        require(!state.presented && !state.interaction.openedByHover,
                "A rejected opening must not claim hover ownership")

        state.acceptsPresentationChanges = true
        state.hover(true, trigger: true)
        require(await waitUntil({ state.presented && state.interaction.openedByHover }),
                "An accepted hover opening owns dismissal")
        state.acceptsPresentationChanges = false
        state.hover(false, trigger: true)
        try? await Task.sleep(for: .milliseconds(180))
        require(state.presented && state.interaction.openedByHover, "A rejected close must retain hover ownership")

        state.acceptsPresentationChanges = true
        state.hover(true, trigger: true)
        state.hover(false, trigger: true)
        require(await waitUntil({ !state.presented && !state.interaction.openedByHover }),
                "A later exit must retry the close")
    }

    private static func verifyNativePointerTransfer(in window: NSWindow, state: HoverCardResult) async {
        let outside = NSPoint(x: 20, y: 20)
        let trigger = NSRect(x: 160, y: 143, width: 100, height: 44)
        movePointer(to: outside, in: window)
        try? await Task.sleep(for: .milliseconds(100))
        movePointer(to: NSPoint(x: trigger.midX, y: trigger.midY), in: window)
        guard await waitUntil({ state.presented && window.childWindows?.first != nil }),
              let card = window.childWindows?.first else {
            fail("Native AppKit pointer entry did not open the Hover Card")
        }
        require(trigger.contains(window.mouseLocationOutsideOfEventStream), "The system pointer must be inside the trigger")
        guard let content = card.contentView else { fail("The passive card has no content view") }
        let point = content.convert(NSPoint(x: content.bounds.midX, y: content.bounds.midY), to: nil)
        movePointer(to: point, in: card)
        try? await Task.sleep(for: .milliseconds(240))
        require(content.bounds.contains(content.convert(card.mouseLocationOutsideOfEventStream, from: nil)),
                "The system pointer must be inside the passive card")
        require(state.presented && card.isVisible && !card.isKeyWindow && window.isKeyWindow,
                "Entering the passive window must keep the card open after the close delay")
        movePointer(to: outside, in: window)
        require(await waitUntil({ !state.presented && window.childWindows?.isEmpty != false }),
                "Moving the native pointer out of the passive card must dismiss it")
        print("PASS: Native pointer transfers into the passive Hover Card and dismisses on exit")
    }

    private static func movePointer(to location: NSPoint, in window: NSWindow) {
        let screen = window.convertPoint(toScreen: location)
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? CGDisplayBounds(CGMainDisplayID()).height
        let position = CGPoint(x: screen.x, y: primaryTop - screen.y)
        if CGPreflightPostEventAccess() {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                      mouseCursorPosition: position, mouseButton: .left) else {
                fail("Could not create a global mouse move")
            }
            event.post(tap: .cghidEventTap)
        } else {
            require(CGWarpMouseCursorPosition(position) == .success, "Could not position the system pointer")
            guard let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ) else { fail("Could not create an AppKit mouse move") }
            NSApp.postEvent(event, atStart: false)
        }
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
