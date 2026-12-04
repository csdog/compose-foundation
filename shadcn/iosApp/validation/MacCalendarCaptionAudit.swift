import AppKit
import Darwin
import SwiftUI

@MainActor
private final class CaptionProbe: NSObject {
    private struct PointerPress {
        let point: NSPoint
        let eventNumber: Int
    }

    private var expectedChoices: [String] = []
    private var captionLabel = ""
    private var entriesOnly: String?
    private var target: String?
    private var absent: String?
    private var expectedMenu: NSMenu?
    private var menu: NSMenu?
    private var pointerPress: PointerPress?
    private var nextEventNumber = 5000
    private var driver: Timer?
    private var deadline: TimeInterval = 0
    private var openedAt: TimeInterval?
    private var actions: [String] = []
    private var failure: String?
    private var sentKey = false
    private var terminalKey: (code: UInt16, time: TimeInterval)?
    private var terminalReceived = false
    private var lastHighlight: String?
    private var armed = false
    private var windowServerRequests: [CaptionWindowServerKey] = []
    private var menuEndedAt: TimeInterval?
    private var actionAt: TimeInterval?
    private var mouseUpAtMenuEnd: TimeInterval?
    let balancePointer: Bool
    let windowServerKeys: Bool
    private(set) var finished = false
    var windowNumber = 0

    init(balancePointer: Bool, windowServerKeys: Bool) {
        self.balancePointer = balancePointer
        self.windowServerKeys = windowServerKeys
        super.init()
    }

