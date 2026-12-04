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
    private weak var stockInput: NSTextField?
    private let stock = NSPopUpButton(frame: NSRect(x: 242, y: 420, width: 160, height: 28), pullsDown: false)
    private var selection = CalendarCaptionTestDelegate.date(2025, 11, 22)
    private var transcript: [String] = []
    private let log = ProcessInfo.processInfo.environment["CALENDAR_XCUITEST_LOG"].map { URL(fileURLWithPath: $0) }
    private var recognizedMenus: [ObjectIdentifier: String] = [:]
    private weak var trackingMenu: NSMenu?
    private var lastHighlight: String?
    private var timer: Timer?
    private var lastFocusSample: String?
    private weak var diagnosticNextButton: NSButton?
    private var returnKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = ProcessInfo.processInfo.environment
        let resize = environment["CALENDAR_XCUITEST_RESIZE"] == "1"
        let rtl = resize && environment["CALENDAR_XCUITEST_RESIZE_RTL"] == "1"
        let calendarDisabled = environment["CALENDAR_XCUITEST_DISABLED"] == "1"
        // Keep both full month grids visible when the narrow window stacks them.
        let height: CGFloat = resize ? 940 : 464
        let calendarHeight = height - (resize ? 112 : 78)
        let styles: NSWindow.StyleMask = resize ? [.titled, .closable, .resizable] : [.titled, .closable]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: height),
                              styleMask: styles, backing: .buffered, defer: false)
        self.window = window
        let body = NSView(frame: NSRect(x: 0, y: 0, width: 740, height: height))
        let input = NSTextField(frame: NSRect(x: 18, y: height - 44, width: 196, height: 26))
        input.setAccessibilityIdentifier("calendar-stock-text")
        input.setAccessibilityLabel("Stock text field")
        stockInput = input
        body.addSubview(input)

        stock.addItems(withTitles: ["Stock A", "Stock B", "Stock C"])
        stock.selectItem(at: 0)
        stock.setAccessibilityIdentifier("calendar-stock-popup")
        stock.setAccessibilityLabel("Stock popup")
        stock.target = self
        stock.action = #selector(stockActivated)
        stock.frame.origin.y = height - 44
        body.addSubview(stock)

        if resize {
            let stockAdvance = NSButton(title: "Stock advance", target: self, action: #selector(stockAdvanceActivated))
            stockAdvance.setAccessibilityIdentifier("calendar-stock-advance")
            stockAdvance.frame = NSRect(x: 16, y: height - 76, width: 140, height: 26)
            body.addSubview(stockAdvance)
            if environment["CALENDAR_XCUITEST_RESIZE_ENTRY"] == "appkit" {
                let witness = NSButton(title: "Focus Calendar Next for audit", target: self, action: #selector(focusCalendarNextForAudit))
                witness.setAccessibilityIdentifier("calendar-focus-next-diagnostic")
                witness.frame = NSRect(x: 164, y: height - 76, width: 220, height: 26)
                body.addSubview(witness)
            }
        }

        let calendar = NSHostingView(rootView: Shadcn.Calendar(selection: Binding<Date?>(
            get: { self.selection }, set: { value in
                if let value { self.selection = value }
                self.record("day-selection", "-", "Calendar", String(describing: value))
            }
        ), in: Self.date(2025, 11, 19)...Self.date(2026, resize ? 3 : 1, 14), numberOfMonths: 2, captionLayout: .dropdown)
            .disabled(calendarDisabled)
            .frame(width: resize ? nil : 672)
            .padding(.horizontal, resize ? 18 : 0)
            .frame(width: resize ? nil : 708, height: calendarHeight)
            .environment(\.calendar, Self.calendar)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .shadcnTheme(Theme(preset: .nova))
            .overlay(alignment: .bottomLeading) {
                if resize, #available(macOS 14, *) {
                    let advance = { self.record("swiftui-stock-advance", "-", "stock", "one activation") }
                    SwiftUI.Button("SwiftUI stock advance", action: advance)
                        .buttonStyle(PlainButtonStyle())
                        .focusable(interactions: .activate)
                        .onKeyPress(keys: [.return, .space], phases: .down) { press in
                            guard press.modifiers.isEmpty else { return .ignored }
                            advance()
                            return .handled
                        }
                }
            })
        calendar.frame = NSRect(x: 16, y: 10, width: 708, height: calendarHeight)
        if resize { calendar.autoresizingMask = [.width] }
        body.addSubview(calendar)
        window.contentView = body
        if resize { window.recalculateKeyViewLoop() }
        window.title = "Calendar Caption Keyboard Audit"
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(began(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(ended(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(acted(_:)), name: NSMenu.didSendActionNotification, object: nil)
        record("ready", "-", "app", String(ProcessInfo.processInfo.processIdentifier))
        if resize {
            record("keyboard-navigation", "-", "AppKit", String(NSApp.isFullKeyboardAccessEnabled))
            let focusTimer = Timer(timeInterval: 0.05, target: self, selector: #selector(sampleFocus), userInfo: nil, repeats: true)
            RunLoop.main.add(focusTimer, forMode: .common)
        }
        if resize && environment["CALENDAR_XCUITEST_RESIZE_KEY"] == "return" {
            returnKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.charactersIgnoringModifiers == "\r" { self?.recordReturnResponder() }
                return event
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
            self?.recordAccessibilityTree()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let returnKeyMonitor { NSEvent.removeMonitor(returnKeyMonitor) }
    }

    private func recordReturnResponder() {
        guard let window, window.isKeyWindow, let responder = window.firstResponder else { return }
        let label = responder === diagnosticNextButton ? "Next month" : String(describing: type(of: responder))
        record("calendar-return-key", String(describing: ObjectIdentifier(responder)), label, String(Double(window.frame.width)))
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

    @objc private func stockAdvanceActivated() {
        record("stock-advance", "-", "stock", "one activation")
    }

    private func calendarNextButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityIdentifier() == "chevron.forward" { return button }
        for child in view.subviews {
            if let button = calendarNextButton(in: child) { return button }
        }
        return nil
    }

    @objc private func focusCalendarNextForAudit() {
        guard let window, let content = window.contentView, let button = calendarNextButton(in: content) else {
            record("calendar-next-appkit-entry", "-", "Next month", "missing")
            return
        }
        diagnosticNextButton = button
        let accepted = window.makeFirstResponder(button) && window.firstResponder === button
        record("calendar-next-appkit-entry", String(describing: ObjectIdentifier(button)), "Next month", accepted ? "focused" : "rejected")
        sampleFocus()
    }

    @objc private func sampleFocus() {
        guard let window else { return }
        if diagnosticNextButton?.window !== window, let content = window.contentView {
            diagnosticNextButton = calendarNextButton(in: content)
        }
        let selector = NSSelectorFromString("accessibilityFocusedUIElement")
        let focused: NSObject?
        if window.isKeyWindow {
            if let editor = stockInput?.currentEditor(), window.firstResponder === editor {
                focused = stockInput
            } else {
                focused = (NSApp.responds(to: selector) ? NSApp.perform(selector)?.takeUnretainedValue() as? NSObject : nil)
                    ?? accessibilityValue("AXFocusedUIElement", of: NSApp) as? NSObject
            }
        } else {
            focused = nil
        }
        let element = focused as? NSAccessibilityProtocol
        let values = [
            element?.accessibilityLabel() ?? focused.flatMap { accessibilityValue("AXLabel", of: $0) as? String },
            element?.accessibilityTitle() ?? focused.flatMap { accessibilityValue("AXTitle", of: $0) as? String },
            element?.accessibilityIdentifier() ?? focused.flatMap { accessibilityValue("AXIdentifier", of: $0) as? String },
        ]
        let control = values.compactMap { $0 }.first { !$0.isEmpty } ?? "-"
        let focusType = focused.map { String(describing: type(of: $0)) } ?? "-"
        let width = String(Double(window.frame.width))
        let nativeIdentity = diagnosticNextButton.map(ObjectIdentifier.init)
        let nativeNextFocused = diagnosticNextButton.map {
            window.isKeyWindow && $0.window === window && window.firstResponder === $0
        }
        let enabled = diagnosticNextButton?.isEnabled
        let sample = "\(control)\t\(focusType)\t\(width)\t\(String(describing: nativeIdentity))\t\(String(describing: nativeNextFocused))\t\(String(describing: enabled))"
        guard sample != lastFocusSample else { return }
        lastFocusSample = sample
        record("keyboard-focus", focusType, control, width)
        if let button = diagnosticNextButton {
            record("calendar-next-appkit-responder", String(describing: ObjectIdentifier(button)),
                   nativeNextFocused == true ? "focused" : "not focused", width)
            record("calendar-next-enabled", "-", "Next month", String(button.isEnabled))
        }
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
