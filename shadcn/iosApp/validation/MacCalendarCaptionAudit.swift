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

private struct CaptionTarget: Equatable {
    let label: String
    let value: String
}

private struct CaptionAXRow {
    let depth: Int
    let objectType: String
    let role: String
    let label: String
    let title: String
    let value: String
    let description: String
    let help: String
    let ancestorLabels: [String]
    let frame: NSRect
    let isVisibleNativeControl: Bool

    var labels: [String] { [label, title, value, description, help] }

    func matches(_ target: CaptionTarget) -> Bool {
        guard ["AXButton", "AXMenuButton", "AXPopUpButton"].contains(role), !frame.isEmpty else { return false }
        return label == target.label || ((labels + ancestorLabels).contains(target.label)
            && [title, value, label].contains(target.value))
    }

    var trace: String {
        "\(String(repeating: "  ", count: depth))\(objectType) role=\(role) label=\(label.debugDescription) title=\(title.debugDescription) value=\(value.debugDescription) description=\(description.debugDescription) help=\(help.debugDescription) frame=\(NSStringFromRect(frame)) visibleNative=\(isVisibleNativeControl)"
    }
}

private struct CaptionFrames {
    enum Resolver: String {
        case fullLabels = "full labels"
        case nativeTitles = "native short titles"
    }

    let resolver: Resolver
    let frames: [NSRect]

    static func resolve(_ captions: [CaptionTarget], rows: [CaptionAXRow], contentFrame: NSRect) -> Self? {
        guard captions.count == 4 else { return nil }
        let labeled = captions.map { caption in
            rows.filter { $0.matches(caption) }.map(\.frame).reduce(into: [NSRect]()) { frames, frame in
                if !frames.contains(frame) { frames.append(frame) }
            }
        }
        if labeled.allSatisfy({ $0.count == 1 }) {
            let frames = labeled.compactMap(\.first)
            if valid(frames, in: contentFrame) { return Self(resolver: .fullLabels, frames: frames) }
        }

        // AppKit native popup cells may expose only their displayed titles to the in-process tree.
        let buttons = rows.filter { $0.role == "AXMenuButton" && $0.isVisibleNativeControl }
            .sorted { $0.frame.midX < $1.frame.midX }
        let frames = buttons.map(\.frame)
        guard buttons.map(\.title) == captions.map(\.value), valid(frames, in: contentFrame),
              zip(frames, frames.dropFirst()).allSatisfy({ $0.midX < $1.midX }) else { return nil }
        return Self(resolver: .nativeTitles, frames: frames)
    }

    private static func valid(_ frames: [NSRect], in contentFrame: NSRect) -> Bool {
        frames.count == 4 && frames.enumerated().allSatisfy { index, frame in
            !frame.isEmpty && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
                && contentFrame.contains(frame)
                && frames.prefix(index).allSatisfy { $0.intersection(frame).isEmpty }
        }
    }
}

