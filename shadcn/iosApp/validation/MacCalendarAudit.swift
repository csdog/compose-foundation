import AppKit
import SwiftUI

private func calendarAuditWidth(monthCount: Int) -> CGFloat {
    monthCount == 2 ? 672 : 324
}

@MainActor
private final class CalendarAuditState: ObservableObject {
    @Published var selection: Date? = CalendarAuditState.date(11, 27)
    @Published var enabled = true
    var afterFocused = false
    var afterActivations = 0
    var renderedEnabled: Bool?
    var rejectsSelection = false
    var rejectedWrites: [Date?] = []

    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 1
        return value
    }()

    static func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }
}

private struct CalendarEnablementWitness: View {
    @Environment(\.isEnabled) private var isEnabled
    let state: CalendarAuditState

    var body: some View {
        Color.clear
            .onChange(of: isEnabled, initial: true) { _, enabled in
                state.renderedEnabled = enabled
                print("CALENDAR fixture environment enabled=\(enabled)")
            }
    }
}

private struct CalendarAuditFixture: View {
    @ObservedObject var state: CalendarAuditState
    @FocusState private var afterFocused: Bool
    let rightToLeft: Bool
    let keyboard: Bool
    let monthCount: Int
    let bounded: Bool
    let controlled: Bool
    let outsideDay: Bool

    private var selection: Binding<Date?> {
        guard controlled else { return $state.selection }
        return Binding(get: { state.selection }, set: { value in
            if state.rejectsSelection {
                state.rejectedWrites.append(value)
            } else {
                state.selection = value
            }
        })
    }

