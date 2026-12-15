import SwiftUI
#if os(macOS)
import AppKit
#endif

public extension Shadcn {
    struct Calendar: View {
        @Environment(\.calendar) private var calendar
        @Environment(\.locale) private var locale
        @Environment(\.layoutDirection) private var layoutDirection
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @ScaledMetric(relativeTo: .subheadline) private var cellTextSize: CGFloat = 14
        @ScaledMetric(relativeTo: .caption) private var weekdayTextSize: CGFloat = 12
        @State private var visibleDate: Date
        @State private var selectionWrite: SelectionWrite?
        @State private var keyboardFocusRevision: UInt = 0
        @State private var nextMonthPosition: CGPoint?

        private struct SelectionWrite {
            let id = UUID()
            let value: FoundationCalendarSelection
        }

        private let selection: FoundationCalendarBinding
        private let bounds: ClosedRange<Date>?
        private let numberOfMonths: Int
        private let captionLayout: CalendarCaptionLayout
        private let referenceDate: Date?

        public init(selection: Binding<Date?>, in bounds: ClosedRange<Date>? = nil) {
            self.init(selection: selection, in: bounds, numberOfMonths: 1)
        }

        public init(
            selection: Binding<Date?>, in bounds: ClosedRange<Date>? = nil,
            numberOfMonths: Int = 1, captionLayout: CalendarCaptionLayout = .label
        ) {
            self.init(selection: .single(selection), bounds: bounds, numberOfMonths: numberOfMonths, captionLayout: captionLayout)
        }

        /// The first activation sets the start; the second completes the inclusive range.
        public init(range: Binding<CalendarRange?>, in bounds: ClosedRange<Date>? = nil) {
            self.init(range: range, in: bounds, numberOfMonths: 1)
        }

        public init(
            range: Binding<CalendarRange?>, in bounds: ClosedRange<Date>? = nil,
            numberOfMonths: Int = 1, captionLayout: CalendarCaptionLayout = .label
        ) {
            self.init(selection: .range(range), bounds: bounds, numberOfMonths: numberOfMonths, captionLayout: captionLayout)
        }

        /// Opens at `initialMonth` while retaining the bound selection.
        public init(
            range: Binding<CalendarRange?>, initialMonth: Date, in bounds: ClosedRange<Date>? = nil,
            numberOfMonths: Int = 1, captionLayout: CalendarCaptionLayout = .label
        ) {
            self.init(selection: .range(range), bounds: bounds, numberOfMonths: numberOfMonths,
                      captionLayout: captionLayout, initialMonth: initialMonth)
        }

        /// Activating an already selected day removes it from the selection.
        public init(selectedDates: Binding<Set<Date>>, in bounds: ClosedRange<Date>? = nil) {
            self.init(selectedDates: selectedDates, in: bounds, numberOfMonths: 1)
        }

        public init(
            selectedDates: Binding<Set<Date>>, in bounds: ClosedRange<Date>? = nil,
            numberOfMonths: Int = 1, captionLayout: CalendarCaptionLayout = .label
        ) {
            self.init(selection: .multiple(selectedDates), bounds: bounds, numberOfMonths: numberOfMonths, captionLayout: captionLayout)
        }

        init(selection: Binding<Date?>, captionLayout: CalendarCaptionLayout, referenceDate: Date) {
            self.init(selection: .single(selection), bounds: nil, numberOfMonths: 1,
                      captionLayout: captionLayout, referenceDate: referenceDate)
        }

        private init(
            selection: FoundationCalendarBinding, bounds: ClosedRange<Date>?,
            numberOfMonths: Int, captionLayout: CalendarCaptionLayout,
            initialMonth: Date? = nil, referenceDate: Date? = nil
        ) {
            self.selection = selection
            self._visibleDate = State(initialValue: initialMonth ?? selection.value.navigationDate ?? referenceDate ?? Date())
            self.bounds = bounds
            self.numberOfMonths = max(1, numberOfMonths)
            self.captionLayout = captionLayout
            self.referenceDate = referenceDate
        }