@main @MainActor
private enum MacCalendarCaptionAudit {
    static func main() {
        let unfiltered = CommandLine.arguments.contains("--expect-unfiltered")
        let evidencePrefix = CommandLine.arguments.drop(while: { $0 != "--evidence-prefix" }).dropFirst().first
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
            @MainActor func record(_ stage: String, bitmap: Bool = false) {
                saveEvidence(stage, window: window, host: host, prefix: evidencePrefix, bitmap: bitmap)
            }
            await wait("Audit window did not become active", onTimeout: { record("window-failure", bitmap: true) }) {
                app.isRunning && app.isActive && window.isKeyWindow
            }
            host.layoutSubtreeIfNeeded()
            record("startup")

            let november = [CaptionTarget(label: "Month for November 2025", value: "Nov"),
                            CaptionTarget(label: "Year for November 2025", value: "2025")]
            let december = [CaptionTarget(label: "Month for December 2025", value: "Dec"),
                            CaptionTarget(label: "Year for December 2025", value: "2025")]
            let january = [CaptionTarget(label: "Month for January 2026", value: "Jan"),
                            CaptionTarget(label: "Year for January 2026", value: "2026")]

            @MainActor func resolve(_ captions: [CaptionTarget]) -> CaptionFrames? {
                let contentFrame = window.convertToScreen(host.convert(host.bounds, to: nil))
                return CaptionFrames.resolve(captions, rows: accessibilityTree(window: window), contentFrame: contentFrame)
            }

            @MainActor func expect(_ first: [CaptionTarget], _ second: [CaptionTarget]) async {
                let captions = first + second
                let titles = captions.map(\.label).joined(separator: ", ")
                var resolved: CaptionFrames?
                await wait("Missing active caption pair \(titles)", onTimeout: { record("pair-failure", bitmap: true) }) {
                    resolved = resolve(captions)
                    return resolved != nil
                }
                guard let resolved else { fail("Missing verified caption frames for \(titles)") }
                demand(selection.writes.isEmpty, "Caption navigation wrote the day selection \(selection.writes)")
                print("TRACE: visible captions \(titles) via \(resolved.resolver.rawValue), day selection unchanged")
            }

            @MainActor func drive(_ caption: CaptionTarget, in captions: [CaptionTarget],
                                  choices: [String], target: String?, absent: String? = nil) async {
                let label = caption.label
                guard let index = captions.firstIndex(of: caption), let resolved = resolve(captions) else {
                    record("target-failure", bitmap: true)
                    fail("Could not revalidate the entire caption group before clicking \(label)")
                }
                let frame = resolved.frames[index]
                let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
                guard host.bounds.contains(host.convert(point, from: nil)) else {
                    record("target-outside-window", bitmap: true)
                    fail("Caption \(label) fell outside the window at \(point)")
                }
                print("TRACE: clicking caption \(label) at \(point) via \(resolved.resolver.rawValue)")
                probe.arm(choices: choices, target: target, absent: absent)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
                    ) else { fail("Could not make native mouse event for \(label)") }
                    app.postEvent(event, atStart: false)
                }
                await wait("Native menu did not finish after clicking \(label)",
                           onTimeout: { record("menu-failure", bitmap: true) }) { probe.finished }
                // Allow the run loop to apply a Picker write before asserting either movement or a no-op.
                try? await Task.sleep(for: .milliseconds(200))
            }

            await expect(november, december)
            await drive(december[0], in: november + december, choices: unfiltered ? ["Nov", "Dec"] : ["Dec"],
                        target: unfiltered ? "Nov" : nil, absent: unfiltered ? nil : "Nov")
            await expect(november, december)
            await drive(november[0], in: november + december, choices: ["Nov", "Dec"], target: "Dec")
            await expect(december, january)
            await drive(december[1], in: december + january, choices: unfiltered ? ["2025", "2026"] : ["2025"],
                        target: unfiltered ? "2026" : nil, absent: unfiltered ? nil : "2026")
            await expect(december, january)
            await drive(january[1], in: december + january, choices: ["2025", "2026"], target: "2025")
            await expect(november, december)
            print(unfiltered ? "PASS: before exposes two selectable caption no-ops" :
                                "PASS: after filters both impossible choices and preserves valid caption navigation")
            exit(0)
        }
        app.run()
    }

    private static func accessibilityTree(window: NSWindow) -> [CaptionAXRow] {
        var pending: [(object: Any, depth: Int, ancestorLabels: [String])] = [(window, 0, [])]
        if let contentView = window.contentView { pending.insert((contentView, 0, []), at: 0) }
        var visited: [ObjectIdentifier: NSObject] = [:]
        var rows: [CaptionAXRow] = []
        while rows.count < 512, let entry = pending.popLast() {
            guard entry.depth <= 20, let object = entry.object as? NSObject else { continue }
            let identity = ObjectIdentifier(object)
            guard visited[identity] == nil else { continue }
            // Keep in-process, virtual SwiftUI objects alive while traversing their children.
            visited[identity] = object
            let node = object as? NSAccessibilityProtocol
            let role = node?.accessibilityRole()?.rawValue ?? text(attribute("AXRole", getter: "accessibilityRole", of: object))
            var frame = node?.accessibilityFrame() ?? .zero
            if frame.isEmpty, let position = legacy("AXPosition", of: object) as? NSValue,
               let size = legacy("AXSize", of: object) as? NSValue {
                frame = NSRect(origin: position.pointValue, size: size.sizeValue)
            }
            var isVisibleNativeControl = false
            if role == "AXMenuButton" {
                let nativeView = (object as? NSCell)?.controlView ?? (object as? NSControl)
                let visible = nativeView.map { $0.window === window && !$0.isHiddenOrHasHiddenAncestor } ?? true
                isVisibleNativeControl = (object is NSCell || object is NSControl) && visible
            }
            let row = CaptionAXRow(
                depth: entry.depth, objectType: String(describing: type(of: object)), role: role,
                label: node?.accessibilityLabel() ?? text(attribute("AXLabel", getter: "accessibilityLabel", of: object)),
                title: node?.accessibilityTitle() ?? text(attribute("AXTitle", getter: "accessibilityTitle", of: object)),
                value: text(node?.accessibilityValue() ?? attribute("AXValue", getter: "accessibilityValue", of: object)),
                description: text(legacy("AXDescription", of: object)),
                help: node?.accessibilityHelp() ?? text(attribute("AXHelp", getter: "accessibilityHelp", of: object)),
                ancestorLabels: entry.ancestorLabels, frame: frame, isVisibleNativeControl: isVisibleNativeControl
            )
            rows.append(row)
            // The SDK's navigation-order array type excludes some virtual SwiftUI child proxies.
            // Read the Objective-C arrays without imposing a Swift element type.
            let childSources = [
                attribute("AXChildren", getter: "accessibilityChildren", of: object),
                attribute("AXContents", getter: "accessibilityContents", of: object),
                attribute("AXChildrenInNavigationOrder", getter: "accessibilityChildrenInNavigationOrder", of: object)
            ]
            let children = childSources.compactMap { $0 as? NSArray }.flatMap { array in
                (0..<array.count).map { array.object(at: $0) }
            }
            let inherited = row.labels.filter { !$0.isEmpty } + entry.ancestorLabels
            pending.append(contentsOf: children.reversed().map { ($0, entry.depth + 1, inherited) })
        }
        return rows
    }

    private static func attribute(_ attribute: String, getter: String, of object: NSObject) -> Any? {
        if let value = legacy(attribute, of: object) { return value }
        let selector = NSSelectorFromString(getter)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private static func legacy(_ attribute: String, of object: NSObject) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: attribute)?.takeUnretainedValue()
    }

    private static func text(_ value: Any?) -> String {
        value.map { String(describing: $0) } ?? ""
    }

    private static func saveEvidence(_ stage: String, window: NSWindow, host: NSView, prefix: String?, bitmap: Bool) {
        let rows = accessibilityTree(window: window)
        let report = "\(rows.count) in-process accessibility entries (limit 512)\n"
            + rows.map(\.trace).joined(separator: "\n") + "\n"
        guard let prefix else { print(report); return }
        let dest = URL(fileURLWithPath: "\(prefix)-\(stage)")
        do {
            try report.write(to: dest.appendingPathExtension("ax.txt"), atomically: true, encoding: .utf8)
            if bitmap {
                if let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: image)
                    try image.representation(using: .png, properties: [:])?.write(to: dest.appendingPathExtension("png"))
                } else {
                    print("TRACE: AppKit returned no bitmap for \(stage), host bounds \(host.bounds)")
                }
            }
            print("TRACE: saved \(rows.count) AppKit AX entries for \(stage) at \(dest.lastPathComponent)")
        } catch {
            print("TRACE: could not save AppKit \(stage) evidence: \(error)")
            print(report)
        }
    }

    private static func wait(_ message: String, onTimeout: @MainActor () -> Void,
                             until condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now >= deadline {
                onTimeout()
                fail(message)
            }
            try? await Task.sleep(for: .milliseconds(60))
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