    func arm(captionLabel: String, choices: [String], target: String?, absent: String?, nativeMenu: NSMenu?,
             entriesOnly: String?) {
        self.captionLabel = captionLabel
        self.entriesOnly = entriesOnly
        expectedChoices = choices
        self.target = target
        self.absent = absent
        expectedMenu = nativeMenu
        menu = nil
        openedAt = nil
        actions = []
        failure = nil
        sentKey = false
        terminalKey = nil
        terminalReceived = false
        lastHighlight = nil
        windowServerRequests = []
        menuEndedAt = nil
        actionAt = nil
        mouseUpAtMenuEnd = nil
        finished = false
        armed = true
        deadline = ProcessInfo.processInfo.systemUptime + 4
        let timer = Timer(fireAt: Date(), interval: 0.015, target: self, selector: #selector(advance(_:)),
                          userInfo: nil, repeats: true)
        driver = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    func mouseDown(at point: NSPoint) {
        let press = PointerPress(point: point, eventNumber: nextEventNumber)
        nextEventNumber += 1
        pointerPress = press
        postPointer(.leftMouseDown, for: press)
    }

    private func releasePointer() {
        guard let press = pointerPress else { return }
        pointerPress = nil
        postPointer(.leftMouseUp, for: press)
    }

    private func postPointer(_ type: NSEvent.EventType, for press: PointerPress) {
        let time = ProcessInfo.processInfo.systemUptime
        guard let event = NSEvent.mouseEvent(
            with: type, location: press.point, modifierFlags: [], timestamp: time, windowNumber: windowNumber,
            context: nil, eventNumber: press.eventNumber, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
        ) else { fail("Could not make native caption mouse event") }
        print("TRACE: queued pointer type=\(type.rawValue) number=\(press.eventNumber) time=\(time)")
        fflush(nil)
        NSApp.postEvent(event, atStart: false)
    }

    @objc func began(_ notification: Notification) {
        guard armed, let menu = notification.object as? NSMenu else { return }
        trace("begin", menu)
        guard self.menu == nil else { return }
        if let expectedMenu {
            guard menu === expectedMenu else { return }
        } else if let press = pointerPress {
            // If the cell has no accessible NSMenu, link tracking to its exact native down event.
            guard let event = NSApp.currentEvent, event.type == .leftMouseDown,
                  event.windowNumber == windowNumber, event.eventNumber == press.eventNumber else { return }
        }
        self.menu = menu
        openedAt = ProcessInfo.processInfo.systemUptime
        if let entriesOnly {
            let items = captionItems(in: menu)
            if let problem = validateChoices(items) { fail(problem) }
            print("PASS: observed native Calendar \(entriesOnly) menu entries")
            // This independent process observes the tracked menu and makes no keyboard claim.
            exit(0)
        }
        if balancePointer {
            // Release at the original trigger point now that the intended menu is tracking.
            // A release that closes or selects from the menu cannot pass the keyboard audit.
            releasePointer()
        }
        if let mode = RunLoop.main.currentMode, mode != .eventTracking, mode != .common, let driver {
            RunLoop.main.add(driver, forMode: mode)
        }
        // Launch the first external key from the exact menu's begin notification, even if
        // AppKit's nested tracking loop does not service application timers.
        if windowServerKeys { advanceMenu(menu) }
    }

    @objc func ended(_ notification: Notification) {
        guard armed, let endedMenu = notification.object as? NSMenu else { return }
        trace("end", endedMenu)
        guard endedMenu === menu else { return }
        menuEndedAt = ProcessInfo.processInfo.systemUptime
        if let event = NSApp.currentEvent, event.type == .leftMouseUp { mouseUpAtMenuEnd = event.timestamp }
        if let event = NSApp.currentEvent { observeKeyboard(event) }
        driver?.invalidate()
        driver = nil
        if terminalKey == nil {
            failure = failure ?? "Native caption menu closed before its requested keyboard action"
        } else if !windowServerKeys, balancePointer, NSApp.currentEvent?.type == .leftMouseUp {
            failure = failure ?? "Native caption menu ended during pointer release"
        }
        releasePointer()
        finished = true
    }

    @objc func performed(_ notification: Notification) {
        guard armed, let actionMenu = notification.object as? NSMenu, actionMenu === menu,
              let item = notification.userInfo?["MenuItem"] as? NSMenuItem else { return }
        if let event = NSApp.currentEvent { observeKeyboard(event, fromMenuAction: true) }
        actions.append(item.title)
        actionAt = ProcessInfo.processInfo.systemUptime
        trace("action \(item.title.debugDescription)", actionMenu)
    }

    func confirm() async {
        armed = false
        var lastObservedDown: TimeInterval?
        for request in windowServerRequests { lastObservedDown = await request.observedKeyDown() }
        if let failure { fail(failure) }
        demand(finished && terminalKey != nil, "Caption menu did not finish the native keyboard route")
        if windowServerKeys {
            guard let lastObservedDown, let terminalKey, let menuEndedAt, lastObservedDown >= terminalKey.time,
                  lastObservedDown <= menuEndedAt else {
                fail("The WindowServer terminal key was not observed before this exact menu ended")
            }
            if let mouseUpAtMenuEnd, mouseUpAtMenuEnd >= lastObservedDown {
                fail("Native caption menu ended during a mouse-up after the terminal key")
            }
            if target != nil {
                demand((actionAt ?? 0) >= lastObservedDown, "Native menu action must follow the witnessed Return")
            }
        } else {
            demand(!balancePointer || terminalReceived, "AppKit did not witness the queued terminal key")
        }
        let expectedActions = target.map { [$0] } ?? []
        demand(actions == expectedActions,
               "Native caption action mismatch; expected \(target as Any), dispatched \(actions)")
        if windowServerKeys {
            if let target {
                print("TRACE: WindowServer Return ended target menu \(captionLabel) with exactly one action for \(target)")
            } else {
                print("TRACE: WindowServer Escape ended target menu \(captionLabel) with zero actions")
            }
            fflush(nil)
        }
    }

    func observeKeyboard(_ event: NSEvent, fromMenuAction: Bool = false) {
        guard !windowServerKeys, balancePointer, armed, !finished || fromMenuAction, let terminalKey, !terminalReceived,
              event.type == .keyDown || event.type == .keyUp,
              event.keyCode == terminalKey.code, event.timestamp >= terminalKey.time else { return }
        terminalReceived = true
        print("TRACE: witnessed terminal keyboard code=\(event.keyCode) type=\(event.type.rawValue) "
              + "window=\(event.windowNumber) time=\(event.timestamp)")
        fflush(nil)
    }

    private func trace(_ stage: String, _ menu: NSMenu) {
        let time = ProcessInfo.processInfo.systemUptime
        let event = NSApp.currentEvent
        let mode = RunLoop.main.currentMode?.rawValue ?? "none"
        let items = menu.items.map { "\($0.title)(enabled=\($0.isEnabled),hidden=\($0.isHidden))" }
        print("TRACE: menu \(stage) id=\(ObjectIdentifier(menu)) time=\(time) openedAt=\(openedAt as Any) "
              + "mode=\(mode) event=\(event?.type.rawValue as Any) eventNumber=\(event?.eventNumber as Any) "
              + "eventWindow=\(event?.windowNumber as Any) items=\(items)")
        fflush(nil)
    }

    private func captionItems(in menu: NSMenu) -> [NSMenuItem] {
        var items = menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }
        // SwiftUI exposes the Picker label as an enabled native menu heading.
        if let heading = items.firstIndex(where: { $0.title == captionLabel }) { items.remove(at: heading) }
        return items
    }

