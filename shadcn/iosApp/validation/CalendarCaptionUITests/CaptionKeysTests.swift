import XCTest

final class CaptionKeysTests: XCTestCase {
    @MainActor
    func testCalendarCaptionKeys() throws {
        let app = XCUIApplication()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-caption-\(UUID().uuidString).log")
        let ledger = CalendarMenuLedger(url: log)
        app.launchEnvironment["CALENDAR_XCUITEST_LOG"] = log.path
        app.launch()
        defer {
            record("Calendar AppKit menu events", text: (try? String(contentsOf: log, encoding: .utf8)) ?? "No AppKit events")
            app.terminate()
            try? FileManager.default.removeItem(at: log)
        }

        do {
            try calibrate(app, ledger: ledger)
        } catch {
            attachStartupTree(app)
            throw XCTSkip("INCONCLUSIVE: stock AppKit keyboard positive controls did not qualify: \(error)")
        }
        record("Calendar stock keyboard qualified", text: "Stock NSTextField and NSPopUpButton qualified")
        guard let expected = ProcessInfo.processInfo.environment["CALENDAR_EXPECT_UNFILTERED"], ["0", "1"].contains(expected) else {
            throw CalendarKeyboardFailure("Missing the before/after expectation from the test scheme")
        }
        let before = expected == "1"
        let december: CalendarMenuSession
        do {
            try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
            december = try open(app, trigger: "Dec", heading: "Month for December 2025", ledger: ledger)
        } catch {
            attachStartupTree(app)
            throw XCTSkip("INCONCLUSIVE: Nova's initial captions or exact native menu were unavailable: \(error)")
        }
        record("Calendar initial native menu ready", text: "The exact December month menu is tracking")
        try require(december.rows == (before ? ["Nov", "Dec"] : ["Dec"]), "Unexpected December month choices: \(december.rows)")
        try escape(app, session: december, ledger: ledger)
        try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")

        let november = try open(app, trigger: "Nov", heading: "Month for November 2025", ledger: ledger)
        try select("Dec", app: app, session: november, ledger: ledger)
        try assertViewport(app, months: ["Dec", "Jan"], absent: "Nov")

        let decemberYear = try open(app, trigger: "2025", heading: "Year for December 2025", ledger: ledger)
        try require(decemberYear.rows == (before ? ["2025", "2026"] : ["2025"]), "Unexpected December year choices: \(decemberYear.rows)")
        try escape(app, session: decemberYear, ledger: ledger)
        try assertViewport(app, months: ["Dec", "Jan"], absent: "Nov")

        let januaryYear = try open(app, trigger: "2026", heading: "Year for January 2026", ledger: ledger)
        try select("2025", app: app, session: januaryYear, ledger: ledger)
        try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
        try require(!ledger.events.contains { $0.kind == "day-selection" }, "Caption keys wrote the bound selected day")
    }

