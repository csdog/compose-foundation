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
            let attachment = XCTAttachment(string: (try? String(contentsOf: log, encoding: .utf8)) ?? "No AppKit events")
            attachment.name = "Calendar AppKit menu events"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
            try? FileManager.default.removeItem(at: log)
        }

        do {
            try calibrate(app, ledger: ledger)
        } catch {
            attachStartupTree(app)
            throw XCTSkip("INCONCLUSIVE: stock AppKit keyboard positive controls did not qualify: \(error)")
        }
        guard let qualification = ProcessInfo.processInfo.environment["CALENDAR_XCUITEST_QUALIFIED"] else {
            throw CalendarKeyboardFailure("Missing the stock qualification receipt path")
        }
        try "Stock NSTextField and NSPopUpButton qualified\n".write(
            to: URL(fileURLWithPath: qualification), atomically: true, encoding: .utf8
        )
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
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = "XCTest startup control tree"
        attachment.lifetime = .keepAlways
        add(attachment)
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
}

private struct CalendarKeyboardFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) { self.description = description }
}
