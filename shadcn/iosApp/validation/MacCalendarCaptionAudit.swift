import AppKit
import SwiftUI

@MainActor
private final class CaptionProbe: NSObject {
    private var expectedChoices: [String] = []
    private var target: String?
    private var absent: String?
    private weak var menu: NSMenu?
    private var driver: Timer?
    private var deadline: TimeInterval = 0
    private var sentKey = false
    private var sentTerminalKey = false
    private var lastHighlight: String?
    private var armed = false
    private(set) var finished = false
    var windowNumber = 0

    func arm(choices: [String], target: String?, absent: String?) {
        expectedChoices = choices
        self.target = target
        self.absent = absent
        sentKey = false
        sentTerminalKey = false
        lastHighlight = nil
        finished = false
        armed = true
    }

    @objc func began(_ notification: Notification) {
        guard armed, menu == nil, let menu = notification.object as? NSMenu else { return }
        self.menu = menu
        deadline = ProcessInfo.processInfo.systemUptime + 4
        let timer = Timer(timeInterval: 0.02, target: self, selector: #selector(advance(_:)),
                          userInfo: nil, repeats: true)
        driver = timer
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    @objc func ended(_ notification: Notification) {
        guard let endedMenu = notification.object as? NSMenu, endedMenu === menu else { return }
        driver?.invalidate()
        driver = nil
        menu = nil
        armed = false
        demand(sentTerminalKey, "Native caption menu closed before its requested keyboard action")
        finished = true
    }

    @objc private func advance(_ timer: Timer) {
        guard let menu else { timer.invalidate(); return }
        let items = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }
        let enabled = items.filter(\.isEnabled)
        let choices = enabled.map(\.title)
        demand(ProcessInfo.processInfo.systemUptime < deadline,
               "Native caption menu timed out; expected \(expectedChoices), observed \(items.map { "\($0.title)(enabled=\($0.isEnabled))" }), highlight \(menu.highlightedItem?.title ?? "none")")
        guard !sentTerminalKey, !items.isEmpty else { return }
        if !sentKey {
            print("TRACE: native caption choices \(choices), visible rows \(items.map(\.title))")
            demand(choices == expectedChoices, "Unexpected enabled native caption choices; expected \(expectedChoices), observed \(choices)")
            if let absent {
                demand(!items.contains { $0.title == absent }, "Impossible caption choice remained visible: \(absent)")
            }
        }
        let highlightedItem = menu.highlightedItem
        let highlighted = highlightedItem?.title
        guard !sentKey || highlighted != lastHighlight else { return }
        sentKey = true
        lastHighlight = highlighted
        guard let target else {
            sentTerminalKey = true
            post(53, "\u{1b}")
            return
        }
        guard let targetIndex = choices.firstIndex(of: target) else { fail("No enabled row named \(target)") }
        if highlighted == target {
            print("TRACE: Return on native highlight \(target)")
            sentTerminalKey = true
            post(36, "\r")
        } else if let highlightedItem, let index = enabled.firstIndex(where: { $0 === highlightedItem }), index > targetIndex {
            post(126, "\u{F700}")
        } else {
            post(125, "\u{F701}")
        }
    }

    private func post(_ code: UInt16, _ key: String) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
            ) else { fail("Could not make native keyboard event \(code)") }
            NSApp.postEvent(event, atStart: false)
        }
    }
}