        public var body: some View {
            let palette = theme.palette(for: colorScheme)
            let months = navigation.visibleMonths(from: visibleDate)
            let selected = selection.value
            let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)

            Group {
                if #available(iOS 17, macOS 14, *) {
                    let entry = navigation.focusEntry(in: months, selected: selected.navigationDate,
                                                      today: referenceDate ?? Date())
                    FoundationCalendarKeyboardGrid(entry: entry, revision: { keyboardFocusRevision }, acceptsFocus: { date in
                        months.contains { calendar.isDate($0, equalTo: date, toGranularity: .month) }
                            && FoundationCalendarSelection.isSelectable(date, calendar: calendar, bounds: bounds)
                    }) { focus, tabStop, requestFocus, keyboardDate, cancelFocus in
                        monthGrid(months, selection: selected, palette: palette) { date, enabled in
                            FoundationCalendarKeyboardDay(date: date, enabled: enabled, focus: focus,
                                                          isTabStop: date == tabStop,
                                                          ring: isNova ? palette.ring : nil, ringSize: dayHighlightSize,
                                                          cornerRadius: max(0, theme.cornerRadius - 2),
                                                          keyboardDate: keyboardDate, cancelFocus: cancelFocus,
                                                          activate: activate) { source, move in
                                guard let destination = navigation.focusDestination(from: source, move: move) else { return }
                                visibleDate = navigation.anchor(containing: destination, from: visibleDate)
                                requestFocus(destination)
                            }
                        }
                    }
                } else {
                    monthGrid(months, selection: selected, palette: palette) { _, _ in
                        EmptyModifier()
                    }
                }
            }
            .foregroundColor(palette.foreground)
            .padding(isNova ? 8 : 10)
            .background(shape.fill(isNova ? palette.background : palette.card))
            .overlay(shape.strokeBorder(isNova ? palette.border : Color.clear).allowsHitTesting(false))
            .foundationOnChange(of: selected) { value in
                let initiatedHere = value == selectionWrite?.value
                selectionWrite = nil
                if !initiatedHere {
                    keyboardFocusRevision &+= 1
                    if let date = value.navigationDate { visibleDate = navigation.anchor(for: date) }
                }
            }
            .foundationOnChange(of: selectionWrite?.id) { request in
                guard let request else { return }
                // A controlled binding may reject the write. Keep its expected echo only through this update.
                DispatchQueue.main.async {
                    if selectionWrite?.id == request { selectionWrite = nil }
                }
            }
            .foundationOnChange(of: bounds) { _ in showMonth(navigation.anchor(for: visibleDate)) }
        }

        private func showMonth(_ date: Date) {
            keyboardFocusRevision &+= 1
            visibleDate = date
        }

        private var isNova: Bool { theme.preset == .nova }

        private var dayHighlightSize: CGFloat? { isNova ? max(28, cellTextSize * 2) : nil }

        private var dayRowHeight: CGFloat { max(44, dayHighlightSize ?? 0) }

        private var dayCornerRadius: CGFloat { isNova ? max(0, theme.cornerRadius - 2) : theme.cornerRadius }

        private var navigation: FoundationCalendarNavigation {
            FoundationCalendarNavigation(calendar: calendar, bounds: bounds, numberOfMonths: numberOfMonths)
        }

        @ViewBuilder
        private func monthGrid<Day: ViewModifier>(
            _ months: [Date], selection: FoundationCalendarSelection, palette: Palette,
            decorate: @escaping (Date, Bool) -> Day
        ) -> some View {
            if months.count == 1, let month = months.first {
                monthView(month, offset: 0, showsNext: true, visibleMonths: months,
                          selection: selection, palette: palette, decorate: decorate)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 264), spacing: 16, alignment: isNova ? .top : nil)],
                          alignment: .leading, spacing: 16) {
                    ForEach(months.indices, id: \.self) { index in
                        monthView(months[index], offset: index, showsNext: !isNova && index == months.count - 1,
                                  visibleMonths: months, selection: selection, palette: palette, decorate: decorate)
                            .transformAnchorPreference(key: CalendarMonthFrames.self, value: .bounds) { frames, anchor in
                                if isNova { frames[.month(index)] = anchor }
                            }
                    }
                }
                .backgroundPreferenceValue(CalendarMonthFrames.self) { anchors in
                    if isNova {
                        GeometryReader { geometry in
                            let frames = Dictionary(uniqueKeysWithValues: months.indices.compactMap { index in
                                anchors[.month(index)].map { (index, geometry[$0]) }
                            })
                            let slot = CalendarMonthLayout.trailingFirstRowOffset(in: frames)
                                .flatMap { anchors[.nextSlot($0)] }.map { geometry[$0] }
                            // These anchors are physical. SwiftUI mirrors the button's position in RTL.
                            let position = slot.map {
                                CGPoint(x: layoutDirection == .rightToLeft ? geometry.size.width - $0.midX : $0.midX, y: $0.midY)
                            }
                            Color.clear.preference(key: CalendarNextMonthPosition.self, value: position)
                        }
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                    }
                }
                .onPreferenceChange(CalendarNextMonthPosition.self) { [nextMonthPosition = $nextMonthPosition] position in
                    if let position { nextMonthPosition.wrappedValue = position }
                }
                .overlay(
                    GeometryReader { _ in
                        if isNova {
                            // Keep the focusable view outside the preference reader during live resize.
                            nextMonthButton(palette: palette)
                                .position(x: nextMonthPosition?.x ?? 0, y: nextMonthPosition?.y ?? 0)
                                .opacity(nextMonthPosition == nil ? 0 : 1)
                                .allowsHitTesting(nextMonthPosition != nil)
                                .accessibilityHidden(nextMonthPosition == nil)
                                .disabled(nextMonthPosition == nil)
                        }
                    }
                )
                .frame(maxWidth: CGFloat(months.count) * 344 - 16)
            }
        }

        @ViewBuilder
        private func nextMonthButton(palette: Palette) -> some View {
            #if os(macOS)
            let destination = navigation.step(from: visibleDate, by: 1)
            CalendarNativeNextButton(
                isEnabled: destination != nil,
                foreground: palette.foreground,
                symbol: layoutDirection == .rightToLeft ? "chevron.left" : "chevron.right"
            ) {
                if let destination { showMonth(destination) }
            }
            .focusable(destination != nil)
            .frame(width: 44, height: 44)
            .opacity(destination == nil ? 0.4 : 1)
            #else
            monthButton("chevron.forward", label: "Next month", offset: 1)
            #endif
        }

        private func monthView<Day: ViewModifier>(
            _ month: Date, offset: Int, showsNext: Bool, visibleMonths: [Date],
            selection: FoundationCalendarSelection, palette: Palette,
            decorate: @escaping (Date, Bool) -> Day
        ) -> some View {
            let weekdays = weekdayNames
            let days = navigation.gridDays(in: month, includesOutsideDays: isNova)
            let dayNumbers = formatter(template: "d")
            let dayLabels = formatter(template: "yMMMMd")
            let columns = Array(repeating: GridItem(.flexible(), spacing: isNova ? 0 : 2), count: 7)

            return VStack(spacing: isNova ? 12 : 8) {
                HStack {
                    if offset == 0 {
                        monthButton("chevron.backward", label: "Previous month", offset: -1)
                    } else {
                        Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                    caption(for: month, offset: offset)
                    Spacer(minLength: 0)
                    if showsNext {
                        monthButton("chevron.forward", label: "Next month", offset: 1)
                    } else {
                        Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                            .anchorPreference(key: CalendarMonthFrames.self, value: .bounds) { anchor in
                                isNova ? [.nextSlot(offset): anchor] : [:]
                            }
                    }
                }
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(weekdays.indices, id: \.self) { index in
                        SwiftUI.Text(weekdays[index])
                            .font(isNova ? .system(size: weekdayTextSize) : .caption)
                            .foregroundColor(palette.mutedForeground)
                            .frame(minHeight: isNova ? 18 : nil)
                    }
                    ForEach(days.indices, id: \.self) { index in
                        if let date = days[index] {
                            let isOutside = !calendar.isDate(date, equalTo: month, toGranularity: .month)
                            let focusDay = calendar.startOfDay(for: date)
                            let enabled = FoundationCalendarSelection.isSelectable(date, calendar: calendar, bounds: bounds)
                            let presentation = selection.presentation(of: date, calendar: calendar)
                            let connection = isNova
                                ? selection.endpointConnection(for: presentation, at: index, in: days, calendar: calendar)
                                : nil
                            let button = dayButton(
                                date, title: dayNumbers.string(from: date), accessibilityLabel: dayLabels.string(from: date),
                                column: index % 7, presentation: presentation, connection: connection, palette: palette,
                                enabled: enabled, isOutside: isOutside
                            )
                            if isOutside {
                                // Reserve the roving focus ID and accessibility entry for an in-month copy.
                                let hasCanonicalCell = visibleMonths.contains { calendar.isDate($0, equalTo: date, toGranularity: .month) }
                                button
                                    .modifier(decorate(focusDay, false))
                                    .accessibilityHidden(hasCanonicalCell)
                            } else {
                                button
                                    .modifier(decorate(focusDay, enabled))
                                    .id(focusDay)
                            }
                        } else {
                            Color.clear.frame(height: dayRowHeight).accessibilityHidden(true)
                        }
                    }
                }
            }
            .frame(maxWidth: isNova ? 308 : nil)
        }

        @ViewBuilder
        private func caption(for month: Date, offset: Int) -> some View {
            let title = formatter(template: "yMMMM").string(from: month)
            if captionLayout == .label {
                SwiftUI.Text(title)
                    .font(isNova ? .system(size: cellTextSize, weight: .medium) : .subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            } else {
                let monthText = formatter(template: "MMM")
                let yearText = formatter(template: "y")
                let pattern = formatter(template: "yMMM").dateFormat ?? "MMM y"
                let yearFirst = pattern.first(where: { "yYuML".contains($0) }).map { "yYu".contains($0) } ?? false
                let chooseMonth = captionLayout.selectsMonth
                let chooseYear = captionLayout.selectsYear
                let monthSelection = Binding(
                    get: { month },
                    set: { showMonth(navigation.anchor(showing: $0, at: offset)) }
                )
                let yearSelection = Binding(
                    get: { calendar.dateInterval(of: .year, for: month)?.start ?? month },
                    set: { year in
                        if let destination = navigation.month(inYearOf: year, matching: month, at: offset) {
                            showMonth(navigation.anchor(showing: destination, at: offset))
                        }
                    }
                )
                let monthControl = captionControl(
                    monthText.string(from: month), label: SwiftUI.Text("Month for \(title)"), isMenu: chooseMonth,
                    selection: monthSelection
                ) {
                    ForEach(navigation.months(inYearOf: month, at: offset), id: \.self) { destination in
                        SwiftUI.Text(monthText.string(from: destination)).tag(destination)
                    }
                }
                let yearControl = captionControl(
                    yearText.string(from: month), label: SwiftUI.Text("Year for \(title)"), isMenu: chooseYear,
                    selection: yearSelection
                ) {
                    ForEach(navigation.yearOptions(including: month, at: offset), id: \.self) { year in
                        SwiftUI.Text(yearText.string(from: year)).tag(year)
                    }
                }
                HStack(spacing: isNova ? 6 : 8) {
                    if yearFirst {
                        yearControl
                        monthControl
                    } else {
                        monthControl
                        yearControl
                    }
                }
                .font(isNova ? .system(size: cellTextSize, weight: .medium) : .subheadline.weight(.semibold))
            }
        }

        @ViewBuilder
        private func captionControl<Options: View>(
            _ title: String, label: SwiftUI.Text, isMenu: Bool, selection: Binding<Date>,
            @ViewBuilder options: () -> Options
        ) -> some View {
            if isMenu {
                Menu {
                    Picker(selection: selection, content: options) { label }
                        .pickerStyle(InlinePickerStyle())
                } label: {
                    HStack(spacing: 4) {
                        SwiftUI.Text(title)
                        #if os(iOS)
                        Image(systemName: "chevron.down")
                            .font(isNova ? .system(size: 10, weight: .medium) : .caption2)
                            .foregroundColor(isNova ? theme.palette(for: colorScheme).mutedForeground : nil)
                            .frame(width: isNova ? 14 : nil)
                            .accessibilityHidden(true)
                        #endif
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(label)
                .accessibilityValue(SwiftUI.Text(title))
            } else {
                SwiftUI.Text(title).accessibilityAddTraits(.isHeader)
            }
        }

        private var weekdayNames: [String] {
            let dateFormatter = DateFormatter()
            dateFormatter.locale = locale
            dateFormatter.calendar = calendar
            let names = dateFormatter.shortStandaloneWeekdaySymbols ?? []
            guard !names.isEmpty else { return [] }
            let first = (calendar.firstWeekday - 1) % names.count
            let ordered = Array(names[first...]) + Array(names[..<first])
            return isNova && locale.languageCode == "en" ? ordered.map { String($0.prefix(2)) } : ordered
        }

        @ViewBuilder private func monthButton(_ symbol: String, label: String, offset: Int) -> some View {
            let destination = navigation.step(from: visibleDate, by: offset)
            let activate = {
                if let destination { showMonth(destination) }
            }
            let button = SwiftUI.Button(action: activate) {
                Image(systemName: symbol)
                    .font(isNova ? .system(size: 12, weight: .medium) : nil)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(SwiftUI.Text(label))
            .opacity(destination == nil ? 0.4 : 1)
            #if os(macOS)
            if #available(macOS 14, *) {
                button.modifier(CalendarMonthButtonKeyboard(activate: activate))
                    .disabled(destination == nil)
            } else {
                button.disabled(destination == nil)
            }
            #else
            button.disabled(destination == nil)
            #endif
        }

        private func dayButton(
            _ date: Date,
            title: String,
            accessibilityLabel: String,
            column: Int,
            presentation: FoundationCalendarSelection.DayPresentation,
            connection: FoundationCalendarSelection.RangeConnection?,
            palette: Palette,
            enabled: Bool,
            isOutside: Bool
        ) -> some View {
            let today = isNova && !isOutside && calendar.isDate(date, inSameDayAs: referenceDate ?? Date())
            let foreground = isOutside ? palette.mutedForeground : palette.foreground

            return SwiftUI.Button {
                activate(date)
            } label: {
                SwiftUI.Text(title)
                    .font(isNova ? .system(size: cellTextSize) : .subheadline)
                    .foregroundColor(presentation.hasPrimaryFill ? palette.primaryForeground : foreground)
                    .frame(maxWidth: .infinity, minHeight: dayRowHeight)
                    .background(dayBackground(presentation, column: column, connection: connection,
                                              today: today, palette: palette))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!enabled)
            .opacity(enabled || isOutside ? 1 : 0.4)
            .accessibilityLabel(SwiftUI.Text(accessibilityLabel))
            .accessibilityAddTraits(presentation != .ordinary ? .isSelected : [])
        }

        private func activate(_ date: Date) {
            let previous = selection.value
            let next = previous.selecting(date, calendar: calendar, bounds: bounds)
            if next != previous {
                // SwiftUI can acknowledge a binding write in the next render.
                selectionWrite = SelectionWrite(value: next)
                selection.write(next)
            }
        }

        @ViewBuilder
        private func dayBackground(
            _ presentation: FoundationCalendarSelection.DayPresentation, column: Int,
            connection: FoundationCalendarSelection.RangeConnection?, today: Bool, palette: Palette
        ) -> some View {
            if presentation == .rangeInterior {
                Group {
                    if isNova && (column == 0 || column == 6) {
                        let roundsLeft = (column == 0) == (layoutDirection == .leftToRight)
                        CalendarRangeWeekCap(radius: dayCornerRadius, roundsLeft: roundsLeft)
                            .fill(palette.secondary)
                    } else {
                        Rectangle().fill(palette.secondary)
                    }
                }
                .frame(height: dayHighlightSize)
            } else if presentation.hasPrimaryFill || today {
                ZStack {
                    if let connection {
                        HStack(spacing: 0) {
                            if connection == .next { Color.clear }
                            palette.secondary
                            if connection == .previous { Color.clear }
                        }
                        .frame(height: dayHighlightSize)
                    }
                    RoundedRectangle(cornerRadius: dayCornerRadius)
                        .fill(presentation.hasPrimaryFill ? palette.primary : palette.secondary)
                        .frame(maxWidth: dayHighlightSize, maxHeight: dayHighlightSize)
                }
            }
        }

        private func formatter(template: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter
        }
    }
}

private struct CalendarMonthFrames: PreferenceKey {
    enum Slot: Hashable { case month(Int), nextSlot(Int) }

    static var defaultValue: [Slot: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [Slot: Anchor<CGRect>], nextValue: () -> [Slot: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, current in current })
    }
}