    private func validateChoices(_ items: [NSMenuItem]) -> String? {
        let choices = items.filter(\.isEnabled).map(\.title)
        if choices != expectedChoices {
            return "Unexpected enabled native caption choices; expected \(expectedChoices), observed \(choices)"
        }
        if let absent, items.contains(where: { $0.title == absent }) {
            return "Impossible caption choice remained visible: \(absent)"
        }
        return nil
    }

    @objc private func advance(_ timer: Timer) {
        checkWindowServerTransport()
        if ProcessInfo.processInfo.systemUptime >= deadline {
            if let menu { trace("deadline", menu) }
            failure = failure ?? ("Native caption menu timed out; expected \(expectedChoices), "
                + "observed \(menu?.items.map(\.title) ?? []), highlight \(menu?.highlightedItem?.title ?? "none")")
            driver?.invalidate()
            driver = nil
            releasePointer()
            if !windowServerKeys { menu?.cancelTracking() }
            finished = true
            return
        }
        guard failure == nil, let menu else { return }
        advanceMenu(menu)
    }

    func checkWindowServerTransport() {
        if windowServerRequests.contains(where: \.failed) {
            captionInputInconclusive("WindowServer key transport failed while tracking \(captionLabel)")
        }
    }

    private func advanceMenu(_ menu: NSMenu) {
        guard windowServerRequests.last?.isRunning != true else { return }
        let items = captionItems(in: menu)
        let enabled = items.filter(\.isEnabled)
        let choices = enabled.map(\.title)
        guard terminalKey == nil, !items.isEmpty else { return }
        if !sentKey {
            trace("advance before keyboard", menu)
            if let problem = validateChoices(items) {
                failure = problem
                releasePointer()
                if !windowServerKeys { menu.cancelTracking() }
                return
            }
        }
        let highlightedItem = menu.highlightedItem
        let highlighted = highlightedItem?.title
        guard !sentKey || highlighted != lastHighlight else { return }
        if windowServerKeys { trace("native highlight \(highlighted as Any)", menu) }
        sentKey = true
        lastHighlight = highlighted
        guard let target else {
            post(53, "\u{1b}", terminal: true)
            return
        }
        guard let targetIndex = choices.firstIndex(of: target) else {
            failure = "No enabled row named \(target)"
            if !windowServerKeys { menu.cancelTracking() }
            return
        }
        if highlighted == target {
            print("TRACE: Return on native highlight \(target)")
            post(36, "\r", terminal: true)
        } else if let highlightedItem, let index = enabled.firstIndex(where: { $0 === highlightedItem }), index > targetIndex {
            post(126, "\u{F700}")
        } else {
            post(125, "\u{F701}")
        }
    }

