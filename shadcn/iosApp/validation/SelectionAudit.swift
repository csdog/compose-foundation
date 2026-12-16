import Foundation
import SwiftUI

@main @MainActor
enum SelectionAudit {
    private struct Failure: Error {
        let message: String
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message: message) }
    }

    static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try require(TimeZone(identifier: "America/New_York"))
        calendar.firstWeekday = 1
        // March 8 crosses the spring daylight-saving transition in this zone.
        let first = try date(6, calendar: calendar)
        let middle = try date(8, calendar: calendar)
        let last = try date(10, calendar: calendar)
        let laterOnMiddle = middle.addingTimeInterval(12 * 3600)
        let outside = try date(11, calendar: calendar)
        let bounds = first...last

        var selectedRange: CalendarRange?
        let range = FoundationCalendarBinding.range(Binding(get: { selectedRange }, set: { selectedRange = $0 }))
        func selectRange(_ date: Date) {
            range.write(range.value.selecting(date, calendar: calendar, bounds: bounds))
        }
        selectRange(last)
        try expect(selectedRange == CalendarRange(start: last), "First click anchors the range")
        selectRange(outside)
        try expect(selectedRange?.end == nil, "A disabled day cannot complete the range")
        selectRange(first)
        try expect(selectedRange == CalendarRange(start: first, end: last), "Reverse selection is sorted")
        try expect(range.value.presentation(of: first, calendar: calendar) == .rangeStart, "Start has endpoint styling")
        try expect(range.value.presentation(of: middle, calendar: calendar) == .rangeInterior, "Interior is highlighted across DST")
        try expect(range.value.presentation(of: last, calendar: calendar) == .rangeEnd, "End has endpoint styling")
        try expect(range.value.presentation(of: outside, calendar: calendar) == .ordinary, "Outside days are not highlighted")
        let march = try monthDate(2026, 3, calendar: calendar)
        let grid = FoundationCalendarNavigation(calendar: calendar, bounds: nil, numberOfMonths: 1)
        let marchDays = grid.gridDays(in: march, includesOutsideDays: true)
        let firstIndex = try require(marchDays.firstIndex(of: first))
        let middleIndex = try require(marchDays.firstIndex(of: middle))
        let lastIndex = try require(marchDays.firstIndex(of: last))
        try expect(range.value.endpointConnection(for: .rangeStart, at: firstIndex, in: marchDays, calendar: calendar) == .next,
                   "A range start connects to the following date in its week")
        try expect(range.value.endpointConnection(for: .rangeEnd, at: lastIndex, in: marchDays, calendar: calendar) == .previous,
                   "A range end connects to the previous date in its week")
        let sundayEnd = FoundationCalendarSelection.range(.init(start: first, end: middle))
        try expect(sundayEnd.endpointConnection(for: .rangeEnd, at: middleIndex, in: marchDays, calendar: calendar) == nil,
                   "A Sunday endpoint does not connect across week rows")
        selectRange(laterOnMiddle)
        try expect(selectedRange == CalendarRange(start: middle), "A completed range starts over on the next click")
        try expect(range.value.endpointConnection(for: .rangeStart, at: middleIndex, in: marchDays, calendar: calendar) == nil,
                   "An unfinished range has no connection")
        selectRange(middle)
        try expect(range.value.presentation(of: middle, calendar: calendar) == .singleDayRange, "Same-day range is complete")

        let march31 = try date(31, calendar: calendar)
        let april1 = try monthDate(2026, 4, calendar: calendar)
        let april2 = try require(calendar.date(byAdding: .day, value: 1, to: april1))
        let march31Index = try require(marchDays.firstIndex(of: march31))
        let acrossMonths = FoundationCalendarSelection.range(.init(start: march31, end: april2))
        try expect(acrossMonths.endpointConnection(for: .rangeStart, at: march31Index, in: marchDays, calendar: calendar) == .next,
                   "The March endpoint connects to its visible April neighbor")
        let aprilDays = grid.gridDays(in: april1, includesOutsideDays: true)
        let april1Index = try require(aprilDays.firstIndex(of: april1))
        let adjacentEndpoints = FoundationCalendarSelection.range(.init(start: march31, end: april1))
        try expect(adjacentEndpoints.endpointConnection(for: .rangeEnd, at: april1Index, in: aprilDays, calendar: calendar) == .previous,
                   "The April endpoint connects to the visible March endpoint")
        let aprilWithoutOutsideDays = grid.gridDays(in: april1, includesOutsideDays: false)
        let unpaddedApril1Index = try require(aprilWithoutOutsideDays.firstIndex(of: april1))
        try expect(adjacentEndpoints.endpointConnection(
            for: .rangeEnd, at: unpaddedApril1Index, in: aprilWithoutOutsideDays, calendar: calendar
        ) == nil, "Endpoints do not connect to placeholders")

        let multiple = FoundationCalendarSelection.multiple([first, laterOnMiddle])
        try expect(multiple.selecting(middle, calendar: calendar, bounds: bounds) == .multiple([first]), "Multiple selection removes by day")
        try expect(multiple.selecting(last, calendar: calendar, bounds: bounds) == .multiple([first, laterOnMiddle, last]), "Multiple selection preserves unrelated dates")
        try expect(multiple.selecting(outside, calendar: calendar, bounds: bounds) == multiple, "Multiple selection enforces bounds")

        let single = FoundationCalendarSelection.single(first)
        try expect(single.selecting(laterOnMiddle, calendar: calendar, bounds: bounds) == .single(middle), "Single selection writes the new day")
        try expect(single.selecting(outside, calendar: calendar, bounds: bounds) == single, "Single selection enforces bounds")

        let january = try monthDate(2025, 1, calendar: calendar)
        let february = try monthDate(2025, 2, calendar: calendar)
        let december = try monthDate(2025, 12, calendar: calendar)
        let januaryNextYear = try monthDate(2026, 1, calendar: calendar)
        let marchNextYear = try monthDate(2026, 3, calendar: calendar)
        let februaryNextYear = try monthDate(2026, 2, calendar: calendar)
        let navigation = FoundationCalendarNavigation(
            calendar: calendar, bounds: january...marchNextYear, numberOfMonths: 2
        )
        try expect(navigation.visibleMonths(from: january) == [january, february], "Shows consecutive months")
        try expect(navigation.visibleMonths(from: december) == [december, januaryNextYear], "Window crosses year boundary")
        try expect(navigation.visibleMonths(from: marchNextYear) == [februaryNextYear, marchNextYear], "Upper bound keeps the window filled")
        try expect(navigation.step(from: january, by: -1) == nil, "Previous stops at lower bound")
        try expect(navigation.step(from: marchNextYear, by: 1) == nil, "Next stops at upper bound")
        try expect(navigation.anchor(showing: januaryNextYear, at: 1) == december, "Second caption preserves its month offset")
        try expect(navigation.yearOptions(including: december) == [january, januaryNextYear], "Years include both boundaries")
        try expect(navigation.month(inYearOf: januaryNextYear, matching: december) == marchNextYear, "Year change finds the nearest eligible month")
        let short = FoundationCalendarNavigation(calendar: calendar, bounds: january...february, numberOfMonths: 3)
        try expect(short.visibleMonths(from: february) == [january, february], "Short bounds trim the window")

        let tallMonth = CGRect(x: 0, y: 0, width: 308, height: 340)
        let shortMonth = CGRect(x: 324, y: 24, width: 308, height: 288)
        let secondRow = CGRect(x: 0, y: 356, width: 308, height: 316)
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: [0: tallMonth]) == 0,
                   "A single measured month owns both navigation slots")
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: [0: tallMonth, 1: secondRow]) == 0,
                   "A stacked viewport keeps Next in the first header")
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: [0: tallMonth, 1: shortMonth]) == 1,
                   "A horizontal viewport keeps Next beside the trailing caption")
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: [0: tallMonth, 1: shortMonth, 2: secondRow]) == 1,
                   "Uneven month heights and a partial final row keep Next at the trailing first-row month")
        let rtlFrames = [0: tallMonth.offsetBy(dx: 324, dy: 0), 1: shortMonth.offsetBy(dx: -324, dy: 0), 2: secondRow]
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: rtlFrames) == 1,
                   "Logical trailing remains on the same month when the measured row is mirrored")
        try expect(CalendarMonthLayout.trailingFirstRowOffset(in: [2: secondRow]) == nil,
                   "A lazily hidden first row provides no new placement")

        let partialStart = try require(calendar.date(byAdding: .day, value: 14, to: januaryNextYear))
        let partialEnd = try require(calendar.date(byAdding: .day, value: 13, to: marchNextYear))
        let captions = FoundationCalendarNavigation(calendar: calendar, bounds: partialStart...partialEnd, numberOfMonths: 2)
        try expect(captions.months(inYearOf: januaryNextYear, at: 0) == [januaryNextYear, februaryNextYear],
                   "The first caption cannot offer a month that would appear only in the second column")
        try expect(captions.months(inYearOf: februaryNextYear, at: 1) == [februaryNextYear, marchNextYear],
                   "The second caption cannot offer a month that would appear only in the first column")
        try expect(captions.visibleMonths(from: captions.anchor(showing: marchNextYear, at: 1)) == [februaryNextYear, marchNextYear],
                   "A valid second-caption choice keeps its offset even at the last partial month")
        try expect(short.months(inYearOf: january, at: 0) == [january] &&
                   short.months(inYearOf: february, at: 1) == [february],
                   "When the bounds contain fewer months than requested, each existing caption has a reachable value")

        let partialYearStart = try require(calendar.date(byAdding: .day, value: 18, to: december))
        let partialYearEnd = try require(calendar.date(byAdding: .day, value: 10, to: februaryNextYear))
        let years = FoundationCalendarNavigation(calendar: calendar, bounds: partialYearStart...partialYearEnd, numberOfMonths: 2)
        try expect(years.yearOptions(including: januaryNextYear, at: 1) == [januaryNextYear],
                   "The second caption cannot offer the lower year if it never appears in that slot")
        try expect(years.month(inYearOf: january, matching: januaryNextYear, at: 1) == nil,
                   "An unreachable year cannot resolve to a no-op month in this caption")
        try expect(years.yearOptions(including: december, at: 0) == [january, januaryNextYear],
                   "Both years remain reachable in the first caption")
        try expect(years.month(inYearOf: januaryNextYear, matching: december, at: 0) == januaryNextYear,
                   "Year changes match the nearest month reachable in the current caption")

        let focus = FoundationCalendarNavigation(calendar: calendar, bounds: bounds, numberOfMonths: 1)
        try expect(focus.focusDestination(from: first, move: .offset(.day, -1)) == nil,
                   "The lower bound stops backward focus")
        try expect(focus.focusDestination(from: first, move: .offset(.weekOfYear, 1)) == last,
                   "A week move stops at the last selectable date")
        try expect(focus.focusDestination(from: last, move: .weekEdge(last: false)) == middle,
                   "Home respects the configured week and local midnight across daylight saving")
        try expect(focus.focusEntry(in: focus.visibleMonths(from: first), selected: laterOnMiddle, today: first) == middle,
                   "The selected day takes priority over today on keyboard entry")
        try expect(focus.focusEntry(in: focus.visibleMonths(from: first), selected: outside, today: outside) == first,
                   "Entry falls back to the first enabled date")
        try expect(navigation.anchor(containing: february, from: january) == january,
                   "Moving focus to an already visible month preserves the window")
        try expect(navigation.anchor(containing: marchNextYear, from: december) == februaryNextYear,
                   "Moving beyond a two-month window exposes the destination at its trailing edge")

        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2
        let mondayGrid = FoundationCalendarNavigation(calendar: mondayCalendar, bounds: nil, numberOfMonths: 1)
        let november = try monthDate(2026, 11, calendar: calendar)
        let october26 = try require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 26)))
        let december6 = try require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 6)))
        let padded = mondayGrid.gridDays(in: november, includesOutsideDays: true)
        let legacy = mondayGrid.gridDays(in: november, includesOutsideDays: false)
        try expect(padded.count == 42 && padded[0] == october26 && padded[41] == december6,
                   "Outside dates complete the first and last weeks")
        try expect(legacy.count == 36 && legacy.prefix(6).allSatisfy { $0 == nil },
                   "The original grid preserves leading placeholders")

        try expect(CheckboxState.mixed.activated == .checked, "Mixed activation checks")
        try expect(CheckboxState.checked.activated == .unchecked, "Checked activation clears")
        try expect(CheckboxState.unchecked.activated == .checked, "Unchecked activation checks")
        print("PASS Calendar selection, month navigation, and Checkbox three-state transitions")
    }

    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw Failure(message: "Could not build calendar fixture") }
        return value
    }

    private static func date(_ day: Int, calendar: Calendar) throws -> Date {
        try require(calendar.date(from: DateComponents(year: 2026, month: 3, day: day)))
    }

    private static func monthDate(_ year: Int, _ month: Int, calendar: Calendar) throws -> Date {
        try require(calendar.date(from: DateComponents(year: year, month: month, day: 1)))
    }
}
