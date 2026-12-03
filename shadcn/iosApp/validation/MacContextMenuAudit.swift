import AppKit
import SwiftUI

@MainActor
private final class ContextMenuProbe: NSObject {
    private enum Phase: String {
        case begin, back, reload, close
    }

    var wentBack = 0
    var wentForward = 0
    var reloaded = 0
    private(set) var opened = false
    private(set) var closed = false
    private(set) var disabledForward = false
    private(set) var failure: String?
    var windowNumber = 0
    private weak var trackedMenu: NSMenu?
    private var driver: Timer?
    private var deadline: TimeInterval = 0
    private var phase: Phase = .begin
    private var lastHighlight: String?

    var sentReturn: Bool { phase == .close }

    @objc func beginTracking(_ notification: Notification) {
        guard !opened, let menu = notification.object as? NSMenu,
              menu.items.contains(where: { $0.title == "Reload" }) else { return }
        trackedMenu = menu
        opened = true
        disabledForward = menu.items.contains { $0.title == "Forward" && !$0.isEnabled }
        deadline = ProcessInfo.processInfo.systemUptime + 3
        let timer = Timer(timeInterval: 0.02, target: self, selector: #selector(advance(_:)),
                          userInfo: nil, repeats: true)
        driver = timer
        print("TRACE: Context Menu began tracking, Forward disabled: \(disabledForward)")
        // Let AppKit enter its tracking loop before driving the first key.
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    @objc func endTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, menu === trackedMenu else { return }
        driver?.invalidate()
        driver = nil
        closed = true
        print("TRACE: Context Menu ended tracking in phase \(phase.rawValue)")
    }

    @objc private func advance(_ timer: Timer) {
        guard let menu = trackedMenu, !closed else {
            timer.invalidate()
            return
        }
        let title = menu.highlightedItem?.title
        let highlighted = title ?? "<none>"
        if highlighted != lastHighlight {
            print("TRACE: Context Menu highlight \(highlighted) in phase \(phase.rawValue)")
            lastHighlight = highlighted
        }
        if highlighted == "Forward" {
            stop(menu, because: "AppKit highlighted disabled Forward")
            return
        }
        if ProcessInfo.processInfo.systemUptime >= deadline {
            stop(menu, because: "Context Menu timed out in phase \(phase.rawValue), highlight \(highlighted)")
            return
        }
        switch (phase, title) {
        case (.begin, nil):
            phase = .back
            postKey(125, "\u{F701}", menu: menu)
        case (.begin, "Back"), (.back, "Back"):
            phase = .reload
            postKey(125, "\u{F701}", menu: menu)
        case (.reload, "Reload"):
            phase = .close
            postKey(36, "\r", menu: menu)
        default:
            break
        }
    }

    private func postKey(_ code: UInt16, _ key: String, menu: NSMenu) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
            ) else {
                stop(menu, because: "Could not create an AppKit keyboard event for key code \(code)")
                return
            }
            // Preserve the order of the queued mouse-up and each preceding key-up.
            NSApp.postEvent(event, atStart: false)
        }
    }

    private func stop(_ menu: NSMenu, because message: String) {
        failure = message
        driver?.invalidate()
        menu.cancelTracking()
    }
}

@main @MainActor
enum MacContextMenuAudit {
    static func main() {
        let app = NSApplication.shared
        let probe = ContextMenuProbe()
        let host = NSHostingView(rootView: Text("Right click here")
            .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                Button("Back") { probe.wentBack += 1 }
                Button("Forward") { probe.wentForward += 1 }.disabled(true)
                Button("Reload") { probe.reloaded += 1 }
            })
            .frame(width: 440, height: 300)
            .shadcnTheme(Theme(preset: .nova)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
        probe.windowNumber = window.windowNumber
        NotificationCenter.default.addObserver(probe, selector: #selector(ContextMenuProbe.beginTracking(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(probe, selector: #selector(ContextMenuProbe.endTracking(_:)),
                                               name: NSMenu.didEndTrackingNotification, object: nil)

        Task { @MainActor in
            app.activate()
            window.makeKeyAndOrderFront(nil)
            await wait("The audit window needs focus") { app.isActive && window.isKeyWindow }
            let point = NSPoint(x: 104, y: 118)
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: type == .rightMouseDown ? 1 : 0
                ) else { fail("Could not create the AppKit right-click event") }
                app.postEvent(event, atStart: false)
            }
            await wait("The outline did not open a native menu after right-click") { probe.opened }
            guard probe.disabledForward else { fail("Forward was not marked disabled in the native menu") }
            await wait("The Context Menu did not stop tracking") { probe.closed }
            if let failure = probe.failure { fail(failure) }
            guard probe.sentReturn else { fail("The Context Menu closed before Return on Reload") }
            await wait("The Reload menu action did not execute") {
                probe.reloaded > 0 || probe.wentBack > 0 || probe.wentForward > 0
            }
            print("TRACE: Context Menu actions Back=\(probe.wentBack), Forward=\(probe.wentForward), Reload=\(probe.reloaded)")
            guard probe.wentBack == 0, probe.wentForward == 0 else { fail("Back or Forward unexpectedly executed") }
            guard probe.reloaded == 1 else { fail("The Reload menu action did not execute exactly once") }
            print("PASS: Context Menu opens from blank outline space and skips a disabled item with Down and Return")
            exit(0)
        }
        app.run()
    }

    private static func wait(_ message: String, until condition: () -> Bool) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else { fail(message) }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
