import AppKit
import SwiftUI

@main @MainActor
private enum CalendarCaptionTestApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = CalendarCaptionTestDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class CalendarCaptionTestDelegate: NSObject, NSApplicationDelegate {
    private static let calendar: Foundation.Calendar = {
        var calendar = Foundation.Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private var window: NSWindow?
    private let stock = NSPopUpButton(frame: NSRect(x: 242, y: 420, width: 160, height: 28), pullsDown: false)
    private var selection = CalendarCaptionTestDelegate.date(2025, 11, 22)
    private var transcript: [String] = []
    private let log = ProcessInfo.processInfo.environment["CALENDAR_XCUITEST_LOG"].map { URL(fileURLWithPath: $0) }
    private var recognizedMenus: [ObjectIdentifier: String] = [:]
    private weak var trackingMenu: NSMenu?
    private var lastHighlight: String?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 464),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        self.window = window
        let body = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: 464))
        let input = NSTextField(frame: NSRect(x: 18, y: 420, width: 196, height: 26))
        input.setAccessibilityIdentifier("calendar-stock-text")
        input.setAccessibilityLabel("Stock text field")
        body.addSubview(input)

        stock.addItems(withTitles: ["Stock A", "Stock B", "Stock C"])
        stock.selectItem(at: 0)
        stock.setAccessibilityIdentifier("calendar-stock-popup")
        stock.setAccessibilityLabel("Stock popup")
        stock.target = self
        stock.action = #selector(stockActivated)
        body.addSubview(stock)

        let calendar = NSHostingView(rootView: Shadcn.Calendar(selection: Binding<Date?>(
            get: { self.selection }, set: { value in
                if let value { self.selection = value }
                self.record("day-selection", "-", "Calendar", String(describing: value))
            }
        ), in: Self.date(2025, 11, 19)...Self.date(2026, 1, 14), numberOfMonths: 2, captionLayout: .dropdown)
            .frame(width: 672)
            .frame(width: 708, height: 386)
            .environment(\.calendar, Self.calendar)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.layoutDirection, .leftToRight)
            .shadcnTheme(Theme(preset: .nova)))
        calendar.frame = NSRect(x: 16, y: 10, width: 708, height: 386)
        body.addSubview(calendar)
        window.contentView = body
        window.title = "Calendar Caption Keyboard Audit"
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(began(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(ended(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(acted(_:)), name: NSMenu.didSendActionNotification, object: nil)
        record("ready", "-", "app", String(ProcessInfo.processInfo.processIdentifier))
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            self?.recordAccessibilityTree()
        }
    }

    @objc private func began(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        let items = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem && $0.isEnabled }
        let identity = ObjectIdentifier(menu)
        let label = menu === stock.menu ? "stock" : items.map(\.title).first {
            $0.hasPrefix("Month for ") || $0.hasPrefix("Year for ")
        }
        guard let label else { return }
        recognizedMenus[identity] = label
        trackingMenu = menu
        lastHighlight = nil
        record("begin", String(describing: identity), label,
               items.map(\.title).filter { $0 != label }.joined(separator: "|"))

        timer?.invalidate()
        let timer = Timer(timeInterval: 0.02, target: self, selector: #selector(sampleHighlight), userInfo: nil, repeats: true)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    @objc private func sampleHighlight() {
        guard let menu = trackingMenu, let item = menu.highlightedItem, lastHighlight != item.title,
              let label = recognizedMenus[ObjectIdentifier(menu)] else { return }
        lastHighlight = item.title
        record("highlight", String(describing: ObjectIdentifier(menu)), label, item.title)
    }

    @objc private func ended(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, let label = recognizedMenus[ObjectIdentifier(menu)] else { return }
        if menu === trackingMenu {
            sampleHighlight()
            timer?.invalidate()
            timer = nil
            trackingMenu = nil
        }
        record("end", String(describing: ObjectIdentifier(menu)), label, "")
    }

    @objc private func acted(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu, let label = recognizedMenus[ObjectIdentifier(menu)],
              let item = notification.userInfo?["MenuItem"] as? NSMenuItem else { return }
        record("action", String(describing: ObjectIdentifier(menu)), label, item.title)
    }

    @objc private func stockActivated() {
        record("stock-selection", "-", "stock", stock.titleOfSelectedItem ?? "")
    }

    private func recordAccessibilityTree() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        var pending: [(NSObject, Int)] = [(window, 0), (content, 0)]
        var seen: [ObjectIdentifier: NSObject] = [:]
        record("startup", "-", "window", "frame=\(window.frame) key=\(window.isKeyWindow) active=\(NSApp.isActive)")
        while let (object, depth) = pending.popLast(), seen.count < 180 {
            let identity = ObjectIdentifier(object)
            guard seen[identity] == nil else { continue }
            seen[identity] = object
            let element = object as? NSAccessibilityProtocol
            let role = element?.accessibilityRole()?.rawValue ?? accessibilityValue("AXRole", of: object) as? String ?? ""
            let label = element?.accessibilityLabel() ?? accessibilityValue("AXLabel", of: object) as? String ?? ""
            let title = element?.accessibilityTitle() ?? accessibilityValue("AXTitle", of: object) as? String ?? ""
            let rawValue = element?.accessibilityValue() ?? accessibilityValue("AXValue", of: object)
            let value = rawValue.map { String(describing: $0) } ?? ""
            let placement = element?.accessibilityFrame() ?? .zero
            transcript.append("startup-ax\t-\t\(depth) \(type(of: object))\trole=\(role) label=\(label) title=\(title) value=\(value) frame=\(placement)")
            let selector = NSSelectorFromString("accessibilityChildren")
            let children = object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() as? [NSObject] : nil
            let entries = children ?? accessibilityValue("AXChildren", of: object) as? [NSObject] ?? []
            pending.append(contentsOf: entries.reversed().map { ($0, depth + 1) })
        }
        record("startup-ax-end", "-", "window", String(seen.count))
    }

    private func accessibilityValue(_ attribute: String, of object: NSObject) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: attribute)?.takeUnretainedValue()
    }

    private func record(_ event: String, _ identity: String, _ label: String, _ value: String) {
        let line = [event, identity, label, value].joined(separator: "\t")
        transcript.append(line)
        print(line)
        if let log { try? (transcript.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8) }
    }
}
