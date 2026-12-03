import AppKit
import SwiftUI

@MainActor
private final class OverflowState: ObservableObject {
    @Published var presented = false
    var cancelled = 0
    var confirmed = 0
}

private struct OverflowProbe: View {
    @ObservedObject var state: OverflowState
    let preset: StylePreset

    var body: some View {
        let message = (1...24).map { "Line \($0) must remain readable before continuing." }.joined(separator: "\n")
        Color.white
            .frame(width: 360, height: 210)
            .modifier(AlertDialog(
                isPresented: $state.presented, title: "Alert Dialog overflow", message: message,
                size: .regular, onCancel: { state.cancelled += 1 }, onConfirm: { state.confirmed += 1 }
            ))
            .shadcnTheme(Theme(preset: preset))
    }
}

@main @MainActor
struct MacAlertDialogLegacyOverflowAudit {
    static func main() {
        if #available(macOS 13, *), !CommandLine.arguments.contains("--forced-legacy-layout") {
            fail("Use macOS 11–12, or build the diagnostic copy with the legacy layout selected")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = OverflowState()
        let preset: StylePreset = CommandLine.arguments.contains("--rhea") ? .rhea : .nova
        let host = NSHostingView(rootView: OverflowProbe(state: state, preset: preset))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 210),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            if #available(macOS 14, *) {
                app.activate()
            } else {
                app.activate(ignoringOtherApps: true)
            }
            guard await waitUntil({ window.isKeyWindow }) else { fail("The compact audit window did not become key") }

            for label in ["Cancel", "Continue"] {
                state.presented = true
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let scroll = scrollView(in: host), let document = scroll.documentView else {
                    fail("Long styled content has no native scrolling viewport")
                }
                let before = scroll.documentVisibleRect
                guard document.bounds.height - before.height > 100 else {
                    fail("The long message must exceed the available window height")
                }
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: -900, wheel2: 0, wheel3: 0),
                      let event = NSEvent(cgEvent: wheel) else {
                    fail("Could not construct the AppKit scroll wheel event")
                }
                scroll.scrollWheel(with: event)
                guard await waitUntil({ abs(scroll.documentVisibleRect.minY - before.minY) > 100 }) else {
                    fail("The native scroll event did not reveal more of the dialog")
                }
                guard await waitUntil({ visibleAction(label, in: window) != nil }),
                      let point = visibleAction(label, in: window) else {
                    fail("\(label) was not visible in the compact window after scrolling")
                }
                click(point, window: window)
                let expectedConfirmations = label == "Continue" ? 1 : 0
                guard await waitUntil({
                    !state.presented && state.cancelled == 1 && state.confirmed == expectedConfirmations
                }) else {
                    fail("The scrolled \(label) button did not activate exactly once")
                }
                guard await waitUntil({ scrollView(in: host) == nil }) else {
                    fail("The previous dialog remained mounted after dismissal")
                }
            }
            print("PASS: \(preset.rawValue) legacy Alert Dialog scrolls long content to both operable actions")
            exit(0)
        }
        app.run()
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func visibleAction(_ label: String, in window: NSWindow) -> NSPoint? {
        guard let host = window.contentView, let button = button(label, in: window),
              !button.accessibilityFrame().isEmpty else { return nil }
        let frame = button.accessibilityFrame()
        let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
        return host.bounds.contains(host.convert(point, from: nil)) ? point : nil
    }

    private static func button(_ label: String, in node: Any) -> (any NSAccessibilityProtocol)? {
        guard let element = node as? any NSAccessibilityProtocol else { return nil }
        if element.accessibilityRole() == .button && element.accessibilityLabel() == label { return element }
        return (element.accessibilityChildren() ?? []).lazy.compactMap { button(label, in: $0) }.first
    }

    private static func click(_ point: NSPoint, window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ) else { fail("Could not create pointer input") }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        return condition()
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