    var body: some View {
        let lowerBound = outsideDay ? CalendarAuditState.date(12, 1) : CalendarAuditState.date(11, 4)
        VStack(spacing: 0) {
            Shadcn.Calendar(selection: selection,
                            in: bounded ? lowerBound...CalendarAuditState.date(12, 15) : nil,
                            numberOfMonths: monthCount)
                .frame(width: calendarAuditWidth(monthCount: monthCount))
                .background(CalendarEnablementWitness(state: state))
                .disabled(!state.enabled)
            if keyboard {
                Text("After calendar")
                    .focusable()
                    .focused($afterFocused)
                    .onChange(of: afterFocused) { _, focused in state.afterFocused = focused }
                    .onKeyPress(.return) {
                        state.afterActivations += 1
                        return .handled
                    }
            }
            Spacer(minLength: 0)
        }
        .frame(width: calendarAuditWidth(monthCount: monthCount) + 36, height: 390)
        .environment(\.calendar, CalendarAuditState.calendar)
        .environment(\.locale, Locale(identifier: rightToLeft ? "ar_SA" : "en_US"))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
enum MacCalendarAudit {
    static func main() {
        let app = NSApplication.shared
        let state = CalendarAuditState()
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let keyboard = CommandLine.arguments.contains("--keyboard")
        let externalSelectionOnly = CommandLine.arguments.contains("--external-selection")
        let rapidActivationOnly = CommandLine.arguments.contains("--rapid-activation")
        let rapidExitOnly = CommandLine.arguments.contains("--rapid-exit")
        let rejectSelection = CommandLine.arguments.contains("--reject-selection")
        let outsideDay = CommandLine.arguments.contains("--outside-day")
        let monthCount = CommandLine.arguments.contains("--two-months") ? 2 : 1
        let bounded = !CommandLine.arguments.contains("--unbounded")
        require(keyboard || monthCount == 1, "The two-month audit requires --keyboard")
        require(!externalSelectionOnly || (keyboard && monthCount == 1), "The external selection audit requires one month and --keyboard")
        require(!outsideDay || !keyboard, "The outside-day audit uses pointer input")
        if outsideDay {
            state.selection = CalendarAuditState.date(12, 1)
        } else if keyboard {
            state.selection = CalendarAuditState.date(11, externalSelectionOnly ? 29 : 30)
        }
        app.setActivationPolicy(.regular)
        let windowWidth = calendarAuditWidth(monthCount: monthCount) + 36
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: 390),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: CalendarAuditFixture(state: state, rightToLeft: rightToLeft,
                                                                         keyboard: keyboard, monthCount: monthCount,
                                                                         bounded: bounded, controlled: rejectSelection,
                                                                         outsideDay: outsideDay))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")

            if keyboard {
                await verifyKeyboard(state: state, window: window, rightToLeft: rightToLeft,
                                     externalSelectionOnly: externalSelectionOnly, rapidActivationOnly: rapidActivationOnly,
                                     rapidExitOnly: rapidExitOnly, rejectSelection: rejectSelection)
                if monthCount == 2 {
                    print("PASS: \(rightToLeft ? "RTL" : "LTR") two-month Calendar keyboard crosses between dates without changing selection until activation")
                }
                exit(0)
            }

            @MainActor func clickDateOrArrow(x: CGFloat, y: CGFloat) async {
                let position = rightToLeft ? window.contentLayoutRect.width - x : x
                await click(x: position, y: y, in: window)
            }

            let direction = rightToLeft ? "RTL" : "LTR"
            if outsideDay {
                // December 2026 starts on Tuesday. Monday, November 30, is in the leading row.
                await clickDateOrArrow(x: 92, y: 284)
                let expected = bounded ? CalendarAuditState.date(12, 1) : CalendarAuditState.date(11, 30)
                require(state.selection == expected, "The leading outside date must obey the selection bounds")
                await clickDateOrArrow(x: 180, y: 284)
                require(state.selection == CalendarAuditState.date(12, 2), "The December grid must still accept an in-month click")
                let behavior = bounded ? "rejects an out-of-bounds outside day" : "selects an enabled outside day"
                print("PASS: \(direction) Calendar \(behavior)")
                exit(0)
            }

            await clickDateOrArrow(x: 48, y: 284)
            require(state.selection == CalendarAuditState.date(11, 27), "A disabled day must not change the binding")
            await clickDateOrArrow(x: 180, y: 284)
            require(state.selection == CalendarAuditState.date(11, 4), "An enabled day updates the binding")
            await clickDateOrArrow(x: 312, y: 360)
            await clickDateOrArrow(x: 136, y: 284)
            require(state.selection == CalendarAuditState.date(12, 1), "Next month exposes its selectable dates")
            await clickDateOrArrow(x: 312, y: 360)
            await clickDateOrArrow(x: 180, y: 284)
            require(state.selection == CalendarAuditState.date(12, 2), "Paging stops at the upper bound")
            print("PASS: \(direction) Calendar rejects disabled days, accepts selection, and stops at the month boundary")
            exit(0)
        }
        app.run()
    }

    private static func verifyKeyboard(
        state: CalendarAuditState, window: NSWindow, rightToLeft: Bool, externalSelectionOnly: Bool,
        rapidActivationOnly: Bool, rapidExitOnly: Bool, rejectSelection: Bool
    ) async {
        let forward: (UInt16, String) = rightToLeft ? (123, "\u{F702}") : (124, "\u{F703}")
        let backward: (UInt16, String) = rightToLeft ? (124, "\u{F703}") : (123, "\u{F702}")
        let enter: (UInt16, String) = (36, "\r")
        let space: (UInt16, String) = (49, " ")
        func send(_ key: (UInt16, String), modifiers: NSEvent.ModifierFlags = [], settle: Bool = true) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key.1, charactersIgnoringModifiers: key.1, isARepeat: false, keyCode: key.0
                ) { NSApp.sendEvent(event) }
            }
            if settle { try? await Task.sleep(for: .milliseconds(180)) }
        }
        func expect(_ month: Int, _ day: Int, _ scenario: String) {
            require(state.selection == CalendarAuditState.date(month, day),
                    "\(scenario): wanted \(month)/\(day), got \(String(describing: state.selection))")
        }

        if rejectSelection {
            state.rejectsSelection = true
            await send(forward, settle: false)
            await send(enter)
            expect(11, 30, "The caller may reject keyboard selection")
            require(state.rejectedWrites == [CalendarAuditState.date(12, 1)],
                    "Expected exactly one attempt to select December 1, got \(state.rejectedWrites)")
            await send((48, "\t"))
            require(state.afterFocused, "Tab must reach the outside control after a rejected selection")
            state.selection = CalendarAuditState.date(11, 12)
            try? await Task.sleep(for: .milliseconds(180))
            state.selection = CalendarAuditState.date(12, 1)
            try? await Task.sleep(for: .milliseconds(180))
            require(state.afterFocused, "External selection must preserve outside focus")
            state.rejectsSelection = false
            await send((48, "\u{19}"), modifiers: .shift)
            require(!state.afterFocused, "Shift-Tab must return from the outside control")
            await send(forward)
            await send(enter)
            expect(12, 2, "External selection must move the viewport even if it matches a rejected date")
            print("PASS: \(rightToLeft ? "RTL" : "LTR") a rejected Calendar selection does not block a later external month update")
            return
        }

        if rapidActivationOnly {
            await send(forward, settle: false)
            expect(11, 30, "Rapid navigation must not commit the date")
            await send(enter)
            expect(12, 1, "Immediate Return must commit the date requested by the arrow")
            await send((125, "\u{F701}"), settle: false)
            expect(12, 1, "Rapid week navigation must not commit the date")
            await send(space)
            expect(12, 8, "Immediate Space must commit the date requested by Down")
            print("PASS: \(rightToLeft ? "RTL" : "LTR") immediate Calendar activation commits the newly requested date")
            return
        }

        if externalSelectionOnly || rapidExitOnly {
            await send(forward, settle: !rapidExitOnly)
            if rapidExitOnly {
                expect(11, 30, "The pending keyboard move must not write the selection")
            } else {
                expect(11, 29, "Moving within one month must leave selection unchanged")
                await send(enter)
                expect(11, 30, "Return must commit the roving date before leaving")
            }
            await send((48, "\t"))
            require(state.afterFocused, "Tab must move focus outside the calendar")

            let hiddenMonthDate = rapidExitOnly ? CalendarAuditState.date(11, 12) : CalendarAuditState.date(12, 4)
            let revealedMonthDate = rapidExitOnly ? CalendarAuditState.date(12, 4) : CalendarAuditState.date(11, 12)
            state.selection = hiddenMonthDate
            try? await Task.sleep(for: .milliseconds(180))
            require(state.afterFocused, "Hiding the requested month must preserve external focus")
            state.selection = revealedMonthDate
            try? await Task.sleep(for: .milliseconds(180))
            require(state.afterFocused, "Making the previous cursor visible again must preserve external focus")
            await send(enter)
            require(state.afterActivations == 1, "Return must reach the outside focus target")
            require(state.selection == revealedMonthDate, "Outside Return must preserve the externally set date")
            let result = rapidExitOnly ? "Tab cancels an uncompleted Calendar focus handoff"
                                       : "external Calendar month changes preserve outside keyboard focus"
            print("PASS: \(rightToLeft ? "RTL" : "LTR") \(result)")
            return
        }

        await send(forward)
        expect(11, 30, "Focus must not write the binding")
        await send(enter)
        expect(12, 1, "Forward should cross the month boundary and Return should commit")
        await send((125, "\u{F701}"))
        await send(space)
        expect(12, 8, "Down should move one week and Space should commit")
        await send((119, "\u{F72B}"))
        await send(enter)
        expect(12, 12, "End moves to the end of the week")
        await send((115, "\u{F729}"))
        await send(enter)
        expect(12, 6, "Home moves to the beginning of the week")
        await send((116, "\u{F72C}"))
        await send(enter)
        expect(11, 6, "Page Up moves one month")
        await send(forward, modifiers: .shift)
        await send(enter)
        expect(12, 6, "Shift plus forward moves one month")
        await send(backward, modifiers: .shift)
        await send((126, "\u{F700}"))
        await send(backward)
        await send(enter)
        expect(11, 4, "Navigation stops on the first selectable date")
        await send((48, "\t"))
        require(state.afterFocused, "Tab should leave the date grid for the next focus target")
        await send((48, "\u{19}"), modifiers: .shift)
        state.enabled = false
        let deadline = ContinuousClock.now + .seconds(3)
        while state.renderedEnabled != false, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        require(state.renderedEnabled == false, "The native fixture did not observe the disabled calendar")
        await send(forward)
        await send(enter)
        expect(11, 4, "A disabled grid ignores navigation and activation")
        print("PASS: \(rightToLeft ? "RTL" : "LTR") Calendar keyboard moves focus independently from selection")
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(140))
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