    private func post(_ code: UInt16, _ key: String, terminal: Bool = false) {
        let time = ProcessInfo.processInfo.systemUptime
        if terminal { terminalKey = (code, time) }
        if windowServerKeys {
            print("TRACE: requesting WindowServer key code=\(code) for \(captionLabel) time=\(time)")
            fflush(nil)
            windowServerRequests.append(CaptionWindowServerKey(code: code))
            return
        }
        print("TRACE: queued keyboard code=\(code) time=\(time)")
        fflush(nil)
        let modifiers: NSEvent.ModifierFlags = (code == 125 || code == 126) ? [.function, .numericPad] : []
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: time, windowNumber: windowNumber, context: nil,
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

    let initial: Date
    private(set) var writes: [Date?] = []

    init(startingMonth: Int) {
        initial = Self.date(2025, startingMonth, 21)
    }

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
    let popupCell: NSPopUpButtonCell?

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
        // A native menu can run a nested tracking loop that prevents the main task from timing out.
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(30)) {
            FileHandle.standardError.write(Data("INCONCLUSIVE: Calendar audit exceeded its 30-second process deadline\n".utf8))
            _exit(2)
        }
        if CommandLine.arguments.dropFirst().first == "--send-window-server-key" {
            CaptionWindowServerKey.sendFromHelper(CommandLine.arguments)
        }
        let unfiltered = CommandLine.arguments.contains("--expect-unfiltered")
        let windowServerKeys = CommandLine.arguments.contains("--window-server-keys")
        let balancePointer = windowServerKeys || CommandLine.arguments.contains("--balanced-pointer")
        let entriesOnly = CommandLine.arguments.drop(while: { $0 != "--entries-only" }).dropFirst().first
        demand(entriesOnly == nil || entriesOnly == "month" || entriesOnly == "year", "Expected month or year entries")
        demand(!windowServerKeys || entriesOnly == nil, "Choose either WindowServer keys or entries-only evidence")
        let evidencePrefix = CommandLine.arguments.drop(while: { $0 != "--evidence-prefix" }).dropFirst().first
        let app = NSApplication.shared
        let selection = CaptionSelection(startingMonth: entriesOnly == "year" ? 12 : 11)
        let probe = CaptionProbe(balancePointer: balancePointer, windowServerKeys: windowServerKeys)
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
        NotificationCenter.default.addObserver(probe, selector: #selector(CaptionProbe.performed(_:)),
                                               name: NSMenu.didSendActionNotification, object: nil)
        let pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            if event.windowNumber == window.windowNumber, (5000..<5010).contains(event.eventNumber) {
                print("TRACE: AppKit dispatched pointer type=\(event.type.rawValue) number=\(event.eventNumber) "
                    + "time=\(ProcessInfo.processInfo.systemUptime)")
            }
            return event
        }
        let keyboardMonitor = if balancePointer && !windowServerKeys {
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                probe.observeKeyboard(event)
                return event
            }
        } else {
            nil as Any?
        }

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            @MainActor func record(_ stage: String, bitmap: Bool = false) {
                saveEvidence(stage, window: window, host: host, prefix: evidencePrefix, bitmap: bitmap)
            }
            await wait("Audit window did not become active", onTimeout: {
                record("window-failure", bitmap: true)
                if windowServerKeys { captionInputInconclusive("an active GUI audit window was unavailable") }
            }) {
                app.isRunning && app.isActive && window.isKeyWindow
            }
            if windowServerKeys {
                await calibrateWindowServerKeys(in: window)
                window.contentView = host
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
                let popupCells = accessibilityTree(window: window).filter {
                    $0.frame == frame && $0.role == "AXMenuButton" && $0.isVisibleNativeControl
                }.compactMap(\.popupCell).reduce(into: [NSPopUpButtonCell]()) { cells, cell in
                    if !cells.contains(where: { $0 === cell }) { cells.append(cell) }
                }
                let popupCell = popupCells.count == 1 ? popupCells[0] : nil
                let nativeMenu = popupCell?.menu
                if windowServerKeys { demand(nativeMenu != nil, "WindowServer case needs the exact native menu for \(label)") }
                let entry = balancePointer ? "balanced pointer" : "held pointer"
                print("TRACE: opening caption \(label) at \(point) via \(resolved.resolver.rawValue), entry=\(entry), "
                    + "expectedMenu=\(nativeMenu.map { ObjectIdentifier($0) } as Any)")
                fflush(nil)
                probe.arm(captionLabel: label, choices: choices, target: target, absent: absent,
                          nativeMenu: nativeMenu, entriesOnly: entriesOnly)
                probe.mouseDown(at: point)
                await wait("Native menu did not finish after opening \(label)",
                           onTimeout: {
                               record("menu-failure", bitmap: true)
                               probe.checkWindowServerTransport()
                           }) { probe.finished }
                // The target action may follow didEndTracking. Wait for it and the Picker render before checking captions.
                try? await Task.sleep(for: .milliseconds(200))
                await probe.confirm()
            }

            if entriesOnly == "year" {
                await expect(december, january)
                await drive(december[1], in: december + january, choices: unfiltered ? ["2025", "2026"] : ["2025"],
                            target: nil, absent: unfiltered ? nil : "2026")
                fail("Did not observe the native year menu entries")
            }

            await expect(november, december)
            await drive(december[0], in: november + december, choices: unfiltered ? ["Nov", "Dec"] : ["Dec"],
                        target: unfiltered ? "Nov" : nil, absent: unfiltered ? nil : "Nov")
            if entriesOnly == "month" { fail("Did not observe the native month menu entries") }
            await expect(november, december)
            await drive(november[0], in: november + december, choices: ["Nov", "Dec"], target: "Dec")
            await expect(december, january)
            await drive(december[1], in: december + january, choices: unfiltered ? ["2025", "2026"] : ["2025"],
                        target: unfiltered ? "2026" : nil, absent: unfiltered ? nil : "2026")
            await expect(december, january)
            await drive(january[1], in: december + january, choices: ["2025", "2026"], target: "2025")
            await expect(november, december)
            if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
            if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
            print(unfiltered ? "PASS: before exposes two selectable caption no-ops" :
                                "PASS: after filters both impossible choices and preserves valid caption navigation")
            exit(0)
        }
        app.run()
    }

    private static func calibrateWindowServerKeys(in window: NSWindow) async {
        CaptionWindowServerKey.preflight(target: ProcessInfo.processInfo.processIdentifier)
        let content = NSView(frame: window.contentView?.bounds ?? .zero)
        let field = NSTextField(frame: NSRect(x: 24, y: 24, width: 220, height: 24))
        field.isEditable = true
        content.addSubview(field)
        window.contentView = content
        guard window.isKeyWindow, window.makeFirstResponder(field) else {
            captionInputInconclusive("ordinary AppKit text field did not receive focus for key calibration")
        }
        field.selectText(nil)
        guard field.currentEditor() != nil else {
            captionInputInconclusive("ordinary AppKit text field did not receive focus for key calibration")
        }
        let request = CaptionWindowServerKey(code: 0)
        _ = await request.observedKeyDown()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        while field.currentEditor()?.string.isEmpty == true && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard window.isKeyWindow, field.currentEditor()?.string == "a" else {
            captionInputInconclusive("witnessed key did not type exactly one 'a' in the AppKit calibration field")
        }
        print("TRACE: WindowServer witnessed the calibration key and ordinary AppKit text input received it once")
        fflush(nil)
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
                ancestorLabels: entry.ancestorLabels, frame: frame, isVisibleNativeControl: isVisibleNativeControl,
                popupCell: (object as? NSPopUpButtonCell) ?? ((object as? NSPopUpButton)?.cell as? NSPopUpButtonCell)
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
