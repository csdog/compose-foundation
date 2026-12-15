import Foundation

public enum CalendarCaptionLayout: Sendable {
    case label
    case dropdown
    case dropdownMonths
    case dropdownYears

    var selectsMonth: Bool { self == .dropdown || self == .dropdownMonths }
    var selectsYear: Bool { self == .dropdown || self == .dropdownYears }
}

enum CalendarMonthLayout {
    static func trailingFirstRowOffset(in frames: [Int: CGRect]) -> Int? {
        guard let first = frames[0], !first.isEmpty else { return nil }
        // Full month frames share a vertical span even when their day grids have different heights.
        // Offsets are in logical order, so the largest offset trails in either layout direction.
        return frames.keys.filter { offset in
            guard let frame = frames[offset], !frame.isEmpty else { return false }
            return frame.minY < first.maxY && first.minY < frame.maxY
        }.max()
    }
}

struct FoundationCalendarNavigation {
    enum FocusMove {
        case offset(Calendar.Component, Int)
        case weekEdge(last: Bool)
    }

    let calendar: Calendar
    let bounds: ClosedRange<Date>?
    let numberOfMonths: Int

    private var firstAllowedMonth: Date? { bounds.map { monthStart($0.lowerBound) } }
    private var lastAllowedMonth: Date? { bounds.map { monthStart($0.upperBound) } }

    func anchor(for date: Date) -> Date {
        var month = monthStart(date)
        if let last = lastAllowedMonth {
            let lastStart = addingMonths(1 - numberOfMonths, to: last) ?? last
            month = min(month, lastStart)
        }
        if let first = firstAllowedMonth { month = max(month, first) }
        return month
    }

    func visibleMonths(from date: Date) -> [Date] {
        var months = [anchor(for: date)]
        while months.count < numberOfMonths, let last = months.last,
              let next = addingMonths(1, to: last), next > last {
            if let limit = lastAllowedMonth, next > limit { break }
            months.append(next)
        }
        return months
    }

    func gridDays(in month: Date, includesOutsideDays: Bool) -> [Date?] {
        let first = monthStart(month)
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        guard let count = calendar.range(of: .day, in: .month, for: first)?.count else { return [] }
        let slots = leading + count
        let gridCount = includesOutsideDays ? ((slots + 6) / 7) * 7 : slots
        return (0..<gridCount).map { index in
            let offset = index - leading
            if !includesOutsideDays && offset < 0 { return nil }
            return calendar.date(byAdding: .day, value: offset, to: first)
        }
    }

    func step(from date: Date, by offset: Int) -> Date? {
        let current = anchor(for: date)
        guard let candidate = addingMonths(offset, to: current) else { return nil }
        let destination = anchor(for: candidate)
        return destination == current ? nil : destination
    }

    func anchor(showing month: Date, at offset: Int) -> Date {
        anchor(for: addingMonths(-offset, to: month) ?? month)
    }

    func focusDestination(from date: Date, move: FocusMove) -> Date? {
        let target: Date?
        switch move {
        case let .offset(component, count):
            target = calendar.date(byAdding: component, value: count, to: date)
        case let .weekEdge(last):
            let weekday = calendar.component(.weekday, from: date)
            let index = (weekday - calendar.firstWeekday + 7) % 7
            target = calendar.date(byAdding: .day, value: last ? 6 - index : -index, to: date)
        }
        guard let target else { return nil }
        var destination = calendar.startOfDay(for: target)
        if let bounds {
            destination = min(max(destination, calendar.startOfDay(for: bounds.lowerBound)),
                              calendar.startOfDay(for: bounds.upperBound))
        }
        return calendar.isDate(destination, inSameDayAs: date) ? nil : destination
    }

    func focusEntry(in months: [Date], selected: Date?, today: Date) -> Date? {
        guard let first = months.first, let last = months.last,
              let end = calendar.dateInterval(of: .month, for: last)?.end else { return nil }
        let earliest = max(first, bounds.map { calendar.startOfDay(for: $0.lowerBound) } ?? first)
        let latest = bounds.map { calendar.startOfDay(for: $0.upperBound) }
        for date in [selected, today, earliest].compactMap({ $0 }) {
            let day = calendar.startOfDay(for: date)
            if day >= earliest && day < end && latest.map({ day <= $0 }) != false { return day }
        }
        return nil
    }

    func anchor(containing date: Date, from visibleDate: Date) -> Date {
        let months = visibleMonths(from: visibleDate)
        let month = monthStart(date)
        if months.contains(month) { return anchor(for: visibleDate) }
        let offset = months.first.map { month < $0 } == true ? 0 : max(0, months.count - 1)
        return anchor(showing: month, at: offset)
    }

    private func monthLimits(at captionOffset: Int?) -> (first: Date?, last: Date?) {
        guard let captionOffset, let first = firstAllowedMonth, let last = lastAllowedMonth else {
            return (firstAllowedMonth, lastAllowedMonth)
        }
        // A caption can only display months reached from an allowed leading month plus its offset.
        let firstCaption = addingMonths(captionOffset, to: first) ?? first
        let lastCaption = addingMonths(captionOffset, to: anchor(for: last)) ?? last
        return (firstCaption, min(lastCaption, last))
    }

    func months(inYearOf date: Date, at captionOffset: Int? = nil) -> [Date] {
        let (first, last) = monthLimits(at: captionOffset)
        guard let year = calendar.dateInterval(of: .year, for: date) else { return [monthStart(date)] }
        var months: [Date] = []
        var month = monthStart(year.start)
        while month < year.end {
            if first.map({ month >= $0 }) != false,
               last.map({ month <= $0 }) != false {
                months.append(month)
            }
            guard let next = addingMonths(1, to: month), next > month else { break }
            month = next
        }
        return months
    }

    func yearOptions(including date: Date, at captionOffset: Int? = nil, today: Date = Date()) -> [Date] {
        let limits = monthLimits(at: captionOffset)
        let first = (captionOffset == nil ? bounds?.lowerBound : limits.first) ?? min(
            date, calendar.date(byAdding: .year, value: -100, to: today) ?? today
        )
        let last = (captionOffset == nil ? bounds?.upperBound : limits.last) ?? max(date, today)
        let firstYear = calendar.dateInterval(of: .year, for: first)
        let lastYear = calendar.dateInterval(of: .year, for: last)
        guard var year = firstYear, let end = lastYear?.end else { return [date] }
        var years: [Date] = []
        while year.start < end {
            years.append(year.start)
            guard let next = calendar.dateInterval(of: .year, for: year.end),
                  next.start > year.start else { break }
            year = next
        }
        return years
    }

    func month(inYearOf year: Date, matching date: Date, at captionOffset: Int? = nil) -> Date? {
        let target = calendar.dateComponents([.month], from: date)
        let months = months(inYearOf: year, at: captionOffset)
        return months.first { calendar.dateComponents([.month], from: $0) == target }
            ?? months.min {
                abs(calendar.component(.month, from: $0) - (target.month ?? 1))
                    < abs(calendar.component(.month, from: $1) - (target.month ?? 1))
            }
    }

    private func monthStart(_ date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private func addingMonths(_ offset: Int, to date: Date) -> Date? {
        calendar.date(byAdding: .month, value: offset, to: date).map(monthStart)
    }
}