private struct CalendarNextMonthPosition: PreferenceKey {
    static var defaultValue: CGPoint? { nil }

    static func reduce(value: inout CGPoint?, nextValue: () -> CGPoint?) {
        value = nextValue() ?? value
    }
}

#if os(macOS)
private struct CalendarNativeNextButton: NSViewRepresentable {
    let isEnabled: Bool
    let foreground: Color
    let symbol: String
    let activate: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = CalendarNextAppKitButton(title: "", target: context.coordinator, action: #selector(Coordinator.press))
        button.setButtonType(.momentaryPushIn)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.setAccessibilityIdentifier("chevron.forward")
        button.setAccessibilityLabel("Next month")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.activate = activate
        button.isEnabled = isEnabled && context.environment.isEnabled
        button.contentTintColor = NSColor(foreground)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
    }

    @MainActor
    final class Coordinator: NSObject {
        var activate: () -> Void = {}

        @objc func press() { activate() }
    }
}

private final class CalendarNextAppKitButton: NSButton {
    override func keyDown(with event: NSEvent) {
        let modifiers: NSEvent.ModifierFlags = [.capsLock, .shift, .control, .option, .command, .function]
        guard event.charactersIgnoringModifiers == "\r",
              event.modifierFlags.intersection(modifiers).isEmpty,
              isEnabled, window?.isKeyWindow == true, window?.firstResponder === self else {
            super.keyDown(with: event)
            return
        }
        if !event.isARepeat { performClick(nil) }
    }
}
#endif