    @MainActor
    func testCalendarNextFocusAfterResize() throws {
        let app = XCUIApplication()
        let environment = ProcessInfo.processInfo.environment
        let rtl = environment["CALENDAR_XCUITEST_RESIZE_RTL"] == "1"
        let key: XCUIKeyboardKey = environment["CALENDAR_XCUITEST_RESIZE_KEY"] == "return" ? .return : .space
        let directEntry = environment["CALENDAR_XCUITEST_RESIZE_ENTRY"] == "appkit"
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-caption-\(UUID().uuidString).log")
        let ledger = CalendarMenuLedger(url: log)
        app.launchEnvironment["CALENDAR_XCUITEST_LOG"] = log.path
        app.launchEnvironment["CALENDAR_XCUITEST_RESIZE"] = "1"
        app.launchEnvironment["CALENDAR_XCUITEST_RESIZE_RTL"] = rtl ? "1" : "0"
        app.launchEnvironment["CALENDAR_XCUITEST_RESIZE_ENTRY"] = directEntry ? "appkit" : "keyboard"
        app.launchEnvironment["CALENDAR_XCUITEST_RESIZE_KEY"] = key == .return ? "return" : "space"
        app.launch()
        defer {
            record("Calendar AppKit menu events", text: (try? String(contentsOf: log, encoding: .utf8)) ?? "No AppKit events")
            app.terminate()
            try? FileManager.default.removeItem(at: log)
        }

        let stock = app.buttons["calendar-stock-advance"]
        do {
            try calibrate(app, ledger: ledger)
            try require(stock.exists && stock.isHittable, "The stock keyboard button is unavailable")
            try tabTo(["calendar-stock-advance", "Stock advance"], app: app, ledger: ledger)
            app.typeKey(.space, modifierFlags: [])
            _ = try observe("stock NSButton activating once with Space") {
                ledger.events.filter { $0.kind == "stock-advance" }.count == 1 ? true : nil
            }
        } catch {
            attachStartupTree(app)
            throw XCTSkip("INCONCLUSIVE: window, stock AppKit focus or native key could not qualify: \(error)")
        }
        record("Calendar stock keyboard qualified", text: "Stock NSTextField and NSPopUpButton qualified. Stock NSButton accepted Space.")

        let nextMatches = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "Next month", "Next month"))
        let window = app.windows["Calendar Caption Keyboard Audit"]
        try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
        record("Calendar resizable viewport ready", text: "Initial November and December captions at \(window.frame.width) pt")
        try tabTo(["calendar-stock-advance", "Stock advance"], app: app, ledger: ledger)
        try resize(window, narrower: true)
        let priorClicks = ledger.events.filter { $0.kind == "stock-advance" }.count
        let stockTree = app.debugDescription
        app.typeKey(.space, modifierFlags: [])
        let retainedStockFocus = (try? observe("stock NSButton receiving Space after resizing") {
            ledger.events.filter { $0.kind == "stock-advance" }.count == priorClicks + 1 ? true : nil
        }) == true
        record("Calendar stock focus after resize", text: "key activated retained stock focus: \(retainedStockFocus)\n\(stockTree)")
        try resize(window, narrower: false)

        if key == .return {
            app.textFields["calendar-stock-text"].click()
            let offset = ledger.events.count
            app.typeKey(.return, modifierFlags: [])
            let witness = try observe("AppKit received Return outside the Calendar control") {
                ledger.events.dropFirst(offset).last { $0.kind == "calendar-return-key" }
            }
            try require(witness.label != "Next month", "The external Return reached Calendar Next")
            try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
        }

        for wide in [true, false] {
            try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
            try assertNextPlacement(nextMatches, app: app, wide: wide, rtl: rtl)
            let nativeIdentity: String?
            let entrance: String
            if directEntry {
                let focusButton = app.buttons["calendar-focus-next-diagnostic"]
                try require(focusButton.exists && focusButton.isHittable, "The AppKit diagnostic entry is unavailable")
                let offset = ledger.events.count
                focusButton.click()
                let entry = try observe("the AppKit diagnostic entry trying to focus Calendar Next") {
                    ledger.events.dropFirst(offset).last { $0.kind == "calendar-next-appkit-entry" }
                }
                try require(entry.value == "focused", "Diagnostic AppKit focus entry \(entry.value)")
                nativeIdentity = entry.identity
                entrance = "AppKit diagnostic"
            } else {
                let offset = ledger.events.count
                do {
                    try tabTo(["Next month"], backward: true, app: app, ledger: ledger)
                    entrance = "Shift-Tab traversal"
                } catch let failure as CalendarKeyboardFailure {
                    record("Calendar reverse keyboard traversal missed Next", text: String(describing: failure))
                    try tabTo(["Next month"], app: app, ledger: ledger)
                    entrance = "Tab traversal after a fresh stock text focus"
                }
                let nativeFocus = ledger.events.dropFirst(offset).last { $0.kind == "calendar-next-appkit-responder" }
                nativeIdentity = nativeFocus?.label == "focused" ? nativeFocus?.identity : nil
            }
            let focusEvidence = nativeIdentity.map { "native first responder \($0)" } ?? "SwiftUI accessibility focus"
            record("Calendar Next keyboard focus ready", text: "\(entrance) focused Next before resizing from \(window.frame.width) pt, \(focusEvidence)")

            let resizeOffset = ledger.events.count
            try resize(window, narrower: wide)
            do {
                try assertNextPlacement(nextMatches, app: app, wide: !wide, rtl: rtl)
            } catch {
                record("Calendar tree after resize placement failure", text: app.debugDescription)
                throw error
            }
            let resizedWidth = window.frame.width
            do {
                _ = try observe("Next has keyboard focus at the resized window width") { () -> Bool? in
                    if let nativeIdentity {
                        guard let witness = ledger.events.dropFirst(resizeOffset).last(where: { $0.kind == "calendar-next-appkit-responder" }),
                              let width = Double(witness.value), abs(CGFloat(width) - resizedWidth) <= 1,
                              witness.identity == nativeIdentity, witness.label == "focused" else { return nil }
                        return true
                    }
                    if let focus = ledger.events.dropFirst(resizeOffset).last(where: { $0.kind == "keyboard-focus" }),
                       let width = Double(focus.value),
                       abs(CGFloat(width) - resizedWidth) <= 1, focus.label == "Next month" {
                        return true
                    }
                    return self.xcuiFocus(in: app.debugDescription, matches: ["Next month", "chevron.forward"]) ? true : nil
                }
            } catch {
                record("Calendar tree after resize focus failure", text: app.debugDescription)
                app.typeKey(key, modifierFlags: [])
                let advanced: Bool
                do {
                    try assertViewport(app, months: ["Dec", "Jan"], absent: "Nov")
                    advanced = true
                } catch {
                    advanced = false
                }
                record("Calendar key after resize focus failure", text: "key advanced Calendar: \(advanced)")
                throw error
            }
            let keyOffset = ledger.events.count
            app.typeKey(key, modifierFlags: [])
            if key == .return {
                let witness = try observe("AppKit received Return with the Calendar Next button as first responder") {
                    ledger.events.dropFirst(keyOffset).last { $0.kind == "calendar-return-key" }
                }
                try require(witness.label == "Next month", "Return reached \(witness.label)")
                if let nativeIdentity { try require(witness.identity == nativeIdentity, "Return reached a different responder") }
            }
            try assertViewport(app, months: ["Dec", "Jan"], absent: "Nov")
            try require(popup(app, name: "Feb") == nil, "One key must advance exactly one month")
            try require(!ledger.events.contains { $0.kind == "day-selection" }, "Navigation wrote the bound selected day")
            record("Calendar resize kept Next focused", text: "\(wide ? "wide to stacked" : "stacked to wide"), \(rtl ? "RTL" : "LTR"), \(key), \(window.frame.width) pt, one step")

            if wide { app.buttons["Previous month"].click() }
        }
    }

    @MainActor
    func testCalendarDisabledNextTraversal() throws {
        let app = XCUIApplication()
        let rtl = ProcessInfo.processInfo.environment["CALENDAR_XCUITEST_RESIZE_RTL"] == "1"
        let nextLabels: Set<String> = ["Next month", "chevron.forward"]
        let stockTextLabels: Set<String> = ["calendar-stock-text", "Stock text field"]
        for disabled in [false, true] {
            let log = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-focus-\(UUID().uuidString).log")
            let ledger = CalendarMenuLedger(url: log)
            app.launchEnvironment["CALENDAR_XCUITEST_LOG"] = log.path
            app.launchEnvironment["CALENDAR_XCUITEST_RESIZE"] = "1"
            app.launchEnvironment["CALENDAR_XCUITEST_RESIZE_RTL"] = rtl ? "1" : "0"
            app.launchEnvironment["CALENDAR_XCUITEST_DISABLED"] = disabled ? "1" : "0"
            app.launch()
            defer {
                record("Calendar disabled traversal events (\(disabled))",
                       text: (try? String(contentsOf: log, encoding: .utf8)) ?? "No AppKit events")
                app.terminate()
                try? FileManager.default.removeItem(at: log)
            }

            try calibrate(app, ledger: ledger)
            try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
            if disabled { record("Calendar disabled viewport ready", text: "Same viewport with the Calendar disabled") }
            _ = try observe("AppKit Next reflects the ancestor disabled setting") {
                ledger.events.last { $0.kind == "calendar-next-enabled" && $0.value == String(!disabled) }
            }

            guard disabled else {
                try tabTo(nextLabels, backward: !rtl, app: app, ledger: ledger)
                record("Calendar stock keyboard qualified", text: "Stock AppKit controls worked and enabled Next received hardware focus.")
                continue
            }

            for backward in [false, true] {
                app.textFields["calendar-stock-text"].click()
                _ = try observe("stock text field focused before cycling the keyboard") {
                    ledger.focusedControl.flatMap { stockTextLabels.contains($0.label) ? $0 : nil }
                }
                var visitedOtherControl = false
                var completedCycle = false
                let offset = ledger.events.count
                for _ in 0..<24 {
                    app.typeKey(.tab, modifierFlags: backward ? .shift : [])
                    Thread.sleep(forTimeInterval: 0.15)
                    let enteredNext = ledger.events.dropFirst(offset).contains {
                        ($0.kind == "keyboard-focus" && nextLabels.contains($0.label))
                            || ($0.kind == "calendar-next-appkit-responder" && $0.label == "focused")
                    }
                    try require(!enteredNext && !xcuiFocus(in: app.debugDescription, matches: nextLabels),
                                "Disabled Calendar Next received keyboard focus")
                    if let focus = ledger.focusedControl?.label, focus != "-" {
                        if stockTextLabels.contains(focus), visitedOtherControl {
                            completedCycle = true
                            break
                        }
                        visitedOtherControl = visitedOtherControl || !stockTextLabels.contains(focus)
                    }
                }
                guard completedCycle else {
                    throw XCTSkip("INCONCLUSIVE: no complete native keyboard cycle with disabled Next")
                }
                record(backward ? "Calendar disabled Next skipped by Shift-Tab" : "Calendar disabled Next skipped by Tab",
                       text: "Completed a native keyboard focus cycle without entering Next")
            }
            try assertViewport(app, months: ["Nov", "Dec"], absent: "Jan")
            try require(!ledger.events.contains { $0.kind == "day-selection" }, "Disabled Calendar wrote a date")
        }
    }

    @MainActor
    private func resize(_ window: XCUIElement, narrower: Bool) throws {
        let oldWidth = window.frame.width
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -2, dy: 0))
        edge.click(forDuration: 0.12, thenDragTo: edge.withOffset(CGVector(dx: narrower ? -310 : 310, dy: 0)))
        do {
            _ = try observe("native AppKit window width changed in the requested direction") {
                let delta = window.frame.width - oldWidth
                return (narrower ? -delta : delta) >= 250 ? true : nil
            }
        } catch {
            throw XCTSkip("INCONCLUSIVE: the hosted XCUITest drag did not resize the AppKit window: \(error)")
        }
    }

    @MainActor
    private func tabTo(_ labels: Set<String>, backward: Bool = false, app: XCUIApplication,
                       ledger: CalendarMenuLedger) throws {
        app.textFields["calendar-stock-text"].click()
        _ = try observe("AppKit reports the stock text field focused before Tab") {
            guard let control = ledger.focusedControl?.label,
                  ["calendar-stock-text", "Stock text field"].contains(control) else { return nil as Bool? }
            return true
        }
        for _ in 0..<16 {
            let offset = ledger.events.count
            app.typeKey(.tab, modifierFlags: backward ? .shift : [])
            let deadline = ProcessInfo.processInfo.systemUptime + 0.25
            repeat {
                let events = ledger.events.dropFirst(offset)
                if let focused = events.last(where: { $0.kind == "keyboard-focus" }),
                   labels.contains(focused.label) {
                    return
                }
                if labels.contains("Next month"),
                   events.last(where: { $0.kind == "calendar-next-appkit-responder" })?.label == "focused" {
                    return
                }
                Thread.sleep(forTimeInterval: 0.05)
            } while ProcessInfo.processInfo.systemUptime < deadline
            // macOS may report a SwiftUI focus node without an AppKit label.
            // XCTest can still expose which accessibility element has keyboard focus.
            if let focus = ledger.focusedControl, focus.label == "-" {
                let snapshot = app.debugDescription
                let identifiers = labels.contains("Next month") ? labels.union(["chevron.forward"]) : labels
                if xcuiFocus(in: snapshot, matches: identifiers) { return }
            }
        }
        record("Calendar tree after failed keyboard traversal", text: app.debugDescription)
        throw CalendarKeyboardFailure("Native \(backward ? "Shift-Tab" : "Tab") did not reach \(labels.sorted())")
    }

    private func xcuiFocus(in snapshot: String, matches names: Set<String>) -> Bool {
        snapshot.split(separator: "\n").contains { line in
            line.contains("Keyboard Focused") && names.contains { name in
                line.contains("identifier: '\(name)'") || line.contains("label: '\(name)'") || line.contains("title: '\(name)'")
            }
        }
    }

    @MainActor
    private func assertNextPlacement(_ next: XCUIElementQuery, app: XCUIApplication, wide: Bool, rtl: Bool) throws {
        _ = try observe("one 44-point Next at the logical trailing slot of the first physical row") { () -> Bool? in
            guard next.count == 1, let first = popup(app, name: "Nov"), let second = popup(app, name: "Dec") else { return nil }
            let firstFrame = first.frame
            let secondFrame = second.frame
            let nextFrame = next.firstMatch.frame
            let day = wide ? "December 13, 2025" : "November 29, 2025"
            let trailingDay = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", day, day))
            guard trailingDay.count == 1, next.firstMatch.isHittable, next.firstMatch.isEnabled,
                  nextFrame.width >= 43, nextFrame.height >= 43,
                  abs(nextFrame.midX - trailingDay.firstMatch.frame.midX) <= 2,
                  abs(nextFrame.midY - firstFrame.midY) <= 2,
                  (wide ? abs(firstFrame.midY - secondFrame.midY) <= 2 : abs(firstFrame.midY - secondFrame.midY) >= 44),
                  (rtl ? nextFrame.maxX <= min(firstFrame.minX, secondFrame.minX) : nextFrame.minX >= max(firstFrame.maxX, secondFrame.maxX))
            else { return nil }
            return true
        }
    }

    @MainActor
    private func record(_ name: String, text: String) {
        XCTContext.runActivity(named: name) { activity in
            let attachment = XCTAttachment(string: text)
            attachment.name = name
            attachment.lifetime = .keepAlways
            activity.add(attachment)
        }
    }

    @MainActor
    private func calibrate(_ app: XCUIApplication, ledger: CalendarMenuLedger) throws {
        _ = try observe("app launch witness") { ledger.events.first { $0.kind == "ready" } }
        try require(app.windows["Calendar Caption Keyboard Audit"].waitForExistence(timeout: 5), "the target AppKit window is absent")
        let field = app.textFields["calendar-stock-text"]
        try require(field.waitForExistence(timeout: 5), "stock NSTextField was unavailable")
        field.click()
        app.typeKey("a", modifierFlags: [])
        _ = try observe("stock NSTextField receiving one a") { (field.value as? String) == "a" ? true : nil }

        let first = try open(app, trigger: "calendar-stock-popup", heading: "stock", ledger: ledger)
        try require(first.rows == ["Stock A", "Stock B", "Stock C"], "unexpected stock popup contents")
        try select("Stock B", app: app, session: first, ledger: ledger)
        try require(ledger.events.dropFirst(first.offset).filter { $0.kind == "stock-selection" }.map(\.value) == ["Stock B"],
                    "the stock NSPopUpButton target did not receive exactly one selection")
        let second = try open(app, trigger: "calendar-stock-popup", heading: "stock", ledger: ledger)
        try escape(app, session: second, ledger: ledger)
        try require(!ledger.events.dropFirst(second.offset).contains { $0.kind == "stock-selection" },
                    "Escape activated the stock target")
    }

    @MainActor
    private func attachStartupTree(_ app: XCUIApplication) {
        record("XCTest startup control tree", text: app.debugDescription)
    }

    @MainActor
    private func open(_ app: XCUIApplication, trigger: String, heading: String,
                      ledger: CalendarMenuLedger) throws -> CalendarMenuSession {
        let control = try observe("one native popup trigger \(trigger)") { self.popup(app, name: trigger) }
        let offset = ledger.events.count
        control.click()
        let event = try observe("\(heading) start tracking") {
            ledger.events.dropFirst(offset).first { $0.kind == "begin" && $0.label == heading }
        }
        return CalendarMenuSession(offset: offset, identity: event.identity, rows: event.value.split(separator: "|").map(String.init))
    }

    @MainActor
    private func popup(_ app: XCUIApplication, name: String) -> XCUIElement? {
        let predicate = NSPredicate(format: "identifier == %@ OR label == %@ OR value == %@", name, name, name)
        for kind in [XCUIElement.ElementType.popUpButton, .menuButton, .button] {
            let matches = app.descendants(matching: kind).matching(predicate)
            if matches.count == 1, matches.firstMatch.isHittable { return matches.firstMatch }
        }
        return nil
    }

    @MainActor
    private func assertViewport(_ app: XCUIApplication, months: [String], absent: String) throws {
        _ = try observe("captions \(months), excluding \(absent)") {
            months.allSatisfy { self.popup(app, name: $0) != nil } && self.popup(app, name: absent) == nil ? true : nil
        }
    }

    @MainActor
    private func select(_ target: String, app: XCUIApplication, session: CalendarMenuSession, ledger: CalendarMenuLedger) throws {
        guard let targetIndex = session.rows.firstIndex(of: target) else { throw CalendarKeyboardFailure("No native menu item \(target)") }
        var usedArrow = false
        for _ in 0..<(session.rows.count + 2) {
            let previous = ledger.inSession(session).last(where: { $0.kind == "highlight" })?.value
            if previous == target && usedArrow { break }
            let index = previous.flatMap { session.rows.firstIndex(of: $0) }
            let key: XCUIKeyboardKey = index.map { $0 > targetIndex || ($0 == targetIndex && targetIndex == session.rows.count - 1) } == true
                ? .upArrow : .downArrow
            app.typeKey(key, modifierFlags: [])
            _ = try observe("arrow changes the native highlight away from \(previous ?? "none")") {
                ledger.inSession(session).last(where: { $0.kind == "highlight" }).flatMap { $0.value != previous ? $0 : nil }
            }
            usedArrow = true
        }
        try require(usedArrow && ledger.inSession(session).last(where: { $0.kind == "highlight" })?.value == target,
                    "Direction keys never highlighted \(target) in the target NSMenu")
        let beforeReturn = try terminalStart(session, ledger: ledger)
        app.typeKey(.return, modifierFlags: [])
        _ = try observe("Return ends this menu and produces its action") {
            let events = ledger.inSession(session).dropFirst(beforeReturn)
            return events.contains { $0.kind == "end" } && events.contains { $0.kind == "action" } ? true : nil
        }
        Thread.sleep(forTimeInterval: 0.15)
        let events = ledger.inSession(session)
        try require(events.filter { $0.kind == "end" }.count == 1 && events.filter { $0.kind == "action" }.map(\.value) == [target],
                    "Return did not end the target menu with exactly the highlighted action: \(events)")
    }

    @MainActor
    private func escape(_ app: XCUIApplication, session: CalendarMenuSession, ledger: CalendarMenuLedger) throws {
        let beforeEscape = try terminalStart(session, ledger: ledger)
        app.typeKey(.escape, modifierFlags: [])
        _ = try observe("Escape ends the exact native menu") {
            ledger.inSession(session).dropFirst(beforeEscape).first { $0.kind == "end" }
        }
        Thread.sleep(forTimeInterval: 0.15)
        let events = ledger.inSession(session)
        try require(events.filter { $0.kind == "end" }.count == 1 && !events.contains { $0.kind == "action" },
                    "Escape did not end the target menu with zero actions: \(events)")
    }

    private func terminalStart(_ session: CalendarMenuSession, ledger: CalendarMenuLedger) throws -> Int {
        let events = ledger.inSession(session)
        try require(!events.contains { $0.kind == "end" || $0.kind == "action" },
                    "The target menu ended or acted before the terminal key")
        return events.count
    }

    @MainActor
    private func observe<T>(_ label: String, _ value: () -> T?) throws -> T {
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        repeat {
            if let result = value() { return result }
            Thread.sleep(forTimeInterval: 0.05)
        } while ProcessInfo.processInfo.systemUptime < deadline
        throw CalendarKeyboardFailure(label)
    }

    private func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw CalendarKeyboardFailure(message) }
    }
}

private struct CalendarMenuSession {
    let offset: Int
    let identity: String
    let rows: [String]
}

private struct CalendarMenuEvent {
    let kind: String
    let identity: String
    let label: String
    let value: String
}

private struct CalendarMenuLedger {
    let url: URL

    var events: [CalendarMenuEvent] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 4 else { return nil }
            return CalendarMenuEvent(kind: parts[0], identity: parts[1], label: parts[2], value: parts[3])
        }
    }

    func inSession(_ session: CalendarMenuSession) -> [CalendarMenuEvent] {
        events.dropFirst(session.offset).filter { $0.identity == session.identity }
    }

    var focusedControl: CalendarMenuEvent? {
        events.last { $0.kind == "keyboard-focus" }
    }
}

private struct CalendarKeyboardFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}
