import AppKit
import SwiftUI

private enum CalendarViewportCase: String, CaseIterable {
    case single, stacked, horizontal, wrapped

    var monthCount: Int { self == .single ? 1 : self == .wrapped ? 3 : 2 }
    var width: CGFloat { self == .horizontal || self == .wrapped ? 672 : 324 }
    var columns: Int { self == .horizontal || self == .wrapped ? 2 : 1 }
}

@MainActor
private final class CalendarViewportState: ObservableObject {
    static let calendar: Foundation.Calendar = {
        var calendar = Foundation.Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }()

    static func date(_ month: Int, _ day: Int = 1) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    var range: CalendarRange? = .init(start: CalendarViewportState.date(2, 2), end: CalendarViewportState.date(2, 9))
    var rangeWrites = 0
    var beforeFocused = false
}

private struct CalendarViewportProbe: View {
    @ObservedObject var state: CalendarViewportState
    @FocusState private var beforeFocused: Bool
    let test: CalendarViewportCase
    let locale: Locale
    let rtl: Bool
    let keyboard: Bool

    var body: some View {
        VStack {
            if keyboard {
                Text("Before Calendar").focusable().focused($beforeFocused)
                    .onAppear { beforeFocused = true }
                    .onChange(of: beforeFocused) { _, focused in state.beforeFocused = focused }
            }
            Shadcn.Calendar(range: Binding(get: { state.range }, set: { newValue in
                state.rangeWrites += 1
                state.range = newValue
            }), initialMonth: CalendarViewportState.date(2),
            in: CalendarViewportState.date(1)...CalendarViewportState.date(5, 28), numberOfMonths: test.monthCount)
                .frame(width: test.width)
            if keyboard { Text("After Calendar").focusable() }
            Spacer(minLength: 0)
        }
        .padding(12)
        .environment(\.calendar, CalendarViewportState.calendar)
        .environment(\.locale, locale)
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
enum MacCalendarViewportAudit {
    private static let previous = "Previous month"
    private static let next = "Next month"

    static func main() {
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(25)) {
            FileHandle.standardError.write(Data("INCONCLUSIVE: Calendar viewport audit exceeded 25 seconds\n".utf8))
            exit(2)
        }
        let args = CommandLine.arguments
        guard let test = CalendarViewportCase.allCases.first(where: { args.contains("--\($0.rawValue)") }) else {
            fail("Specify --single, --stacked, --horizontal, or --wrapped")
        }
        let rtl = args.contains("--rtl")
        let keyboard = args.contains("--keyboard")
        let legacy = args.contains("--expect-legacy")
        let locale = Locale(identifier: rtl ? "ar_SA@numbers=latn" : "en_US")
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = CalendarViewportState.calendar
        formatter.timeZone = CalendarViewportState.calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        let caption: (Int) -> String = { formatter.string(from: CalendarViewportState.date($0)) }
        let state = CalendarViewportState()
        let app = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: test.width + 32, height: 780),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        app.setActivationPolicy(.regular)
        window.contentView = NSHostingView(rootView: CalendarViewportProbe(state: state, test: test,
                                                                          locale: locale, rtl: rtl, keyboard: keyboard))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            await wait("AppKit window and initial month captions are not accessible") {
                window.isKeyWindow && (2..<(2 + test.monthCount)).allSatisfy { self.frames(caption($0), in: window).count == 1 }
            }
            let captions = (2..<(2 + test.monthCount)).map { frame(caption($0), in: window) }
            let previousFrame = frame(previous, role: .button, in: window)
            let nextFrame = frame(next, role: .button, in: window)
            print("TRACE: \(test.rawValue) \(rtl ? "RTL" : "LTR") prev=\(previousFrame) next=\(nextFrame) captions=\(captions)")
            let firstRow = Array(captions.prefix(test.columns))
            require(firstRow.allSatisfy { abs($0.midY - captions[0].midY) <= 2 }, "The first month row does not match the expected width")
            require(captions.dropFirst(test.columns).allSatisfy { $0.midY < captions[0].midY - 44 },
                    "Expected the remaining months on later rows")
            require(abs(previousFrame.midY - captions[0].midY) <= 2, "Previous must align with the first row")
            let expectedTarget = legacy ? captions.last! : captions[0]
            require(abs(nextFrame.midY - expectedTarget.midY) <= 2, "Next is not on the expected \(legacy ? "last month" : "first row")")
            require(!previousFrame.intersects(nextFrame) && captions.allSatisfy {
                !$0.intersects(previousFrame) && !$0.intersects(nextFrame)
            }, "Arrow hit regions must not overlap captions or each other")
            require([previousFrame, nextFrame].allSatisfy { $0.width >= 43 && $0.height >= 43 },
                    "Arrows must retain their 44-point native hit regions")
            if rtl {
                require(previousFrame.midX > firstRow.map(\.maxX).max()! && nextFrame.midX < (legacy ? captions.last!.minX : firstRow.map(\.minX).min()!),
                        "RTL navigation must use logical leading and trailing")
            } else {
                require(previousFrame.midX < firstRow.map(\.minX).min()! && nextFrame.midX > (legacy ? captions.last!.maxX : firstRow.map(\.maxX).max()!),
                        "LTR navigation must use logical leading and trailing")
            }

            if keyboard {
                await checkKeyboard(state, window: window, adjacent: !legacy)
            } else {
                click(nextFrame, in: window)
            }
            await wait("Next did not move the visible month without changing selection") {
                self.frames(caption(2), in: window).isEmpty && self.frames(caption(3), in: window).count == 1
            }
            click(frame(previous, role: .button, in: window), in: window)
            await wait("Previous did not restore February") { self.frames(caption(2), in: window).count == 1 }
            click(frame(previous, role: .button, in: window), in: window)
            await wait("Previous did not reach the lower bound") { self.frames(caption(1), in: window).count == 1 }
            click(frame(previous, role: .button, in: window), in: window)
            try? await Task.sleep(for: .milliseconds(150))
            require(frames(caption(1), in: window).count == 1 && frames(caption(12), in: window).isEmpty,
                    "Previous escaped the month bounds")
            for anchor in 2...(6 - test.monthCount) {
                click(frame(next, role: .button, in: window), in: window)
                await wait("Next did not move exactly one month to \(anchor)") {
                    self.frames(caption(anchor - 1), in: window).isEmpty && self.frames(caption(anchor), in: window).count == 1
                }
            }
            click(frame(next, role: .button, in: window), in: window)
            try? await Task.sleep(for: .milliseconds(150))
            require(frames(caption(6 - test.monthCount), in: window).count == 1 && frames(caption(6), in: window).isEmpty,
                    "Next escaped the month bounds")
            require(state.rangeWrites == 0, "Viewport navigation wrote to the range binding")
            print("PASS: native Calendar viewport \(test.rawValue) \(rtl ? "RTL" : "LTR")")
            exit(0)
        }
        app.run()
    }

    private static func checkKeyboard(_ state: CalendarViewportState, window: NSWindow, adjacent: Bool) async {
        await wait("The outside keyboard control did not receive initial focus") { state.beforeFocused }
        var focusedArrows: [String] = []
        var previousTab: Int?
        for tab in 0..<14 {
            key(48, "\t", in: window)
            try? await Task.sleep(for: .milliseconds(90))
            guard let focused = accessibilityObject("accessibilityApplicationFocusedUIElement", of: NSApp) as? NSObject else { continue }
            let labels = names(focused)
            print("TRACE: Tab focus \(labels)")
            if labels.contains(previous) || labels.contains(next) {
                let arrow = labels.contains(previous) ? previous : next
                if focusedArrows.last != arrow { focusedArrows.append(arrow) }
                if arrow == next {
                    require(!adjacent || previousTab == tab - 1, "Shared navigation arrows must be consecutive Tab stops")
                    break
                }
                previousTab = tab
            }
        }
        require(focusedArrows == [previous, next] && state.rangeWrites == 0,
                "Tab must reach Previous then Next without writing the selection")
        key(49, " ", in: window)
    }

    private static func key(_ code: UInt16, _ characters: String, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { fail("Could not make AppKit key event") }
            NSApp.sendEvent(event)
        }
    }

    private static func click(_ frame: CGRect, in window: NSWindow) {
        let point = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else {
                fail("Could not make AppKit pointer event")
            }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func frame(_ name: String, role: NSAccessibility.Role? = nil, in window: NSWindow) -> CGRect {
        let matches = frames(name, role: role, in: window)
        guard matches.count == 1, let match = matches.first else { fail("Expected one visible \(name), found \(matches)") }
        return match
    }

    private static func frames(_ name: String, role: NSAccessibility.Role? = nil, in window: NSWindow) -> [CGRect] {
        var pending: [NSObject] = [window]
        var seen: [ObjectIdentifier: NSObject] = [:]
        var matches: [CGRect] = []
        while let object = pending.popLast(), seen.count < 800 {
            let id = ObjectIdentifier(object)
            guard seen[id] == nil else { continue }
            seen[id] = object
            let node = object as? NSAccessibilityProtocol
            let roleName = node?.accessibilityRole()?.rawValue ?? attribute("AXRole", of: object) as? String
            var frame = node?.accessibilityFrame() ?? .zero
            if frame.isEmpty, let point = attribute("AXPosition", of: object) as? NSValue,
               let size = attribute("AXSize", of: object) as? NSValue {
                frame = NSRect(origin: point.pointValue, size: size.sizeValue)
            }
            if (role == nil || role?.rawValue == roleName), names(object).contains(name), !frame.isEmpty {
                matches.append(frame)
            }
            let children = accessibilityObject("accessibilityChildren", of: object) as? [NSObject]
                ?? attribute("AXChildren", of: object) as? [NSObject] ?? []
            pending.append(contentsOf: children)
        }
        return matches
    }

    private static func names(_ object: NSObject) -> [String] {
        [("accessibilityLabel", "AXLabel"), ("accessibilityTitle", "AXTitle"), ("accessibilityValue", "AXValue")].compactMap { getter, ax in
            accessibilityObject(getter, of: object) as? String ?? attribute(ax, of: object) as? String
        }
    }

    private static func accessibilityObject(_ getter: String, of object: NSObject) -> Any? {
        let selector = NSSelectorFromString(getter)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private static func attribute(_ name: String, of object: NSObject) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: name)?.takeUnretainedValue()
    }

    private static func wait(_ message: String, until predicate: @MainActor () -> Bool) async {
        for _ in 0..<35 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(60))
        }
        fail(message)
    }

    private static func require(_ success: Bool, _ message: String) {
        if !success { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