private struct CalendarRangeWeekCap: Shape {
    let radius: CGFloat
    let roundsLeft: Bool

    // The calendar resolves logical edges before creating the shape on every supported OS.
    @available(iOS 17, macOS 14, *)
    nonisolated var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        let radius = min(radius, min(rect.width, rect.height) / 2)
        let left = roundsLeft ? radius : 0
        let right = roundsLeft ? 0 : radius
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + left, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - right, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + right),
                          control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - right))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - right, y: rect.maxY),
                          control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + left, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - left),
                          control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + left))
        path.addQuadCurve(to: CGPoint(x: rect.minX + left, y: rect.minY),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

@available(iOS 17, macOS 14, *)
private struct FoundationCalendarKeyboardGrid<Content: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Date?
    @State private var cursor: Date?
    @State private var pendingFocus: FocusRequest?
    @State private var keyboardEnabled = true
    let entry: Date?
    let revision: () -> UInt
    let acceptsFocus: (Date) -> Bool
    let content: (
        FocusState<Date?>.Binding, Date?, @escaping (Date) -> Void, @escaping (Date) -> Date?, @escaping () -> Void
    ) -> Content

    private struct FocusRequest: Equatable {
        let date: Date
        let revision: UInt
    }

    var body: some View {
        let currentRevision = revision()
        let target = cursor.flatMap { acceptsFocus($0) ? $0 : nil } ?? entry
        let eligibleRequest = pendingFocus.flatMap {
            $0.date == target && $0.revision == currentRevision ? $0 : nil
        }
        content($focused, target, requestFocus, keyboardDate, { pendingFocus = nil })
            .defaultFocus($focused, target)
            .task(id: eligibleRequest) {
                guard let eligibleRequest else { return }
                await Task.yield()
                guard !Task.isCancelled, keyboardEnabled, isEnabled,
                      pendingFocus == eligibleRequest, eligibleRequest.revision == revision() else { return }
                focused = eligibleRequest.date
            }
            .onChange(of: isEnabled, initial: true) { _, enabled in
                keyboardEnabled = enabled
                if !enabled { pendingFocus = nil }
            }
            .onChange(of: currentRevision) { _, revision in
                if pendingFocus?.revision != revision { pendingFocus = nil }
            }
            .onChange(of: focused) { _, date in
                if date == pendingFocus?.date { pendingFocus = nil }
            }
    }

    private func requestFocus(_ date: Date) {
        cursor = date
        pendingFocus = FocusRequest(date: date, revision: revision())
    }

    private func keyboardDate(_ responder: Date) -> Date? {
        guard keyboardEnabled, isEnabled else { return nil }
        // A key can reach the former responder before the destination acquires native focus.
        if let pendingFocus, pendingFocus.revision == revision() { return pendingFocus.date }
        return focused ?? responder
    }
}