@MainActor
private final class CaptionSelection {
    static let locale = Locale(identifier: "en_US")
    static let calendar: Foundation.Calendar = {
        var calendar = Foundation.Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = locale
        calendar.firstWeekday = 1
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    let initial = date(2025, 11, 21)
    private(set) var writes: [Date?] = []

    var binding: Binding<Date?> {
        Binding(get: { self.initial }, set: { self.writes.append($0) })
    }
}

@main @MainActor
private enum MacCalendarCaptionAudit {
    static func main() {
        let unfiltered = CommandLine.arguments.contains("--expect-unfiltered")
        let app = NSApplication.shared
        let selection = CaptionSelection()
        let probe = CaptionProbe()
        let host = NSHostingView(rootView: Shadcn.Calendar(
            selection: selection.binding,
            in: CaptionSelection.date(2025, 11, 19)...CaptionSelection.date(2026, 1, 14),
            numberOfMonths: 2, captionLayout: .dropdown
        )
        .frame(width: 672)
        .frame(width: 708, height: 390)
        .environment(\.calendar, CaptionSelection.calendar)
        .environment(\.locale, CaptionSelection.locale)
        .environment(\.layoutDirection, .leftToRight)
        .shadcnTheme(Theme(preset: .nova)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 708, height: 390),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
        probe.windowNumber = window.windowNumber
        NotificationCenter.default.addObserver(probe, selector: #selector(CaptionProbe.began(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(probe, selector: #selector(CaptionProbe.ended(_:)),
                                               name: NSMenu.didEndTrackingNotification, object: nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            await wait("Audit window did not become active") { app.isActive && window.isKeyWindow }

            @MainActor func expect(_ first: String, _ second: String) async {
                let labels = [first, second].flatMap { ["Month for \($0)", "Year for \($0)"] }
                await wait("Missing active caption pair \(first) + \(second)") {
                    labels.allSatisfy { matchingFrames(label: $0, root: host).count == 1 }
                }
                demand(selection.writes.isEmpty, "Caption navigation wrote the day selection \(selection.writes)")
                print("TRACE: visible caption pair \(first) + \(second), day selection unchanged")
            }

            @MainActor func drive(_ label: String, choices: [String], target: String?, absent: String? = nil) async {
                let frames = matchingFrames(label: label, root: host)
                guard frames.count == 1, let frame = frames.first else {
                    fail("Expected exactly one accessibility frame for \(label), got \(frames)")
                }
                let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
                demand(host.frame.contains(point), "Caption \(label) fell outside the window at \(point)")
                print("TRACE: clicking caption \(label) at \(point)")
                probe.arm(choices: choices, target: target, absent: absent)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ) else { fail("Could not make native mouse event for \(label)") }
                    app.postEvent(event, atStart: false)
                }
                await wait("Native menu did not finish after clicking \(label)") { probe.finished }
                // Allow the run loop to apply a Picker write before asserting either movement or a no-op.
                try? await Task.sleep(for: .milliseconds(200))
            }

            await expect("November 2025", "December 2025")
            await drive("Month for December 2025", choices: unfiltered ? ["Nov", "Dec"] : ["Dec"],
                        target: unfiltered ? "Nov" : nil, absent: unfiltered ? nil : "Nov")
            await expect("November 2025", "December 2025")
            await drive("Month for November 2025", choices: ["Nov", "Dec"], target: "Dec")
            await expect("December 2025", "January 2026")
            await drive("Year for December 2025", choices: unfiltered ? ["2025", "2026"] : ["2025"],
                        target: unfiltered ? "2026" : nil, absent: unfiltered ? nil : "2026")
            await expect("December 2025", "January 2026")
            await drive("Year for January 2026", choices: ["2025", "2026"], target: "2025")
            await expect("November 2025", "December 2025")
            print(unfiltered ? "PASS: before exposes two selectable caption no-ops" :
                                "PASS: after filters both impossible choices and preserves valid caption navigation")
            exit(0)
        }
        app.run()
    }

    private static func matchingFrames(label: String, root: Any) -> [NSRect] {
        var pending: [Any] = [root]
        var visited = Set<ObjectIdentifier>()
        var frames: [NSRect] = []
        while let value = pending.popLast() {
            guard let node = value as? NSAccessibilityProtocol,
                  visited.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityLabel() == label {
                let frame = node.accessibilityFrame()
                if !frame.isEmpty, !frames.contains(frame) { frames.append(frame) }
            }
            pending.append(contentsOf: node.accessibilityChildren() ?? [])
        }
        return frames
    }

    private static func wait(_ message: String, until condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            demand(ContinuousClock.now < deadline, message)
            try? await Task.sleep(for: .milliseconds(25))
        }
    }
}

@MainActor private func demand(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
}

@MainActor private func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    exit(1)
}