#if os(macOS)
@available(macOS 14, *)
private struct CalendarMonthButtonKeyboard: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    let activate: () -> Void

    func body(content: Content) -> some View {
        content.focusable(isEnabled, interactions: .activate)
            .onKeyPress(keys: [.return, .space], phases: .down) { key in
                guard isEnabled, key.modifiers.isEmpty else { return .ignored }
                activate()
                return .handled
            }
    }
}
#endif

@available(iOS 17, macOS 14, *)
private struct FoundationCalendarKeyboardDay: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    let date: Date
    let enabled: Bool
    let focus: FocusState<Date?>.Binding
    let isTabStop: Bool
    let ring: Color?
    let ringSize: CGFloat?
    let cornerRadius: CGFloat
    let keyboardDate: (Date) -> Date?
    let cancelFocus: () -> Void
    let activate: (Date) -> Void
    let move: (Date, FoundationCalendarNavigation.FocusMove) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled && isEnabled && isTabStop {
            content
                .focusable()
                .focused(focus, equals: date)
                .focusEffectDisabled(ring != nil)
                .overlay {
                    if let ring, focus.wrappedValue == date {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(ring.opacity(0.55), lineWidth: 3)
                            .frame(width: ringSize, height: ringSize)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end,
                                  .pageUp, .pageDown, .return, .space, .tab], phases: [.down, .repeat], action: handle)
        } else {
            content.focusable(false)
        }
    }

    private func handle(_ key: KeyPress) -> KeyPress.Result {
        guard enabled, isEnabled, key.modifiers.intersection([.command, .control, .option]).isEmpty else {
            return .ignored
        }
        if key.key == .tab {
            cancelFocus()
            return .ignored
        }
        guard let source = keyboardDate(date) else { return .handled }
        let shift = key.modifiers.contains(.shift)
        switch key.key {
        case .leftArrow, .rightArrow:
            let forward = (key.key == .rightArrow) == (layoutDirection == .leftToRight)
            move(source, .offset(shift ? .month : .day, forward ? 1 : -1))
        case .upArrow, .downArrow:
            move(source, .offset(shift ? .year : .weekOfYear, key.key == .downArrow ? 1 : -1))
        case .pageUp, .pageDown:
            move(source, .offset(shift ? .year : .month, key.key == .pageDown ? 1 : -1))
        case .home, .end:
            move(source, .weekEdge(last: key.key == .end))
        case .return, .space:
            if key.phase == .down { activate(source) }
        default:
            return .ignored
        }
        return .handled
    }
}
